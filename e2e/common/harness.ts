import { spawnSync } from 'node:child_process'
import { copyFileSync, existsSync, mkdirSync, mkdtempSync, readdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs'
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
  maxWidth?: number
  maxHeight?: number
  closed: boolean
  sendCount: number
}

export interface TerminalRequestEntry {
  ts_ms?: number
  a?: string
  d?: string
  U?: number
  C?: number
  i?: number
  p?: number
  x?: number
  y?: number
  w?: number
  h?: number
  c?: number
  r?: number
  t?: string
  src?: string
}

export interface ModalSnapshot {
  open: boolean
  buf?: number
  win?: number
  pngPath?: string
  loadingHires?: boolean
  title?: string
  footer?: string
  zoomPct?: number
  cx?: number
  cy?: number
  imgW?: number
  imgH?: number
  kittyImgId?: number
  kittyImgSent?: boolean
}

export interface ProtocolEvent {
  ts_ms?: number
  kind: string
  id: number
  src: string
  pos?: [number, number]
  req?: TerminalRequestEntry
}

export interface RenderJobLog {
  seq: number
  path: string
  variant: string
  priority: boolean
  start_ms: number
  end_ms?: number
  duration_ms?: number
  active_at_start: number
  peak_active: number
  max_png_rgba?: number
  max_png_dimension?: number
  err?: string
  outputs?: {
    dark_png: boolean
    light_png: boolean
    svg: boolean
  }
}

export interface ViewportTelemetry {
  phase: string
  filename: string
  topline: number
  botline: number
  winHeight: number
  totalLines: number
  totalBlocks: number
  activeCount: number
  activeRows: number[]
  sendCountsByRow: Record<string, number>
  closedCount: number
  liveRgbaBytes: number
  liveRgbaMiB: number
  maxSingleImageRgbaMiB: number
  peakRenderConcurrency: number
  docImgCalls: number
  snacksCacheChartMmdFiles: string[]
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
          maxWidth = p.opts.max_width,
          maxHeight = p.opts.max_height,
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

export async function getTerminalRequests(editor: Editor): Promise<TerminalRequestEntry[]> {
  return editor.lua<TerminalRequestEntry[]>('return _G.__mmd_e2e.requests')
}

export async function getBodyConcealMarkCount(editor: Editor): Promise<number> {
  return editor.lua<number>(`
    local buf = vim.api.nvim_get_current_buf()
    local ns = vim.api.nvim_get_namespaces()["mmdtoimg.fences.body"]
    if not ns then return 0 end
    return #vim.api.nvim_buf_get_extmarks(buf, ns, 0, -1, {})
  `)
}

export async function getConcealLinesDetails(editor: Editor): Promise<{ fenceMarks: number; bodyMarks: number; allUseConcealLines: boolean }> {
  return editor.lua<{ fenceMarks: number; bodyMarks: number; allUseConcealLines: boolean }>(`
    local buf = vim.api.nvim_get_current_buf()
    local nss = vim.api.nvim_get_namespaces()
    local f_marks = nss["mmdtoimg.fences"] and vim.api.nvim_buf_get_extmarks(buf, nss["mmdtoimg.fences"], 0, -1, { details = true }) or {}
    local b_marks = nss["mmdtoimg.fences.body"] and vim.api.nvim_buf_get_extmarks(buf, nss["mmdtoimg.fences.body"], 0, -1, { details = true }) or {}
    local all = true
    for _, m in ipairs(f_marks) do
      if m[4].conceal_lines ~= "" then all = false end
    end
    for _, m in ipairs(b_marks) do
      if m[4].conceal_lines ~= "" then all = false end
    end
    return { fenceMarks = #f_marks, bodyMarks = #b_marks, allUseConcealLines = all }
  `)
}

export async function getModalState(editor: Editor): Promise<ModalSnapshot> {
  return editor.lua<ModalSnapshot>(`
    local viewer = require("mmdtoimg").viewer
    local active = viewer and viewer.modal and viewer.modal.active or nil
    if not active or active.closed then
      return { open = false }
    end
    local st = active.vp and viewer.viewport.status(active.vp) or nil
    return {
      open = true,
      buf = active.buf,
      win = active.win,
      pngPath = active.png_path,
      loadingHires = active.loading_hires == true,
      title = active.title,
      footer = active.footer,
      zoomPct = st and st.zoom_pct or nil,
      cx = active.vp and active.vp.cx or nil,
      cy = active.vp and active.vp.cy or nil,
      imgW = active.vp and active.vp.img_w or nil,
      imgH = active.vp and active.vp.img_h or nil,
      kittyImgId = active.kitty_img and active.kitty_img.id or nil,
      kittyImgSent = active.kitty_img and active.kitty_img.sent or nil,
    }
  `)
}

export async function resizeUi(editor: Editor, cols: number, rows: number): Promise<void> {
  await editor.request('nvim_ui_try_resize', [cols, rows])
}

export interface NoticeEntry {
  msg: string
  level?: number
}

export async function getNotices(editor: Editor): Promise<NoticeEntry[]> {
  return editor.lua<NoticeEntry[]>('return _G.__mmd_e2e.notices')
}

export async function getDocImgCalls(editor: Editor): Promise<number> {
  return editor.lua<number>('return _G.__mmd_e2e.doc_img_calls')
}

export async function getRenderJobs(editor: Editor): Promise<RenderJobLog[]> {
  return editor.lua<RenderJobLog[]>('return _G.__mmd_e2e.render_jobs')
}

export async function getSnacksCacheChartFiles(editor: Editor): Promise<string[]> {
  const cacheDir = await editor.lua<string>('return vim.fn.stdpath("cache") .. "/snacks/image"')
  if (!existsSync(cacheDir)) {
    return []
  }
  return readdirSync(cacheDir).filter((name) => name.endsWith('-content.chart.mmd'))
}

export async function captureViewportTelemetry(
  editor: Editor,
  phase: string,
): Promise<ViewportTelemetry> {
  const placements = await getActivePlacements(editor)
  const raw = await editor.lua<{
    filename: string
    topline: number
    botline: number
    winHeight: number
    totalLines: number
    totalBlocks: number
    closedCount: number
    peakRenderConcurrency: number
    docImgCalls: number
  }>(`
    local buf = vim.api.nvim_get_current_buf()
    local win = vim.api.nvim_get_current_win()
    local info = vim.fn.getwininfo(win)[1] or {}
    local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
    local blocks = require("mmdtoimg.utils.fence").blocks(lines)
    local closed = 0
    for _, p in ipairs(_G.__mmd_e2e.placements) do
      if p.closed then closed = closed + 1 end
    end
    return {
      filename = vim.fn.fnamemodify(vim.api.nvim_buf_get_name(buf), ":t"),
      topline = info.topline or 1,
      botline = info.botline or #lines,
      winHeight = info.height or 24,
      totalLines = #lines,
      totalBlocks = #blocks,
      closedCount = closed,
      peakRenderConcurrency = _G.__mmd_e2e.peak_renders or 0,
      docImgCalls = _G.__mmd_e2e.doc_img_calls or 0,
    }
  `)
  let liveRgbaBytes = 0
  let maxSingleBytes = 0
  const sendCountsByRow: Record<string, number> = {}
  for (const p of placements) {
    const info = inspectPng(p.src)
    const bytes = info.width * info.height * 4
    liveRgbaBytes += bytes
    if (bytes > maxSingleBytes) {
      maxSingleBytes = bytes
    }
    sendCountsByRow[String(p.pos[0])] = p.sendCount
  }
  const snacksCacheChartMmdFiles = await getSnacksCacheChartFiles(editor)
  return {
    phase,
    ...raw,
    activeCount: placements.length,
    activeRows: placements.map((p) => p.pos[0]),
    sendCountsByRow,
    liveRgbaBytes,
    liveRgbaMiB: Number((liveRgbaBytes / (1024 * 1024)).toFixed(2)),
    maxSingleImageRgbaMiB: Number((maxSingleBytes / (1024 * 1024)).toFixed(2)),
    snacksCacheChartMmdFiles,
  }
}

function escapeXml(text: string): string {
  return text
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;')
}

/**
 * Render a human-verifiable visual screenshot (.svg + .png when ImageMagick is installed)
 * of the live Neovim viewport with concealed Mermaid fences replaced inline by their actual
 * rendered PNGs and a telemetry status header.
 */
export async function captureViewportScreenshot(
  editor: Editor,
  outDir: string,
  baseName: string,
  telemetry: ViewportTelemetry,
): Promise<{ svgPath: string; pngPath: string | null }> {
  mkdirSync(outDir, { recursive: true })
  const placements = await getActivePlacements(editor)
  const { lines, concealedRows, errorsByRow } = await editor.lua<{
    lines: string[]
    concealedRows: number[]
    errorsByRow: Record<string, string[]>
  }>(`
    local buf = vim.api.nvim_get_current_buf()
    local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
    local concealed = {}
    for _, ns_name in ipairs({ "mmdtoimg.fences", "mmdtoimg.fences.body" }) do
      local ns = vim.api.nvim_get_namespaces()[ns_name]
      if ns then
        for _, m in ipairs(vim.api.nvim_buf_get_extmarks(buf, ns, 0, -1, { details = true })) do
          local stop_row = (m[4] and m[4].end_row) or m[2]
          for r = m[2], stop_row do
            concealed[#concealed + 1] = r + 1
          end
        end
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
  const canvasWidth = 1040
  const paddingX = 20
  const headerHeight = 68
  const lineHeight = 20
  const maxImgWidth = canvasWidth - paddingX * 2 - 64
  const maxImgHeight = 260

  const bodyElements: string[] = []
  let y = headerHeight + 18
  const startRow = Math.max(1, telemetry.topline)
  const endRow = Math.min(lines.length, Math.max(telemetry.botline, telemetry.topline + telemetry.winHeight))

  let row = startRow
  while (row <= endRow) {
    const placement = placements.find((p) => p.range && p.range[0] === row)
    if (placement && existsSync(placement.src)) {
      const info = inspectPng(placement.src)
      const scale = Math.min(1, maxImgWidth / Math.max(1, info.width), maxImgHeight / Math.max(1, info.height))
      const drawW = Math.max(120, Math.round(info.width * scale))
      const drawH = Math.max(60, Math.round(info.height * scale))
      const b64 = readFileSync(placement.src).toString('base64')
      const rgbaMiB = ((info.width * info.height * 4) / (1024 * 1024)).toFixed(2)
      const caption = `INLINE IMAGE row ${row}..${placement.range[2]} | ${info.width}x${info.height} (${rgbaMiB} MiB RGBA) | sendCount=${placement.sendCount}`
      const cardW = Math.min(maxImgWidth + 16, Math.max(drawW + 16, Math.ceil(caption.length * 6.9) + 24))
      const cardH = drawH + 34
      bodyElements.push(
        `<text x="${paddingX}" y="${y + 14}" fill="#64748b" font-size="12">${String(row).padStart(4, ' ')}</text>`,
        `<rect x="${paddingX + 46}" y="${y}" width="${cardW}" height="${cardH}" rx="6" fill="#111827" stroke="#334155" stroke-width="1"/>`,
        `<text x="${paddingX + 56}" y="${y + 16}" fill="#93c5fd" font-size="11">${escapeXml(caption)}</text>`,
        `<image x="${paddingX + 54}" y="${y + 24}" width="${drawW}" height="${drawH}" href="data:image/png;base64,${b64}"/>`,
      )
      y += cardH + 10
      row = placement.range[2] + 1
      continue
    }
    if (!concealedSet.has(row)) {
      const lineText = (lines[row - 1] ?? '').slice(0, 110)
      const color = lineText.startsWith('#') ? '#7dd3fc' : lineText.startsWith('```') ? '#fbbf24' : '#e2e8f0'
      bodyElements.push(
        `<text x="${paddingX}" y="${y + 14}" fill="#64748b" font-size="12">${String(row).padStart(4, ' ')}</text>`,
        `<text x="${paddingX + 48}" y="${y + 14}" fill="${color}" font-size="13" xml:space="preserve">${escapeXml(lineText)}</text>`,
      )
      y += lineHeight
    }
    for (const errLine of errorsByRow[String(row)] ?? []) {
      bodyElements.push(
        `<text x="${paddingX + 48}" y="${y + 14}" fill="#f87171" font-size="12" xml:space="preserve">${escapeXml(errLine)}</text>`,
      )
      y += lineHeight
    }
    row += 1
  }

  const canvasHeight = Math.max(240, y + 24)
  const headerLine1 = `${telemetry.filename || 'buffer'} — ${telemetry.phase} | rows ${startRow}..${endRow}/${telemetry.totalLines}`
  const headerLine2 = `active placements: ${telemetry.activeCount}/${telemetry.totalBlocks} | live RGBA: ${telemetry.liveRgbaMiB} MiB | closed: ${telemetry.closedCount} | peak workers: ${telemetry.peakRenderConcurrency} | Snacks _img writes: ${telemetry.docImgCalls} (chart.mmd: ${telemetry.snacksCacheChartMmdFiles.length})`

  const svg = [
    `<svg xmlns="http://www.w3.org/2000/svg" width="${canvasWidth}" height="${canvasHeight}" viewBox="0 0 ${canvasWidth} ${canvasHeight}">`,
    `<rect width="100%" height="100%" fill="#0b1220"/>`,
    `<rect x="0" y="0" width="${canvasWidth}" height="${headerHeight}" fill="#1e293b"/>`,
    `<line x1="0" y1="${headerHeight}" x2="${canvasWidth}" y2="${headerHeight}" stroke="#334155" stroke-width="1"/>`,
    `<g font-family="ui-monospace, SFMono-Regular, Menlo, Monaco, Consolas, monospace">`,
    `<text x="${paddingX}" y="26" fill="#f8fafc" font-size="14" font-weight="bold">${escapeXml(headerLine1)}</text>`,
    `<text x="${paddingX}" y="49" fill="#38bdf8" font-size="12">${escapeXml(headerLine2)}</text>`,
    ...bodyElements,
    `</g>`,
    `</svg>`,
  ].join('\n')

  const svgPath = join(outDir, `${baseName}.svg`)
  writeFileSync(svgPath, svg, 'utf8')

  const pngPath = join(outDir, `${baseName}.png`)
  let renderedPng: string | null = null
  for (const bin of ['magick', 'convert']) {
    const res = spawnSync(bin, [svgPath, pngPath], { stdio: 'ignore' })
    if (res.status === 0 && existsSync(pngPath) && inspectPng(pngPath).valid) {
      renderedPng = pngPath
      break
    }
  }
  return { svgPath, pngPath: renderedPng }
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
    for _, ns_name in ipairs({ "mmdtoimg.fences", "mmdtoimg.fences.body" }) do
      local ns = vim.api.nvim_get_namespaces()[ns_name]
      if ns then
        for _, m in ipairs(vim.api.nvim_buf_get_extmarks(buf, ns, 0, -1, { details = true })) do
          local stop_row = (m[4] and m[4].end_row) or m[2]
          for r = m[2], stop_row do
            concealed[#concealed + 1] = r + 1
          end
        end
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
  opts: { clean?: boolean } = {},
) {
  const dir = join(outputsRoot, slug)
  if (opts.clean !== false) {
    rmSync(dir, { recursive: true, force: true })
  }
  mkdirSync(dir, { recursive: true })
  copyFileSync(fixturePath, join(dir, 'input.md'))

  const diagrams = placements.map((p, idx) => {
    const base = p.src.replace(/\.(light|dark)\.png$/, '')
    const darkPng = `${base}.dark.png`
    const lightPng = `${base}.light.png`
    const svg = `${base}.svg`
    const label = `diagram-${idx + 1}`

    const files: Record<string, string> = {}
    let dark: ReturnType<typeof inspectPng> | undefined
    let light: ReturnType<typeof inspectPng> | undefined
    if (existsSync(darkPng)) {
      copyFileSync(darkPng, join(dir, `${label}.dark.png`))
      dark = inspectPng(darkPng)
      files.dark = `${label}.dark.png`
    }
    if (existsSync(lightPng)) {
      copyFileSync(lightPng, join(dir, `${label}.light.png`))
      light = inspectPng(lightPng)
      files.light = `${label}.light.png`
    }
    if (existsSync(svg)) {
      copyFileSync(svg, join(dir, `${label}.svg`))
      files.svg = `${label}.svg`
    }

    return {
      label,
      anchorRow: p.pos[0],
      sendCount: p.sendCount,
      dark,
      light,
      files,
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
