import { copyFileSync, mkdirSync, mkdtempSync, rmSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { dirname, join, resolve } from 'node:path'
import { fileURLToPath } from 'node:url'
import { afterAll, afterEach, beforeAll, beforeEach } from 'vitest'
import { Editor } from './editor.js'
import { inspectPng } from './test-utils.js'

const commonDir = dirname(fileURLToPath(import.meta.url))
export const repoRoot = resolve(commonDir, '../..')
export const initLua = join(commonDir, 'init.lua')
const puppeteerConfig = join(repoRoot, 'libs/MmdToImg/tests/puppeteer.json')

export interface PlacementSnapshot {
  src: string
  pos: [number, number]
  range: [number, number, number, number]
  closed: boolean
  sendCount: number
}

export interface ProtocolEvent {
  kind: string
  id: number
  src: string
}

export function useSharedEditor(): () => Editor {
  let editor: Editor
  let xdgCacheHome: string

  beforeAll(async () => {
    xdgCacheHome = mkdtempSync(join(tmpdir(), 'mmdtoimg-e2e-cache-'))
    editor = new Editor()
    await editor.start(initLua, repoRoot, {
      ...process.env,
      XDG_CACHE_HOME: xdgCacheHome,
      MMD_E2E_REPO_ROOT: repoRoot,
      MMD_TO_IMG_PUPPETEER_CONFIG: puppeteerConfig,
    })
  })

  afterAll(async () => {
    await editor.stop()
    rmSync(xdgCacheHome, { recursive: true, force: true })
  })

  return () => editor
}

export function useEditor(): () => Editor {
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

  return () => editor
}

export async function getActivePlacements(editor: Editor): Promise<PlacementSnapshot[]> {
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

export async function getErrorLines(editor: Editor): Promise<string[]> {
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

export async function getFenceMarkCount(editor: Editor): Promise<number> {
  return editor.lua<number>(`
    local buf = vim.api.nvim_get_current_buf()
    local ns = vim.api.nvim_get_namespaces()["mmdtoimg.fences"]
    if not ns then return 0 end
    return #vim.api.nvim_buf_get_extmarks(buf, ns, 0, -1, {})
  `)
}

export async function getProtocolEvents(editor: Editor): Promise<ProtocolEvent[]> {
  return editor.lua<ProtocolEvent[]>('return _G.__mmd_e2e.events')
}

export interface NoticeEntry {
  msg: string
  level?: number
}

export async function getNotices(editor: Editor): Promise<NoticeEntry[]> {
  return editor.lua<NoticeEntry[]>('return _G.__mmd_e2e.notices')
}

export async function configureNvimTheme(
  editor: Editor,
  fg: string,
  bg: string,
  background: 'dark' | 'light' = 'dark',
): Promise<void> {
  await editor.lua(
    `
    local fg, bg, background = ...
    vim.o.background = background
    vim.api.nvim_set_hl(0, "Normal", { fg = fg, bg = bg })
    require("mmdtoimg").setup({ theme = "nvim" })
    vim.api.nvim_exec_autocmds("ColorScheme", { pattern = "e2e" })
    `,
    fg,
    bg,
    background,
  )
}

export async function setVisibilityPolicy(
  editor: Editor,
  policyByFirstRow: Record<number, boolean> | null,
): Promise<void> {
  await editor.lua(
    `
    local policy = ...
    local active = type(policy) == "table" and policy or nil
    require("mmdtoimg").setup({
      inline_source_visible = function(_, first)
        if not active then
          return nil
        end
        return active[tostring(first)]
      end,
    })
    require("mmdtoimg").ui.inline_preview:visibility(vim.api.nvim_get_current_buf())
    `,
    policyByFirstRow
      ? Object.fromEntries(Object.entries(policyByFirstRow).map(([k, v]) => [String(k), v]))
      : null,
  )
}

export async function scrollUpToTop(editor: Editor): Promise<{
  reachedTop: boolean
  steps: number
  stalled: boolean
  hasMappingBeforeDetach: boolean
  mappingClearedAfterDetach: boolean
}> {
  return editor.lua(`
    local mmd = require("mmdtoimg")
    local scroll = mmd.ui.ScrollGuard
    local buf = vim.api.nvim_get_current_buf()
    local win = vim.api.nvim_get_current_win()
    vim.cmd("resize 10")
    vim.cmd("normal! G")
    vim.cmd.redraw()
    local has_map = vim.fn.has("nvim-0.11.4") == 0 or type(vim.fn.maparg("<C-y>", "n", false, true).callback) == "function"
    local steps, stalled = 0, false
    for _ = 1, 200 do
      if vim.fn.line("w0") == 1 then
        break
      end
      local before = vim.fn.winsaveview()
      scroll.up(win, 1)
      vim.cmd("redraw!")
      local after = vim.fn.winsaveview()
      steps = steps + 1
      if not (after.topline < before.topline or (after.topline == before.topline and after.topfill > before.topfill)) then
        stalled = true
        break
      end
    end
    local reached = vim.fn.line("w0") == 1
    mmd.ui.inline_preview.state.scroll_guard:unmount(buf)
    local cleared = vim.fn.maparg("<C-y>", "n") == ""
    return {
      reachedTop = reached,
      steps = steps,
      stalled = stalled,
      hasMappingBeforeDetach = has_map,
      mappingClearedAfterDetach = cleared,
    }
  `)
}

export async function captureBufferSnapshot(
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

export function saveRenderedArtifacts(
  outputsRoot: string,
  slug: string,
  fixturePath: string,
  placements: PlacementSnapshot[],
  events: ProtocolEvent[],
  extra: Record<string, unknown>,
) {
  const dir = join(outputsRoot, slug)
  rmSync(dir, { recursive: true, force: true })
  mkdirSync(dir, { recursive: true })
  copyFileSync(fixturePath, join(dir, 'input.md'))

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
    join(dir, 'events.jsonl'),
    `${events.map((event) => JSON.stringify(event)).join('\n')}\n`,
    'utf8',
  )
  writeFileSync(
    join(dir, 'summary.json'),
    `${JSON.stringify({ slug, diagrams, ...extra }, null, 2)}\n`,
    'utf8',
  )
  return { dir, diagrams }
}
