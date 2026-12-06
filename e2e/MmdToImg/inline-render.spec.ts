import { copyFileSync, mkdirSync, mkdtempSync, rmSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { dirname, join, resolve } from 'node:path'
import { fileURLToPath } from 'node:url'
import { afterEach, beforeEach, describe, expect, it } from 'vitest'
import { Editor } from '../common/editor.js'
import { inspectPng, waitFor } from '../common/test-utils.js'

const suiteDir = dirname(fileURLToPath(import.meta.url))
const repoRoot = resolve(suiteDir, '../..')
const initLua = join(suiteDir, 'init.lua')
const testdataDir = join(suiteDir, 'testdata')
const outputsRoot = join(suiteDir, 'outputs')
const puppeteerConfig = join(repoRoot, 'libs/MmdToImg/tests/puppeteer.json')

interface PlacementSnapshot {
  src: string
  pos: [number, number]
  range: [number, number, number, number]
  closed: boolean
  sendCount: number
}

interface ProtocolEvent {
  kind: string
  id: number
  src: string
}

async function getActivePlacements(editor: Editor): Promise<PlacementSnapshot[]> {
  return editor.lua<PlacementSnapshot[]>(`
    local out = {}
    for _, p in ipairs(_G.__mmd_e2e.placements) do
      if not p.closed then
        out[#out + 1] = {
          src = p.src,
          pos = p.opts.pos,
          range = p.opts.range,
          closed = p.closed,
          sendCount = p.img.send_count,
        }
      end
    end
    table.sort(out, function(a, b) return a.pos[1] < b.pos[1] end)
    return out
  `)
}

async function captureBufferSnapshot(
  editor: Editor,
  placements: PlacementSnapshot[],
): Promise<string> {
  const { lines, concealedRows, errorsByRow } = await editor.lua<{
    lines: string[]
    concealedRows: number[]
    errorsByRow: Record<string, string[]>
  }>(`
    local buf = vim.api.nvim_get_current_buf()
    local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
    local concealed = {}
    local fence_ns = vim.api.nvim_get_namespaces()["mmdtoimg.fences"]
    if fence_ns then
      for _, m in ipairs(vim.api.nvim_buf_get_extmarks(buf, fence_ns, 0, -1, {})) do
        concealed[#concealed + 1] = m[2] + 1
      end
    end
    local errors = {}
    local err_ns = vim.api.nvim_get_namespaces()["mmdtoimg.errors"]
    if err_ns then
      for _, m in ipairs(vim.api.nvim_buf_get_extmarks(buf, err_ns, 0, -1, { details = true })) do
        local key = tostring(m[2] + 1)
        errors[key] = errors[key] or {}
        for _, vl in ipairs(m[4].virt_lines or {}) do
          local chunks = {}
          for _, c in ipairs(vl) do chunks[#chunks + 1] = c[1] end
          errors[key][#errors[key] + 1] = table.concat(chunks)
        end
      end
    end
    return { lines = lines, concealedRows = concealed, errorsByRow = errors }
  `)

  const concealedSet = new Set(concealedRows)
  const out: string[] = []
  let row = 1
  while (row <= lines.length) {
    const placementIdx = placements.findIndex((p) => p.range && p.range[0] === row)
    if (placementIdx !== -1) {
      const p = placements[placementIdx]
      const info = inspectPng(p.src)
      out.push(
        `[INLINE IMAGE: diagram-${placementIdx + 1}.dark.png (${info.width}x${info.height}, sendCount=${p.sendCount})]`,
      )
      row = p.range[2] + 1
      continue
    }
    if (!concealedSet.has(row)) {
      out.push(lines[row - 1])
    }
    for (const errLine of errorsByRow[String(row)] ?? []) {
      out.push(errLine)
    }
    row += 1
  }
  return `${out.join('\n')}\n`
}

async function getErrorLines(editor: Editor): Promise<string[]> {
  return editor.lua<string[]>(`
    local buf = vim.api.nvim_get_current_buf()
    local ns = vim.api.nvim_get_namespaces()["mmdtoimg.errors"]
    if not ns then return {} end
    local marks = vim.api.nvim_buf_get_extmarks(buf, ns, 0, -1, { details = true })
    local lines = {}
    for _, m in ipairs(marks) do
      for _, vl in ipairs(m[4].virt_lines or {}) do
        local chunks = {}
        for _, c in ipairs(vl) do chunks[#chunks + 1] = c[1] end
        lines[#lines + 1] = table.concat(chunks)
      end
    end
    return lines
  `)
}

async function getFenceMarkCount(editor: Editor): Promise<number> {
  return editor.lua<number>(`
    local buf = vim.api.nvim_get_current_buf()
    local ns = vim.api.nvim_get_namespaces()["mmdtoimg.fences"]
    if not ns then return 0 end
    return #vim.api.nvim_buf_get_extmarks(buf, ns, 0, -1, {})
  `)
}

async function getProtocolEvents(editor: Editor): Promise<ProtocolEvent[]> {
  return editor.lua<ProtocolEvent[]>('return _G.__mmd_e2e.events')
}

function saveRenderedArtifacts(slug: string, placements: PlacementSnapshot[], extra: Record<string, unknown>) {
  const dir = join(outputsRoot, slug)
  rmSync(dir, { recursive: true, force: true })
  mkdirSync(dir, { recursive: true })

  const diagrams = placements.map((p, idx) => {
    const base = p.src.replace(/\.(light|dark)\.png$/, '')
    const darkPng = `${base}.dark.png`
    const lightPng = `${base}.light.png`
    const svg = `${base}.svg`
    const label = `diagram-${idx + 1}`

    copyFileSync(darkPng, join(dir, `${label}.dark.png`))
    copyFileSync(lightPng, join(dir, `${label}.light.png`))
    copyFileSync(svg, join(dir, `${label}.svg`))

    return {
      label,
      anchorRow: p.pos[0],
      sendCount: p.sendCount,
      dark: inspectPng(darkPng),
      light: inspectPng(lightPng),
      files: {
        dark: `${label}.dark.png`,
        light: `${label}.light.png`,
        svg: `${label}.svg`,
      },
    }
  })

  writeFileSync(
    join(dir, 'summary.json'),
    `${JSON.stringify({ slug, diagrams, ...extra }, null, 2)}\n`,
    'utf8',
  )
  return { dir, diagrams }
}

describe('When rendering inline Mermaid diagrams in embedded Neovim', () => {
  let editor: Editor
  let xdgCacheHome: string

  beforeEach(async () => {
    xdgCacheHome = mkdtempSync(join(tmpdir(), 'mmdtoimg-e2e-cache-'))
    editor = new Editor()
    await editor.start(initLua, repoRoot, {
      ...process.env,
      XDG_CACHE_HOME: xdgCacheHome,
      MMD_E2E_REPO_ROOT: repoRoot,
      MMD_TO_IMG_PUPPETEER_CONFIG: puppeteerConfig,
    })
  })

  afterEach(async () => {
    await editor.stop()
    rmSync(xdgCacheHome, { recursive: true, force: true })
  })

  it('Renders current PLAN.md Mermaid diagrams cleanly and re-transmits after insert-mode hide', async () => {
    // Arrange
    const fixture = join(testdataDir, 'plan-current.md')

    // Act: open Markdown fixture in normal mode
    await editor.command(`edit ${fixture}`)
    const initial = await waitFor(
      'both current PLAN.md diagrams rendered',
      () => getActivePlacements(editor),
      (items) => items.length === 2,
    )

    // Assert: both PNGs are valid and zero errors were displayed
    expect(await getErrorLines(editor)).toEqual([])
    for (const p of initial) {
      const info = inspectPng(p.src)
      expect(info.valid).toBe(true)
      expect(info.width).toBeGreaterThan(0)
      expect(info.height).toBeGreaterThan(0)
      expect(p.sendCount).toBe(1)
    }

    // Act: move into first diagram, enter Insert mode (hides & closes), then return to Normal mode
    await editor.lua('vim.api.nvim_win_set_cursor(0, { 4, 0 })')
    await editor.keys('i')
    await waitFor(
      'first placement closed while editing',
      () => getActivePlacements(editor),
      (items) => items.length === 1,
    )
    await editor.keys('<Esc>')
    const restored = await waitFor(
      'both placements restored after leaving Insert mode',
      () => getActivePlacements(editor),
      (items) => items.length === 2,
    )
    const events = await getProtocolEvents(editor)

    // Assert: closed images were re-transmitted (sendCount >= 2) instead of leaving blank rectangles
    for (const p of restored) {
      expect(p.sendCount).toBeGreaterThanOrEqual(2)
    }
    const snapshot = await captureBufferSnapshot(editor, restored)
    const { dir, diagrams } = saveRenderedArtifacts('plan-current', restored, {
      errorLines: [],
      protocolEventCount: events.length,
      retransmittedAfterClose: restored.every((p) => p.sendCount >= 2),
    })
    writeFileSync(join(dir, 'rendered-buffer.snapshot.txt'), snapshot, 'utf8')
    expect(snapshot).toContain('[INLINE IMAGE: diagram-1.dark.png')
    expect(snapshot).toContain('[INLINE IMAGE: diagram-2.dark.png')
    expect(snapshot).not.toContain('```mermaid')
    expect(diagrams).toHaveLength(2)
  })

  it('Renders original culprit PLAN.md diagrams (\\n, quoted edge parens, ->, ;) cleanly', async () => {
    // Arrange
    const fixture = join(testdataDir, 'plan-original-culprit.md')

    // Act
    await editor.command(`edit ${fixture}`)
    const placements = await waitFor(
      'both original culprit diagrams rendered',
      () => getActivePlacements(editor),
      (items) => items.length === 2,
    )

    // Assert
    const errorLines = await getErrorLines(editor)
    expect(errorLines).toEqual([])
    const snapshot = await captureBufferSnapshot(editor, placements)
    const { dir, diagrams } = saveRenderedArtifacts('plan-original-culprit', placements, {
      errorLines,
    })
    writeFileSync(join(dir, 'rendered-buffer.snapshot.txt'), snapshot, 'utf8')
    expect(snapshot).toContain('[INLINE IMAGE: diagram-1.dark.png')
    expect(snapshot).toContain('[INLINE IMAGE: diagram-2.dark.png')
    expect(snapshot).not.toContain('```mermaid')
    for (const d of diagrams) {
      expect(d.dark.valid).toBe(true)
      expect(d.light.valid).toBe(true)
      expect(d.dark.width).toBeGreaterThan(0)
      expect(d.dark.height).toBeGreaterThan(0)
    }
  })

  it('Displays formatted inline error instead of a blank image for invalid Mermaid and recovers when fixed', async () => {
    // Arrange
    const fixture = join(testdataDir, 'invalid-mermaid.md')

    // Act: open invalid Mermaid document
    await editor.command(`edit ${fixture}`)
    const errorLines = await waitFor(
      'inline error extmarks displayed',
      () => getErrorLines(editor),
      (lines) => lines.length > 0,
    )

    // Assert: error shown inline, zero image placements, source not concealed, JS stack stripped
    expect(await getActivePlacements(editor)).toEqual([])
    expect(await getFenceMarkCount(editor)).toBe(0)
    expect(errorLines[0]).toContain('MmdToImg: Mermaid render failed')
    const errorText = errorLines.join('\n')
    expect(errorText).toContain('Parse error')
    expect(errorText).not.toContain('puppeteer-core')
    const beforeFixSnapshot = await captureBufferSnapshot(editor, [])
    expect(beforeFixSnapshot).toContain('```mermaid')
    expect(beforeFixSnapshot).toContain('! MmdToImg: Mermaid render failed')
    expect(beforeFixSnapshot).not.toContain('[INLINE IMAGE:')

    // Act: enter Insert mode inside broken block -> error hides cleanly; exit -> cached error returns
    await editor.lua('vim.api.nvim_win_set_cursor(0, { 4, 0 })')
    await editor.keys('i')
    await waitFor(
      'error extmarks hidden while editing',
      () => getErrorLines(editor),
      (lines) => lines.length === 0,
    )
    await editor.keys('<Esc>')
    const restoredErrors = await waitFor(
      'cached error restored on exit from Insert mode',
      () => getErrorLines(editor),
      (lines) => lines.length > 0,
    )
    expect(restoredErrors).toEqual(errorLines)

    // Act: fix the broken Mermaid block in buffer
    await editor.lua(`
      vim.api.nvim_buf_set_lines(0, 0, -1, false, {
        "# Fixed Mermaid Diagram",
        "",
        "\`\`\`mermaid",
        "flowchart LR",
        "  A[Broken] --> B[Fixed]",
        "\`\`\`",
      })
      vim.api.nvim_win_set_cursor(0, { 1, 0 })
      vim.api.nvim_exec_autocmds("TextChanged", { buffer = 0 })
    `)
    const recovered = await waitFor(
      'recovered image placement after fix',
      () => getActivePlacements(editor),
      (items) => items.length === 1,
    )

    // Assert: error extmarks cleared and valid PNG placed
    expect(await getErrorLines(editor)).toEqual([])
    const afterFixSnapshot = await captureBufferSnapshot(editor, recovered)
    expect(afterFixSnapshot).toContain('[INLINE IMAGE: diagram-1.dark.png')
    expect(afterFixSnapshot).not.toContain('! MmdToImg: Mermaid render failed')
    const { dir, diagrams } = saveRenderedArtifacts('invalid-mermaid-and-recovery', recovered, {
      initialErrorLines: errorLines,
      placementsDuringError: 0,
      fencesConcealedDuringError: 0,
      recoveredErrorLines: [],
    })
    writeFileSync(join(dir, 'error-extmarks.txt'), `${errorText}\n`, 'utf8')
    writeFileSync(join(dir, 'before-fix.snapshot.txt'), beforeFixSnapshot, 'utf8')
    writeFileSync(join(dir, 'after-fix.snapshot.txt'), afterFixSnapshot, 'utf8')
    expect(diagrams[0].dark.valid).toBe(true)
  })
})
