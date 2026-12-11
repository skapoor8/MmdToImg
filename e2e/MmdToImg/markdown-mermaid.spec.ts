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
  configureNvimTheme,
  getActivePlacements,
  getErrorLines,
  getFenceMarkCount,
  getNotices,
  getProtocolEvents,
  saveRenderedArtifacts,
  scrollUpToTop,
  setVisibilityPolicy,
  useSharedEditor,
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

    it('should render valid light and dark PNGs and adaptive SVGs', async () => {
      // Arrange
      const editor = getEditor()

      // Act
      const placements = await getActivePlacements(editor)

      // Assert
      expect(placements).toHaveLength(2)
      for (const p of placements) {
        const base = p.src.replace(/\.(light|dark)\.png$/, '')
        const dark = inspectPng(`${base}.dark.png`)
        const light = inspectPng(`${base}.light.png`)
        const svg = readFileSync(`${base}.svg`, 'utf8')
        expect(dark.valid && dark.width > 0 && dark.height > 0).toBe(true)
        expect(light.valid && light.width > 0 && light.height > 0).toBe(true)
        expect(Math.max(dark.width, dark.height)).toBeLessThanOrEqual(2400)
        expect(dark.width * dark.height * 4).toBeLessThanOrEqual(12 * 1024 * 1024)
        expect(svg).toContain('prefers-color-scheme: dark')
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

    it('should re-transmit image data after insert-mode hide and restore', async () => {
      // Arrange
      const editor = getEditor()
      await editor.lua('vim.api.nvim_win_set_cursor(0, { 4, 0 })')

      // Act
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
      const snapshot = await captureBufferSnapshot(editor, restored)

      // Assert
      for (const p of restored) {
        expect(p.sendCount).toBeGreaterThanOrEqual(2)
      }
      const { dir, diagrams } = saveRenderedArtifacts(
        outputsRoot,
        'inline-plan-current',
        fixture,
        restored,
        events,
        {
          errorLines: [],
          retransmittedAfterClose: restored.every((p) => p.sendCount >= 2),
        },
      )
      writeFileSync(join(dir, 'rendered-buffer.snapshot.txt'), snapshot, 'utf8')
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

    it('should render valid light and dark PNGs and adaptive SVGs', async () => {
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
        expect(d.dark.valid && d.dark.width > 0 && d.dark.height > 0).toBe(true)
        expect(d.light.valid && d.light.width > 0 && d.light.height > 0).toBe(true)
        expect(Math.max(d.dark.width, d.dark.height)).toBeLessThanOrEqual(2400)
        expect(d.dark.width * d.dark.height * 4).toBeLessThanOrEqual(12 * 1024 * 1024)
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
      expect(diagrams[0].dark.valid).toBe(true)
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

    it('should render SVGs with the active editor highlight palette and switch PNG variant on background change', async () => {
      // Arrange
      const editor = getEditor()
      const darkPlacements = await getActivePlacements(editor)
      const base = darkPlacements[0].src.replace(/\.(light|dark)\.png$/, '')
      const darkSvg = readFileSync(`${base}.svg`, 'utf8')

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
        darkPlacements,
        events,
        {
          editorBgPresent: darkSvg.includes('#102030'),
          editorFgPresent: darkSvg.includes('#d0d0d0'),
          lightVariantSelected: lightPlacements.every((p) => p.src.endsWith('.light.png')),
        },
      )

      // Assert
      expect(darkSvg).toContain('#102030')
      expect(darkSvg).toContain('#d0d0d0')
      expect(lightPlacements.every((p) => p.src.endsWith('.light.png'))).toBe(true)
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
