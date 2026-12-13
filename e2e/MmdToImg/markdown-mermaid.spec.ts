import { spawnSync } from 'node:child_process'
import {
  copyFileSync,
  existsSync,
  mkdirSync,
  readFileSync,
  realpathSync,
  rmSync,
  writeFileSync,
} from 'node:fs'
import { dirname, join } from 'node:path'
import { fileURLToPath } from 'node:url'
import { beforeAll, describe, expect, it } from 'vitest'
import {
  captureBufferSnapshot,
  captureViewportScreenshot,
  captureViewportTelemetry,
  configureNvimTheme,
  getActivePlacements,
  getConcealLinesDetails,
  getDocImgCalls,
  getErrorLines,
  getFenceMarkCount,
  getModalState,
  getNotices,
  getProtocolEvents,
  getRenderJobs,
  getSnacksCacheChartFiles,
  getTerminalRequests,
  resizeUi,
  saveRenderedArtifacts,
  scrollUpToTop,
  setVisibilityPolicy,
  useSharedEditor,
  type ViewportTelemetry,
} from '../common/harness.js'
import { inspectPng, waitFor } from '../common/test-utils.js'

const suiteDir = dirname(fileURLToPath(import.meta.url))
const testdataDir = join(suiteDir, 'testdata')
const outputsRoot = join(suiteDir, 'outputs')

describe('Given a Markdown buffer without a Mermaid fence', () => {
  const getEditor = useSharedEditor()
  const fixture = join(testdataDir, 'plain.md')

  describe('When opened in Neovim', () => {
    beforeAll(async () => {
      const editor = getEditor()
      await editor.command(`edit ${fixture}`)
      // Allow the 150ms inline debounce timer to settle.
      await editor.lua('vim.wait(300, function() return false end)')
      const snapshot = await captureBufferSnapshot(editor, [])
      const events = await getProtocolEvents(editor)
      const { dir } = saveRenderedArtifacts(outputsRoot, 'plain-markdown', fixture, [], events, {
        placements: 0,
        fenceMarks: await getFenceMarkCount(editor),
        errorLines: await getErrorLines(editor),
      })
      writeFileSync(join(dir, 'rendered-buffer.snapshot.txt'), snapshot, 'utf8')
    })

    it('should create no image placements', async () => {
      // Arrange
      const editor = getEditor()

      // Act
      const placements = await getActivePlacements(editor)

      // Assert
      expect(placements).toEqual([])
    })

    it('should create no fence concealments', async () => {
      // Arrange
      const editor = getEditor()

      // Act
      const fenceMarks = await getFenceMarkCount(editor)

      // Assert
      expect(fenceMarks).toBe(0)
    })

    it('should create no error extmarks', async () => {
      // Arrange
      const editor = getEditor()

      // Act
      const errorLines = await getErrorLines(editor)

      // Assert
      expect(errorLines).toEqual([])
    })
  })
})

describe('Given a Markdown buffer with an inline Mermaid fence', () => {
  describe('When Mermaid parses cleanly (current PLAN.md diagrams)', () => {
    const getEditor = useSharedEditor()
    const fixture = join(testdataDir, 'plan-current.md')

    beforeAll(async () => {
      const editor = getEditor()
      await editor.command(`edit ${fixture}`)
      await waitFor(
        'both current PLAN.md diagrams rendered',
        () => getActivePlacements(editor),
        (items) => items.length === 2,
      )
    })

    it('should render valid active-theme PNGs within inline RGBA limits without eager opposite-theme or SVG outputs', async () => {
      // Arrange
      const editor = getEditor()

      // Act
      const placements = await getActivePlacements(editor)

      // Assert
      expect(placements).toHaveLength(2)
      for (const p of placements) {
        const base = p.src.replace(/\.(light|dark)\.png$/, '')
        const dark = inspectPng(`${base}.dark.png`)
        expect(dark.valid && dark.width > 0 && dark.height > 0).toBe(true)
        expect(Math.max(dark.width, dark.height)).toBeLessThanOrEqual(2400)
        expect(dark.width * dark.height * 4).toBeLessThanOrEqual(8 * 1024 * 1024)
        expect(existsSync(`${base}.light.png`)).toBe(false)
        expect(existsSync(`${base}.svg`)).toBe(false)
      }
    })

    it('should conceal fences and display inline placements with zero errors', async () => {
      // Arrange
      const editor = getEditor()

      // Act
      const placements = await getActivePlacements(editor)
      const errorLines = await getErrorLines(editor)
      const fenceMarks = await getFenceMarkCount(editor)
      const snapshot = await captureBufferSnapshot(editor, placements)

      // Assert
      expect(errorLines).toEqual([])
      expect(fenceMarks).toBe(4)
      expect(snapshot).toContain('[INLINE IMAGE: diagram-1.dark.png')
      expect(snapshot).toContain('[INLINE IMAGE: diagram-2.dark.png')
      expect(snapshot).not.toContain('```mermaid')
    })

    it('should re-transmit only the edited block after insert-mode hide and restore while keeping siblings mounted', async () => {
      // Arrange
      const editor = getEditor()
      const outDir = join(outputsRoot, 'inline-plan-current')
      rmSync(outDir, { recursive: true, force: true })
      mkdirSync(outDir, { recursive: true })
      const beforeTelemetry = await captureViewportTelemetry(editor, '01-before-insert')
      const beforeShot = await captureViewportScreenshot(editor, outDir, '01-before-insert', beforeTelemetry)
      await editor.lua('vim.api.nvim_win_set_cursor(0, { 4, 0 })')

      // Act
      await editor.keys('i')
      await waitFor(
        'first placement closed while editing',
        () => getActivePlacements(editor),
        (items) => items.length === 1,
      )
      const duringTelemetry = await captureViewportTelemetry(editor, '02-during-insert-block-1')
      const duringShot = await captureViewportScreenshot(editor, outDir, '02-during-insert-block1', duringTelemetry)

      await editor.keys('<Esc>')
      const restored = await waitFor(
        'both placements restored after leaving Insert mode',
        () => getActivePlacements(editor),
        (items) => items.length === 2,
      )
      const afterTelemetry = await captureViewportTelemetry(editor, '03-after-escape-restored')
      const afterShot = await captureViewportScreenshot(editor, outDir, '03-after-escape-restored', afterTelemetry)
      const events = await getProtocolEvents(editor)
      const snapshot = await captureBufferSnapshot(editor, restored)

      // Assert: edited block 1 re-transmits after close; untouched sibling block 2 stays mounted without churn
      expect(restored[0].sendCount).toBeGreaterThanOrEqual(2)
      expect(restored[1].sendCount).toBe(1)
      const { dir, diagrams } = saveRenderedArtifacts(
        outputsRoot,
        'inline-plan-current',
        fixture,
        restored,
        events,
        {
          errorLines: [],
          editedBlockRetransmitted: restored[0].sendCount >= 2,
          siblingPreservedWithoutChurn: restored[1].sendCount === 1,
          transitions: [beforeTelemetry, duringTelemetry, afterTelemetry],
        },
        { clean: false },
      )
      writeFileSync(join(dir, 'rendered-buffer.snapshot.txt'), snapshot, 'utf8')
      writeFileSync(
        join(dir, 'viewport-transitions.jsonl'),
        `${[beforeTelemetry, duringTelemetry, afterTelemetry].map((t) => JSON.stringify(t)).join('\n')}\n`,
        'utf8',
      )
      expect(existsSync(beforeShot.svgPath)).toBe(true)
      expect(existsSync(duringShot.svgPath)).toBe(true)
      expect(existsSync(afterShot.svgPath)).toBe(true)
      expect(diagrams).toHaveLength(2)
    })
  })

  describe('When Mermaid parses cleanly (original culprit syntax: \\n, quoted edge parens, ->, ;)', () => {
    const getEditor = useSharedEditor()
    const fixture = join(testdataDir, 'plan-original-culprit.md')

    beforeAll(async () => {
      const editor = getEditor()
      await editor.command(`edit ${fixture}`)
      await waitFor(
        'both original culprit diagrams rendered',
        () => getActivePlacements(editor),
        (items) => items.length === 2,
      )
    })

    it('should render valid active-theme PNGs within inline RGBA limits', async () => {
      // Arrange
      const editor = getEditor()

      // Act
      const placements = await getActivePlacements(editor)
      const events = await getProtocolEvents(editor)
      const { dir, diagrams } = saveRenderedArtifacts(
        outputsRoot,
        'inline-plan-original-culprit',
        fixture,
        placements,
        events,
        { errorLines: [] },
      )
      const snapshot = await captureBufferSnapshot(editor, placements)
      writeFileSync(join(dir, 'rendered-buffer.snapshot.txt'), snapshot, 'utf8')

      // Assert
      expect(diagrams).toHaveLength(2)
      for (const d of diagrams) {
        expect(d.dark?.valid && d.dark.width > 0 && d.dark.height > 0).toBe(true)
        expect(Math.max(d.dark!.width, d.dark!.height)).toBeLessThanOrEqual(2400)
        expect(d.dark!.width * d.dark!.height * 4).toBeLessThanOrEqual(8 * 1024 * 1024)
      }
    })

    it('should conceal fences and display inline placements with zero errors', async () => {
      // Arrange
      const editor = getEditor()

      // Act
      const placements = await getActivePlacements(editor)
      const errorLines = await getErrorLines(editor)
      const fenceMarks = await getFenceMarkCount(editor)
      const snapshot = await captureBufferSnapshot(editor, placements)

      // Assert
      expect(errorLines).toEqual([])
      expect(fenceMarks).toBe(4)
      expect(snapshot).toContain('[INLINE IMAGE: diagram-1.dark.png')
      expect(snapshot).toContain('[INLINE IMAGE: diagram-2.dark.png')
      expect(snapshot).not.toContain('```mermaid')
    })
  })

  describe('When Mermaid has syntax errors', () => {
    const getEditor = useSharedEditor()
    const fixture = join(testdataDir, 'invalid-mermaid.md')
    let initialErrorLines: string[] = []
    let beforeFixSnapshot = ''

    beforeAll(async () => {
      const editor = getEditor()
      await editor.command(`edit ${fixture}`)
      initialErrorLines = await waitFor(
        'inline error extmarks displayed',
        () => getErrorLines(editor),
        (lines) => lines.length > 0,
      )
      beforeFixSnapshot = await captureBufferSnapshot(editor, [])
    })

    it('should display a formatted inline error without concealing source or placing an image', async () => {
      // Arrange
      const editor = getEditor()

      // Act
      const placements = await getActivePlacements(editor)
      const fenceMarks = await getFenceMarkCount(editor)
      const errorText = initialErrorLines.join('\n')

      // Assert
      expect(placements).toEqual([])
      expect(fenceMarks).toBe(0)
      expect(initialErrorLines[0]).toContain('MmdToImg: Mermaid render failed')
      expect(errorText).toContain('Parse error')
      expect(errorText).not.toContain('puppeteer-core')
      expect(beforeFixSnapshot).toContain('```mermaid')
      expect(beforeFixSnapshot).toContain('! MmdToImg: Mermaid render failed')
      expect(beforeFixSnapshot).not.toContain('[INLINE IMAGE:')
    })

    it('should hide the error while editing in insert mode and restore the cached error on exit', async () => {
      // Arrange
      const editor = getEditor()
      await editor.lua('vim.api.nvim_win_set_cursor(0, { 4, 0 })')

      // Act
      await editor.keys('i')
      const hidden = await waitFor(
        'error extmarks hidden while editing',
        () => getErrorLines(editor),
        (lines) => lines.length === 0,
      )
      await editor.keys('<Esc>')
      const restored = await waitFor(
        'cached error restored on exit from Insert mode',
        () => getErrorLines(editor),
        (lines) => lines.length > 0,
      )

      // Assert
      expect(hidden).toEqual([])
      expect(restored).toEqual(initialErrorLines)
    })

    it('should clear the error and render a valid inline image once fixed', async () => {
      // Arrange
      const editor = getEditor()

      // Act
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
      const events = await getProtocolEvents(editor)
      const afterFixSnapshot = await captureBufferSnapshot(editor, recovered)

      // Assert
      expect(await getErrorLines(editor)).toEqual([])
      expect(afterFixSnapshot).toContain('[INLINE IMAGE: diagram-1.dark.png')
      expect(afterFixSnapshot).not.toContain('! MmdToImg: Mermaid render failed')
      const { dir, diagrams } = saveRenderedArtifacts(
        outputsRoot,
        'inline-invalid-and-recovery',
        fixture,
        recovered,
        events,
        {
          initialErrorLines,
          placementsDuringError: 0,
          fencesConcealedDuringError: 0,
          recoveredErrorLines: [],
        },
      )
      writeFileSync(join(dir, 'error-extmarks.txt'), `${initialErrorLines.join('\n')}\n`, 'utf8')
      writeFileSync(join(dir, 'before-fix.snapshot.txt'), beforeFixSnapshot, 'utf8')
      writeFileSync(join(dir, 'after-fix.snapshot.txt'), afterFixSnapshot, 'utf8')
      expect(diagrams[0].dark?.valid).toBe(true)
    })
  })

  describe('When theme is set to nvim and ColorScheme or background changes', () => {
    const getEditor = useSharedEditor()
    const fixture = join(testdataDir, 'scroll-long.md')

    beforeAll(async () => {
      const editor = getEditor()
      await configureNvimTheme(editor, '#d0d0d0', '#102030', 'dark')
      await editor.command(`edit ${fixture}`)
      await waitFor(
        'nvim-themed inline diagrams rendered',
        () => getActivePlacements(editor),
        (items) => items.length === 2,
      )
    })

    it('should apply the active editor highlight palette and render the new PNG variant on background change', async () => {
      // Arrange
      const editor = getEditor()
      const darkPlacements = await getActivePlacements(editor)
      const palette = await editor.lua<{ bg?: string; fg?: string }>(`
        local dark = require("mmdtoimg").settings().themes.dark or {}
        local vars = (dark.config and dark.config.themeVariables) or {}
        return { bg = vars.background or dark.background, fg = vars.primaryTextColor }
      `)

      // Act
      await editor.lua(`
        vim.o.background = "light"
        vim.api.nvim_exec_autocmds("OptionSet", { pattern = "background" })
      `)
      const lightPlacements = await waitFor(
        'inline placements switched to light variant',
        () => getActivePlacements(editor),
        (items) => items.length === 2 && items.every((p) => p.src.endsWith('.light.png')),
      )
      const events = await getProtocolEvents(editor)
      const { dir } = saveRenderedArtifacts(
        outputsRoot,
        'inline-nvim-theme',
        fixture,
        lightPlacements,
        events,
        {
          editorBgPresent: palette.bg === '#102030',
          editorFgPresent: palette.fg === '#d0d0d0',
          darkVariantInitial: darkPlacements.every((p) => p.src.endsWith('.dark.png')),
          lightVariantSelected: lightPlacements.every((p) => p.src.endsWith('.light.png')),
        },
      )

      // Assert
      expect(palette.bg).toBe('#102030')
      expect(palette.fg).toBe('#d0d0d0')
      expect(darkPlacements.every((p) => p.src.endsWith('.dark.png'))).toBe(true)
      expect(lightPlacements.every((p) => p.src.endsWith('.light.png'))).toBe(true)
      for (const p of lightPlacements) {
        expect(inspectPng(p.src).valid).toBe(true)
      }
      expect(existsSync(join(dir, 'summary.json'))).toBe(true)
    })
  })

  describe('When inline_source_visible policy overrides mode', () => {
    const getEditor = useSharedEditor()
    const fixture = join(testdataDir, 'scroll-long.md')

    beforeAll(async () => {
      const editor = getEditor()
      await editor.command(`edit ${fixture}`)
      await waitFor(
        'both diagrams rendered before policy override',
        () => getActivePlacements(editor),
        (items) => items.length === 2,
      )
    })

    it('should hide only the block whose policy returns true and restore on nil fallback', async () => {
      // Arrange
      const editor = getEditor()

      // Act: reveal block 1 (starts at line 7), keep block 2 (starts at line 25) rendered
      await setVisibilityPolicy(editor, { 7: true, 25: false })
      const partial = await waitFor(
        'only second block remains placed',
        () => getActivePlacements(editor),
        (items) => items.length === 1,
      )
      await setVisibilityPolicy(editor, null)
      const restored = await waitFor(
        'both blocks restored on nil fallback',
        () => getActivePlacements(editor),
        (items) => items.length === 2,
      )
      const events = await getProtocolEvents(editor)
      const { dir } = saveRenderedArtifacts(
        outputsRoot,
        'inline-visibility-policy',
        fixture,
        restored,
        events,
        {
          partialPlacementRow: partial[0]?.pos[0],
          restoredCount: restored.length,
        },
      )

      // Assert
      expect(partial).toHaveLength(1)
      expect(partial[0].pos[0]).toBeGreaterThan(20)
      expect(restored).toHaveLength(2)
      expect(existsSync(join(dir, 'summary.json'))).toBe(true)
    })
  })

  describe('When scrolling up across concealed image rows on Neovim 0.11.4+', () => {
    const getEditor = useSharedEditor()
    const fixture = join(testdataDir, 'scroll-long.md')

    beforeAll(async () => {
      const editor = getEditor()
      await editor.command(`edit ${fixture}`)
      await waitFor(
        'diagrams rendered for scroll guard test',
        () => getActivePlacements(editor),
        (items) => items.length === 2,
      )
    })

    it('should advance upward to line 1 without stalling and clean up mappings on detach', async () => {
      // Arrange
      const editor = getEditor()

      // Act
      const result = await scrollUpToTop(editor)
      const outDir = join(outputsRoot, 'inline-scroll-guard')
      rmSync(outDir, { recursive: true, force: true })
      mkdirSync(outDir, { recursive: true })
      writeFileSync(join(outDir, 'summary.json'), `${JSON.stringify(result, null, 2)}\n`, 'utf8')

      // Assert
      expect(result.hasMappingBeforeDetach).toBe(true)
      expect(result.stalled).toBe(false)
      expect(result.reachedTop).toBe(true)
      expect(result.mappingClearedAfterDetach).toBe(true)
    })
  })

  describe('When a 14-diagram multi-section Markdown document is opened, scrolled, and reloaded externally', () => {
    const getEditor = useSharedEditor()
    const fixture = join(testdataDir, 'multi-diagram-14.md')
    const proofDir = join(outputsRoot, 'inline-multi-diagram-14')
    const transitions: ViewportTelemetry[] = []

    beforeAll(async () => {
      rmSync(proofDir, { recursive: true, force: true })
      mkdirSync(proofDir, { recursive: true })
      const editor = getEditor()
      await editor.command(`edit ${fixture}`)
      await waitFor(
        'top viewport diagrams rendered',
        () => getActivePlacements(editor),
        (items) => items.length >= 2,
      )
      // Give the viewport window a brief settle period so windowed margin blocks finish mounting.
      await editor.lua('vim.wait(300, function() return false end)')
    })

    it('should window active placements to the visible viewport instead of mounting all 14 diagrams', async () => {
      // Arrange
      const editor = getEditor()

      // Act
      const topPlacements = await getActivePlacements(editor)
      const telemetry = await captureViewportTelemetry(editor, '01-top-viewport')
      transitions.push(telemetry)
      const snapshot = await captureBufferSnapshot(editor, topPlacements)
      const shot = await captureViewportScreenshot(editor, proofDir, '01-viewport-top', telemetry)
      writeFileSync(join(proofDir, '01-viewport-top.snapshot.txt'), snapshot, 'utf8')

      // Assert
      expect(telemetry.totalBlocks).toBe(14)
      expect(topPlacements.length).toBeGreaterThanOrEqual(2)
      expect(topPlacements.length).toBeLessThanOrEqual(4)
      expect(topPlacements[0].pos[0]).toBeLessThan(20)
      expect(telemetry.liveRgbaBytes).toBeLessThan(16 * 1024 * 1024)
      expect(telemetry.maxSingleImageRgbaMiB).toBeLessThanOrEqual(4)
      expect(existsSync(shot.svgPath)).toBe(true)
    })

    it('should unmount off-screen top diagrams and render bottom diagrams via priority bounded concurrency', async () => {
      // Arrange
      const editor = getEditor()

      // Act
      await editor.lua(`
        vim.cmd("normal! G")
        vim.cmd("normal! zb")
        vim.api.nvim_exec_autocmds("WinScrolled", { buffer = 0 })
      `)
      const bottomPlacements = await waitFor(
        'bottom viewport diagrams rendered and top unmounted',
        () => getActivePlacements(editor),
        (items) => items.length >= 1 && items.every((p) => p.pos[0] > 280),
      )
      await editor.lua('vim.wait(250, function() return false end)')
      const finalBottom = await getActivePlacements(editor)
      const telemetry = await captureViewportTelemetry(editor, '02-scrolled-bottom')
      transitions.push(telemetry)
      const snapshot = await captureBufferSnapshot(editor, finalBottom)
      const shot = await captureViewportScreenshot(editor, proofDir, '02-viewport-bottom', telemetry)
      writeFileSync(join(proofDir, '02-viewport-bottom.snapshot.txt'), snapshot, 'utf8')

      const renderJobs = await getRenderJobs(editor)
      const events = await getProtocolEvents(editor)
      const peakConcurrency = Math.max(...renderJobs.map((j) => j.peak_active))

      // Assert
      expect(finalBottom.length).toBeGreaterThanOrEqual(1)
      expect(finalBottom.length).toBeLessThanOrEqual(4)
      expect(finalBottom[finalBottom.length - 1].pos[0]).toBeGreaterThan(340)
      expect(telemetry.closedCount).toBeGreaterThanOrEqual(2)
      expect(telemetry.liveRgbaBytes).toBeLessThan(16 * 1024 * 1024)
      expect(peakConcurrency).toBeGreaterThanOrEqual(2)
      expect(peakConcurrency).toBeLessThanOrEqual(3)
      expect(renderJobs.every((j) => j.variant === 'dark')).toBe(true)
      expect(renderJobs.every((j) => j.outputs?.dark_png === true && j.outputs?.light_png === false && j.outputs?.svg === false)).toBe(true)
      expect(events.some((e) => e.kind === 'delete_image')).toBe(true)
      expect(existsSync(shot.svgPath)).toBe(true)
    })

    it('should bypass Snacks.image.doc._img with zero chart.mmd disk churn and refresh on external reload events', async () => {
      // Arrange
      const editor = getEditor()
      const beforeCalls = await getDocImgCalls(editor)

      // Act 1: invoke Snacks.image.doc._img for an owned top-level Mermaid fence (lines 7-11) vs non-mermaid
      const bypassCheck = await editor.lua<{ ownedBypassed: boolean; nonMermaidAllowed: boolean }>(`
        local buf = vim.api.nvim_get_current_buf()
        local owned = package.loaded.snacks.image.doc._img({
          buf = buf,
          lang = "mermaid",
          meta = { ["image.ext"] = "chart.mmd" },
          pos = {
            node = { range = function() return 6, 0, 0, 11, 0, 0 end },
            meta = {},
          },
        })
        local non_mermaid = package.loaded.snacks.image.doc._img({
          buf = buf,
          lang = "markdown",
          meta = { ["image.type"] = "image" },
          pos = {
            node = { range = function() return 0, 0, 0, 0, 10, 0 end },
            meta = {},
          },
        })
        return { ownedBypassed = owned == nil, nonMermaidAllowed = non_mermaid ~= nil }
      `)
      const afterCalls = await getDocImgCalls(editor)
      const chartFilesOnDisk = await getSnacksCacheChartFiles(editor)

      // Act 2: external edit + FileChangedShellPost
      const beforeSrc1 = (await getActivePlacements(editor)).map((p) => p.src).sort()
      await editor.lua(`
        local buf = vim.api.nvim_get_current_buf()
        local count = vim.api.nvim_buf_line_count(buf)
        vim.api.nvim_buf_set_lines(buf, count - 2, count - 1, false, { "  Restart14 --> FileChanged14[FileChangedShellPost]" })
        vim.api.nvim_exec_autocmds("FileChangedShellPost", { buffer = buf })
      `)
      const afterFileChanged = await waitFor(
        'reloaded diagram rendered after FileChangedShellPost',
        () => getActivePlacements(editor),
        (items) => {
          const srcs = items.map((p) => p.src).sort()
          return srcs.length >= 1 && JSON.stringify(srcs) !== JSON.stringify(beforeSrc1)
        },
      )
      transitions.push(await captureViewportTelemetry(editor, '03-after-file-changed-shell-post'))

      // Act 3: external edit + FocusGained
      const beforeSrc2 = afterFileChanged.map((p) => p.src).sort()
      await editor.lua(`
        local buf = vim.api.nvim_get_current_buf()
        local count = vim.api.nvim_buf_line_count(buf)
        vim.api.nvim_buf_set_lines(buf, count - 2, count - 1, false, { "  Restart14 --> FocusGained14[FocusGained]" })
        vim.api.nvim_exec_autocmds("FocusGained", { buffer = buf })
      `)
      const afterFocusGained = await waitFor(
        'reloaded diagram rendered after FocusGained',
        () => getActivePlacements(editor),
        (items) => {
          const srcs = items.map((p) => p.src).sort()
          return srcs.length >= 1 && JSON.stringify(srcs) !== JSON.stringify(beforeSrc2)
        },
      )
      transitions.push(await captureViewportTelemetry(editor, '04-after-focus-gained'))

      // Act 4: external edit + mmdtoimg.refresh()
      const beforeSrc3 = afterFocusGained.map((p) => p.src).sort()
      await editor.lua(`
        local buf = vim.api.nvim_get_current_buf()
        local count = vim.api.nvim_buf_line_count(buf)
        vim.api.nvim_buf_set_lines(buf, count - 2, count - 1, false, { "  Restart14 --> ManualRefresh14[mmdtoimg.refresh]" })
        require("mmdtoimg").refresh()
      `)
      const afterRefresh = await waitFor(
        'reloaded diagram rendered after mmdtoimg.refresh()',
        () => getActivePlacements(editor),
        (items) => {
          const srcs = items.map((p) => p.src).sort()
          return srcs.length >= 1 && JSON.stringify(srcs) !== JSON.stringify(beforeSrc3)
        },
      )
      const reloadTelemetry = await captureViewportTelemetry(editor, '05-after-manual-refresh')
      transitions.push(reloadTelemetry)

      // Persist complete human-verifiable proof bundle (screenshots, snapshots, protocol + scheduler + cache logs).
      const events = await getProtocolEvents(editor)
      const renderJobs = await getRenderJobs(editor)
      const reloadSnapshot = await captureBufferSnapshot(editor, afterRefresh)
      const reloadShot = await captureViewportScreenshot(editor, proofDir, '03-viewport-after-reload', reloadTelemetry)
      const snacksCacheAudit = {
        ownedMermaidBypassed: bypassCheck.ownedBypassed,
        nonMermaidImagePassedThrough: bypassCheck.nonMermaidAllowed,
        docImgCallsBefore: beforeCalls,
        docImgCallsAfterOwnedAndOneNonMermaid: afterCalls,
        ownedMermaidDiskWrites: afterCalls - beforeCalls - 1,
        snacksCacheChartMmdFiles: chartFilesOnDisk,
      }

      copyFileSync(fixture, join(proofDir, 'input.md'))
      writeFileSync(join(proofDir, '03-viewport-after-reload.snapshot.txt'), reloadSnapshot, 'utf8')
      writeFileSync(
        join(proofDir, 'viewport-transitions.jsonl'),
        `${transitions.map((t) => JSON.stringify(t)).join('\n')}\n`,
        'utf8',
      )
      writeFileSync(
        join(proofDir, 'render-jobs.jsonl'),
        `${renderJobs.map((j) => JSON.stringify(j)).join('\n')}\n`,
        'utf8',
      )
      writeFileSync(
        join(proofDir, 'events.jsonl'),
        `${events.map((e) => JSON.stringify(e)).join('\n')}\n`,
        'utf8',
      )
      writeFileSync(join(proofDir, 'snacks-cache-audit.json'), `${JSON.stringify(snacksCacheAudit, null, 2)}\n`, 'utf8')
      writeFileSync(
        join(proofDir, 'summary.json'),
        `${JSON.stringify(
          {
            slug: 'inline-multi-diagram-14',
            totalDiagramsInDoc: 14,
            peakRenderConcurrency: Math.max(...renderJobs.map((j) => j.peak_active)),
            totalRenderJobsExecuted: renderJobs.length,
            activeOnlyVariantVerified: renderJobs.every((j) => j.variant === 'dark' && j.outputs?.light_png === false),
            snacksCacheAudit,
            transitions,
            screenshots: {
              top: '01-viewport-top.png',
              bottom: '02-viewport-bottom.png',
              afterReload: '03-viewport-after-reload.png',
            },
          },
          null,
          2,
        )}\n`,
        'utf8',
      )

      // Assert
      expect(bypassCheck.ownedBypassed).toBe(true)
      expect(bypassCheck.nonMermaidAllowed).toBe(true)
      expect(afterCalls - beforeCalls).toBe(1) // Only the non-mermaid image invoked _img; owned Mermaid had 0 writes
      expect(chartFilesOnDisk).toEqual([])
      expect(afterRefresh.length).toBeGreaterThanOrEqual(1)
      expect(existsSync(reloadShot.svgPath)).toBe(true)
    })
  })
})

describe('Given a Markdown buffer with a linked Mermaid file', () => {
  const linkedTestdata = join(testdataDir, 'linked')

  describe('When the linked .mmd parses cleanly and is rendered via :MmdToImg', () => {
    const getEditor = useSharedEditor()
    const outDir = join(outputsRoot, 'linked-valid')
    const docPath = join(outDir, 'doc.md')
    const mmdPath = join(outDir, 'diagram.mmd')

    beforeAll(async () => {
      rmSync(outDir, { recursive: true, force: true })
      mkdirSync(outDir, { recursive: true })
      copyFileSync(join(linkedTestdata, 'doc.md'), docPath)
      copyFileSync(join(linkedTestdata, 'diagram.mmd'), mmdPath)

      const editor = getEditor()
      await editor.command(`MmdToImg ${mmdPath}`)
      await waitFor(
        'linked diagram outputs written',
        async () =>
          existsSync(join(outDir, 'diagram.dark.png')) &&
          existsSync(join(outDir, 'diagram.light.png')) &&
          existsSync(join(outDir, 'diagram.svg')),
      )
    })

    it('should write valid light/dark PNGs and adaptive SVG beside the .mmd file', () => {
      // Arrange & Act
      const dark = inspectPng(join(outDir, 'diagram.dark.png'))
      const light = inspectPng(join(outDir, 'diagram.light.png'))
      const svg = readFileSync(join(outDir, 'diagram.svg'), 'utf8')

      // Assert
      expect(dark.valid && dark.width > 0 && dark.height > 0).toBe(true)
      expect(light.valid && light.width > 0 && light.height > 0).toBe(true)
      expect(svg).toContain('prefers-color-scheme: dark')
    })

    it('should resolve the Markdown SVG link to the active theme PNG', async () => {
      // Arrange
      const editor = getEditor()

      // Act
      await editor.lua('vim.o.background = "dark"')
      const resolvedDark = await editor.value<string>(
        'require("mmdtoimg").resolve(..., "diagram.svg")',
        docPath,
      )
      await editor.lua('vim.o.background = "light"')
      const resolvedLight = await editor.value<string>(
        'require("mmdtoimg").resolve(..., "diagram.svg")',
        docPath,
      )

      // Assert
      expect(realpathSync(resolvedDark)).toBe(realpathSync(join(outDir, 'diagram.dark.png')))
      expect(realpathSync(resolvedLight)).toBe(realpathSync(join(outDir, 'diagram.light.png')))
      writeFileSync(
        join(outDir, 'summary.json'),
        `${JSON.stringify(
          {
            slug: 'linked-valid',
            dark: inspectPng(join(outDir, 'diagram.dark.png')),
            light: inspectPng(join(outDir, 'diagram.light.png')),
            resolvedDark: realpathSync(resolvedDark),
            resolvedLight: realpathSync(resolvedLight),
          },
          null,
          2,
        )}\n`,
        'utf8',
      )
    })
  })

  describe('When the linked .mmd has syntax errors and is rendered via :MmdToImg', () => {
    const getEditor = useSharedEditor()
    const outDir = join(outputsRoot, 'linked-invalid')
    const mmdPath = join(outDir, 'diagram.mmd')
    let priorSvg = ''

    beforeAll(async () => {
      rmSync(outDir, { recursive: true, force: true })
      mkdirSync(outDir, { recursive: true })
      // Seed valid outputs first so we verify failure preserves them.
      copyFileSync(join(linkedTestdata, 'diagram.mmd'), mmdPath)
      const editor = getEditor()
      await editor.command(`MmdToImg ${mmdPath}`)
      await waitFor('prior valid outputs written', async () =>
        existsSync(join(outDir, 'diagram.svg')),
      )
      priorSvg = readFileSync(join(outDir, 'diagram.svg'), 'utf8')

      // Overwrite with broken syntax and re-render via :MmdToImg.
      copyFileSync(join(linkedTestdata, 'broken.mmd'), mmdPath)
      const noticesBefore = (await getNotices(editor)).length
      await editor.command(`MmdToImg ${mmdPath}`)
      await waitFor(
        'error notification emitted',
        async () => (await getNotices(editor)).length > noticesBefore,
      )
    })

    it('should report the parse error via vim.notify', async () => {
      // Arrange
      const editor = getEditor()

      // Act
      const notices = await getNotices(editor)
      const latest = notices[notices.length - 1]
      writeFileSync(
        join(outDir, 'notices.txt'),
        `${notices.map((n) => n.msg).join('\n---\n')}\n`,
        'utf8',
      )

      // Assert
      expect(latest?.msg).toContain('MmdToImg:')
      expect(latest?.msg).toContain('Parse error')
    })

    it('should preserve prior valid outputs without writing corrupt PNGs', () => {
      // Arrange & Act
      const dark = inspectPng(join(outDir, 'diagram.dark.png'))
      const light = inspectPng(join(outDir, 'diagram.light.png'))
      const currentSvg = readFileSync(join(outDir, 'diagram.svg'), 'utf8')

      // Assert
      expect(dark.valid).toBe(true)
      expect(light.valid).toBe(true)
      expect(currentSvg).toBe(priorSvg)
      writeFileSync(
        join(outDir, 'summary.json'),
        `${JSON.stringify(
          {
            slug: 'linked-invalid',
            priorSvgPreserved: currentSvg === priorSvg,
            dark,
            light,
          },
          null,
          2,
        )}\n`,
        'utf8',
      )
    })
  })

  describe('When rendered via :MmdToImgAll with excluded directories', () => {
    const getEditor = useSharedEditor()
    const outDir = join(outputsRoot, 'standalone-render-all')
    const ignoredDir = join(outDir, 'node_modules')

    beforeAll(async () => {
      rmSync(outDir, { recursive: true, force: true })
      mkdirSync(ignoredDir, { recursive: true })
      copyFileSync(join(linkedTestdata, 'diagram.mmd'), join(outDir, 'diagram.mmd'))
      copyFileSync(join(linkedTestdata, 'broken.mmd'), join(ignoredDir, 'ignored.mmd'))

      const editor = getEditor()
      const noticesBefore = (await getNotices(editor)).length
      await editor.command(`MmdToImgAll ${outDir}`)
      await waitFor(
        'MmdToImgAll completion notice emitted',
        async () => (await getNotices(editor)).length > noticesBefore,
      )
    })

    it('should render valid .mmd files and skip excluded directories', async () => {
      // Arrange
      const editor = getEditor()

      // Act
      const dark = inspectPng(join(outDir, 'diagram.dark.png'))
      const light = inspectPng(join(outDir, 'diagram.light.png'))
      const svg = readFileSync(join(outDir, 'diagram.svg'), 'utf8')
      const notices = await getNotices(editor)
      const latest = notices[notices.length - 1]
      writeFileSync(
        join(outDir, 'summary.json'),
        `${JSON.stringify({ slug: 'standalone-render-all', notice: latest?.msg, dark, light }, null, 2)}\n`,
        'utf8',
      )

      // Assert
      expect(dark.valid && dark.width > 0).toBe(true)
      expect(light.valid && light.width > 0).toBe(true)
      expect(svg).toContain('prefers-color-scheme: dark')
      expect(existsSync(join(ignoredDir, 'ignored.svg'))).toBe(false)
      expect(latest?.msg).toContain('rendered 1 diagrams')
    })
  })

  describe('When auto_render is enabled and a .mmd buffer is saved', () => {
    const getEditor = useSharedEditor()
    const outDir = join(outputsRoot, 'standalone-auto-render')
    const mmdPath = join(outDir, 'diagram.mmd')

    beforeAll(async () => {
      rmSync(outDir, { recursive: true, force: true })
      mkdirSync(outDir, { recursive: true })
      copyFileSync(join(linkedTestdata, 'diagram.mmd'), mmdPath)

      const editor = getEditor()
      await editor.lua('require("mmdtoimg").setup({ auto_render = true })')
      await editor.command(`edit ${mmdPath}`)
      await editor.command('write')
      await waitFor(
        'BufWritePost auto-render outputs written',
        async () =>
          existsSync(join(outDir, 'diagram.dark.png')) &&
          existsSync(join(outDir, 'diagram.light.png')) &&
          existsSync(join(outDir, 'diagram.svg')),
      )
    })

    it('should publish valid PNGs and adaptive SVG on BufWritePost', () => {
      // Arrange & Act
      const dark = inspectPng(join(outDir, 'diagram.dark.png'))
      const light = inspectPng(join(outDir, 'diagram.light.png'))
      const svg = readFileSync(join(outDir, 'diagram.svg'), 'utf8')
      writeFileSync(
        join(outDir, 'summary.json'),
        `${JSON.stringify({ slug: 'standalone-auto-render', dark, light }, null, 2)}\n`,
        'utf8',
      )

      // Assert
      expect(dark.valid && dark.width > 0).toBe(true)
      expect(light.valid && light.width > 0).toBe(true)
      expect(svg).toContain('prefers-color-scheme: dark')
    })
  })
})

describe('Given a Markdown buffer in a wide window (160x48)', () => {
  const getEditor = useSharedEditor()
  const fixture = join(testdataDir, 'wrapped-wide.md')

  beforeAll(async () => {
    const editor = getEditor()
    await resizeUi(editor, 160, 48)
    await editor.command('set wrap')
    await editor.command(`edit ${fixture}`)
    await waitFor(
      'wrapped-wide diagram rendered',
      () => getActivePlacements(editor),
      (items) => items.length === 1,
    )
    const placements = await getActivePlacements(editor)
    const snapshot = await captureBufferSnapshot(editor, placements)
    const events = await getProtocolEvents(editor)
    const conceal = await getConcealLinesDetails(editor)
    const { dir } = saveRenderedArtifacts(outputsRoot, 'wide-wrapped-inline', fixture, placements, events, {
      placements: placements.length,
      maxWidth: placements[0]?.maxWidth,
      maxHeight: placements[0]?.maxHeight,
      conceal,
    })
    writeFileSync(join(dir, 'rendered-buffer.snapshot.txt'), snapshot, 'utf8')
    const telemetry = await captureViewportTelemetry(editor, 'wide-wrapped-inline')
    await captureViewportScreenshot(editor, dir, 'viewport-screenshot', telemetry)
  })

  describe('When an inline Mermaid block renders', () => {
    it('then placement width exceeds 80 columns', async () => {
      // Arrange
      const editor = getEditor()

      // Act
      const placements = await getActivePlacements(editor)

      // Assert
      expect(placements).toHaveLength(1)
      expect(placements[0]!.maxWidth).toBeGreaterThan(80)
    })

    it('then placement height stays within 75% of window height', async () => {
      // Arrange
      const editor = getEditor()

      // Act
      const placements = await getActivePlacements(editor)
      const winHeight = await editor.value<number>('vim.api.nvim_win_get_height(0)')

      // Assert
      expect(placements[0]!.maxHeight).toBeLessThanOrEqual(Math.floor(winHeight * 0.75))
    })
  })

  describe('When wrap is enabled on a wide-line Mermaid block (wrapped-wide.md)', () => {
    it('then fence and surplus body lines collapse with conceal_lines', async () => {
      // Arrange
      const editor = getEditor()

      // Act
      const placements = await getActivePlacements(editor)
      const conceal = await getConcealLinesDetails(editor)

      // Assert
      expect(placements[0]!.range[0]).toBe(placements[0]!.range[2])
      expect(conceal.fenceMarks).toBe(2)
      expect(conceal.bodyMarks).toBe(1)
      expect(conceal.allUseConcealLines).toBe(true)
    })

    it('then rendered-buffer.snapshot.txt records zero trailing blank rows', () => {
      // Arrange & Act
      const snapshotPath = join(outputsRoot, 'wide-wrapped-inline', 'rendered-buffer.snapshot.txt')
      const snapshot = readFileSync(snapshotPath, 'utf8')

      // Assert
      expect(existsSync(snapshotPath)).toBe(true)
      expect(snapshot).toContain('Closing line immediately after the Mermaid block.')
      expect(snapshot).not.toContain('A[')
    })
  })
})

describe('Given a Markdown buffer with rendered diagrams and :MmdToImgView', () => {
  const getEditor = useSharedEditor()
  const fixture = join(testdataDir, 'wrapped-wide.md')

  beforeAll(async () => {
    const editor = getEditor()
    await resizeUi(editor, 160, 48)
    await editor.command(`edit ${fixture}`)
    await waitFor(
      'diagram ready before modal tests',
      () => getActivePlacements(editor),
      (items) => items.length === 1,
    )
  })

  describe('When :MmdToImgView runs on plain text', () => {
    let noticeCountBefore = 0

    beforeAll(async () => {
      const editor = getEditor()
      await editor.lua('vim.api.nvim_win_set_cursor(0, { 1, 0 })')
      noticeCountBefore = (await getNotices(editor)).length
      await editor.command('MmdToImgView')
    })

    it('then a warning notice fires', async () => {
      // Arrange
      const editor = getEditor()

      // Act
      const notices = await getNotices(editor)

      // Assert
      expect(notices.length).toBeGreaterThan(noticeCountBefore)
      expect(notices[notices.length - 1]!.msg).toContain('No Mermaid block')
    })

    it('then no modal window opens', async () => {
      // Arrange
      const editor = getEditor()

      // Act
      const modal = await getModalState(editor)

      // Assert
      expect(modal.open).toBe(false)
    })
  })

  describe('When :MmdToImgView runs on a Mermaid block', () => {
    beforeAll(async () => {
      const editor = getEditor()
      await editor.lua('vim.api.nvim_win_set_cursor(0, { 6, 0 })')
      await editor.command('MmdToImgView')
      await waitFor(
        'modal opened with initial image',
        () => getModalState(editor),
        (state) => state.open && typeof state.pngPath === 'string',
      )
    })

    it('then the modal opens at fit zoom', async () => {
      // Arrange
      const editor = getEditor()

      // Act
      const modal = await getModalState(editor)

      // Assert
      expect(modal.open).toBe(true)
      expect(modal.zoomPct).toBe(100)
    })

    it('then an initial Kitty virtual placement is sent', async () => {
      // Arrange
      const editor = getEditor()

      // Act
      const puts = (await getTerminalRequests(editor)).filter((r) => r.a === 'p' && r.U === 1)

      // Assert
      expect(puts.length).toBeGreaterThanOrEqual(1)
      const first = puts[puts.length - 1]!
      expect(first.c).toBeGreaterThan(0)
      expect(first.r).toBeGreaterThan(0)
    })
  })

  describe('Given an open modal viewer (converged state)', () => {
    const outDir = join(outputsRoot, 'modal-zoom-pan')
    const stepTelemetry: Record<string, unknown>[] = []
    let imgIdBeforeClose = 0
    let hiresZoomBefore = 0
    let hiresCxBefore = 0

    const saveCurrentModalFrame = async (editor: ReturnType<typeof getEditor>, filename: string, stepName: string) => {
      mkdirSync(outDir, { recursive: true })
      const info = await editor.lua<{
        pngPath?: string
        magickFile?: string
        rgbaSize?: { w: number; h: number }
        rect?: { x: number; y: number; w: number; h: number; dst_cols: number; dst_rows: number }
        title?: string
        zoomPct?: number
        cx?: number
        cy?: number
        imgW?: number
        imgH?: number
      }>(`
        local viewer = require("mmdtoimg").viewer
        local a = viewer.modal.active
        local st = a and a.vp and viewer.viewport.status(a.vp) or nil
        return {
          pngPath = a and a.png_path or nil,
          magickFile = a and a.magick_file or nil,
          rgbaSize = a and a.last_rgba_size or nil,
          rect = a and a.last_rect or nil,
          title = a and a.title or nil,
          zoomPct = st and st.zoom_pct or nil,
          cx = a and a.vp and a.vp.cx or nil,
          cy = a and a.vp and a.vp.cy or nil,
          imgW = a and a.vp and a.vp.img_w or nil,
          imgH = a and a.vp and a.vp.img_h or nil,
        }
      `)
      const dest = join(outDir, filename)
      if (info.magickFile && info.magickFile.endsWith('.rgba') && info.rgbaSize && existsSync(info.magickFile)) {
        spawnSync('magick', [
          '-size',
          `${info.rgbaSize.w}x${info.rgbaSize.h}`,
          '-depth',
          '8',
          `rgba:${info.magickFile}`,
          dest,
        ])
      } else if (info.magickFile && existsSync(info.magickFile)) {
        copyFileSync(info.magickFile, dest)
      } else if (info.pngPath && existsSync(info.pngPath)) {
        copyFileSync(info.pngPath, dest)
      }
      stepTelemetry.push({ step: stepName, file: filename, ...info })
      return info
    }

    it('when pressing +, l, and h, then viewport zooms and pans right and left via fast in-memory RGBA crop and saves visual PNGs', async () => {
      // Arrange
      const editor = getEditor()
      rmSync(outDir, { recursive: true, force: true })
      mkdirSync(outDir, { recursive: true })
      await waitFor(
        'initial RGBA buffer decoded',
        () => editor.lua<boolean>('return require("mmdtoimg").viewer.modal.active.rgba_buf ~= nil'),
        (ready) => ready === true,
      )
      await saveCurrentModalFrame(editor, '01-fit.png', 'fit')

      // Act: zoom in with +++
      await editor.keys('+++')
      await waitFor(
        'modal zoomed',
        () => getModalState(editor),
        (state) => state.open && (state.zoomPct ?? 100) > 200,
      )
      const zoomedInfo = await saveCurrentModalFrame(editor, '02-zoomed.png', 'zoomed')

      // Act: pan right with l
      await editor.keys('l')
      await waitFor(
        'panned right',
        () => editor.lua<number>('return require("mmdtoimg").viewer.modal.active.last_rect.x'),
        (x) => x > (zoomedInfo.rect?.x ?? 0),
      )
      const rightInfo = await saveCurrentModalFrame(editor, '03-panned-right.png', 'panned-right')

      // Act: pan left with h
      await editor.keys('h')
      await waitFor(
        'panned left',
        () => editor.lua<number>('return require("mmdtoimg").viewer.modal.active.last_rect.x'),
        (x) => x < (rightInfo.rect?.x ?? 0),
      )
      const leftInfo = await saveCurrentModalFrame(editor, '04-panned-left.png', 'panned-left')

      const modal = await getModalState(editor)
      hiresZoomBefore = modal.zoomPct ?? 100
      hiresCxBefore = modal.cx ?? 0.5

      // Assert
      expect(zoomedInfo.rect!.w).toBeLessThan(modal.imgW!)
      expect(rightInfo.rect!.x).toBeGreaterThan(zoomedInfo.rect!.x)
      expect(leftInfo.rect!.x).toBeLessThan(rightInfo.rect!.x)
      expect(modal.title).toContain(`${modal.zoomPct}%`)
      expect(existsSync(join(outDir, '01-fit.png'))).toBe(true)
      expect(existsSync(join(outDir, '02-zoomed.png'))).toBe(true)
      expect(existsSync(join(outDir, '03-panned-right.png'))).toBe(true)
      expect(existsSync(join(outDir, '04-panned-left.png'))).toBe(true)
    })

    it('when the background hi-res render finishes, then the modal swaps to the higher-resolution PNG while preserving zoom and focal center', async () => {
      // Arrange
      const editor = getEditor()

      // Act
      await waitFor(
        'hi-res viewer render and RGBA decode complete',
        () =>
          editor.lua<{ open: boolean; loading: boolean; hasRgba: boolean }>(`
            local a = require("mmdtoimg").viewer.modal.active
            if not a or a.closed then return { open = false, loading = false, hasRgba = false } end
            return { open = true, loading = a.loading_hires == true, hasRgba = a.rgba_buf ~= nil and a.rgba_src == a.png_path }
          `),
        (st) => st.open && !st.loading && st.hasRgba,
        60000,
      )
      await saveCurrentModalFrame(editor, '05-hires-zoomed.png', 'hires-zoomed')
      const modal = await getModalState(editor)

      // Assert
      expect(modal.pngPath).toContain('/viewer/')
      expect(modal.imgW).toBeGreaterThan(2000)
      expect(modal.zoomPct).toBe(hiresZoomBefore)
      expect(Math.abs((modal.cx ?? 0.5) - hiresCxBefore)).toBeLessThan(0.05)
      expect(existsSync(join(outDir, '05-hires-zoomed.png'))).toBe(true)
    })

    it('when pressing f and then -, then viewport resets to 100% and zooms out cleanly below 100%', async () => {
      // Arrange
      const editor = getEditor()

      // Act: reset to 100% with f
      await editor.keys('f')
      await waitFor(
        'modal zoom reset to 100% via f',
        () => getModalState(editor),
        (state) => state.open && state.zoomPct === 100,
      )
      const resetInfo = await saveCurrentModalFrame(editor, '06-reset-f.png', 'reset-f')

      // Act: zoom out below 100% with -
      await editor.keys('-')
      await waitFor(
        'modal zoomed out below 100%',
        () => getModalState(editor),
        (state) => state.open && (state.zoomPct ?? 100) < 100,
      )
      const zoomedOutInfo = await saveCurrentModalFrame(editor, '07-zoomed-out.png', 'zoomed-out')
      const modal = await getModalState(editor)
      imgIdBeforeClose = modal.kittyImgId ?? 0

      const events = await getProtocolEvents(editor)
      writeFileSync(join(outDir, 'protocol-events.json'), `${JSON.stringify(events, null, 2)}\n`, 'utf8')
      writeFileSync(join(outDir, 'steps-telemetry.json'), `${JSON.stringify(stepTelemetry, null, 2)}\n`, 'utf8')

      // Assert
      expect(resetInfo.rect!.x).toBe(0)
      expect(resetInfo.rect!.y).toBe(0)
      expect(resetInfo.rect!.w).toBe(modal.imgW)
      expect(resetInfo.rect!.h).toBe(modal.imgH)
      expect(zoomedOutInfo.zoomPct!).toBeLessThan(100)
      expect(zoomedOutInfo.rect!.dst_cols).toBeLessThan(resetInfo.rect!.dst_cols)
      expect(zoomedOutInfo.rect!.dst_rows).toBeLessThan(resetInfo.rect!.dst_rows)
      expect(existsSync(join(outDir, '06-reset-f.png'))).toBe(true)
      expect(existsSync(join(outDir, '07-zoomed-out.png'))).toBe(true)
    })

    describe('When pressing q', () => {
      let sentAfterClose = true

      beforeAll(async () => {
        const editor = getEditor()
        await editor.lua('_G.__mmd_e2e_modal_img = require("mmdtoimg").viewer.modal.active.kitty_img')
        await editor.keys('q')
        await waitFor(
          'modal closed',
          () => getModalState(editor),
          (state) => !state.open,
        )
        sentAfterClose = await editor.lua<boolean>('return _G.__mmd_e2e_modal_img.sent == true')
      })

      it('then the floating window closes', async () => {
        const editor = getEditor()
        const modal = await getModalState(editor)
        expect(modal.open).toBe(false)
      })

      it('then the terminal placement is deleted', async () => {
        const editor = getEditor()
        const dels = (await getTerminalRequests(editor)).filter((r) => r.a === 'd' && r.i === imgIdBeforeClose)
        expect(dels.length).toBeGreaterThanOrEqual(1)
      })

      it('then img.sent resets to false', () => {
        expect(sentAfterClose).toBe(false)
      })
    })
  })
})
