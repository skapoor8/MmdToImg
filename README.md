# MmdToImg

Render Mermaid diagrams on save and preview the active theme in Neovim. Each `.mmd` file produces an adaptive `.svg`, a `.light.png`, and a `.dark.png` beside the source file. Add a normal Markdown image link to the `.svg` file. Browsers choose the light or dark image with `prefers-color-scheme`. The optional `snacks.nvim` integration displays the PNG that matches `vim.o.background`.

![Mermaid diagram preview in Neovim](assets/neovim-preview.png)

## Prerequisites

Install these required tools before you use MmdToImg:

- Neovim 0.10 or later. Install Neovim 0.11.4 or later to collapse wrapped fences with `conceal_lines` and enable the upward scroll guard.
- Mermaid CLI (`mmdc`) on your `PATH`. Run `npm install -g @mermaid-js/mermaid-cli`.

Install these optional tools for inline previews and the modal image viewer:

- `snacks.nvim` with `image = { enabled = true }`.
- ImageMagick (`magick`) on your `PATH`. The modal viewer uses `magick` to decode a PNG once into memory for fast zoom and pan.
- A terminal that supports the Kitty Graphics Protocol, a terminal standard for rendering images. Ghostty and Kitty both support this protocol.

### Ghostty and terminal multiplexers

If you run Ghostty inside a terminal multiplexer such as Herdr or tmux, the multiplexer replaces the `TERM_PROGRAM` environment variable. Because `TERM_PROGRAM` no longer identifies Ghostty, `snacks.nvim` cannot detect Ghostty automatically.

If you run Neovim inside Ghostty and Herdr, set `SNACKS_GHOSTTY=true` before `snacks.nvim` loads:

```lua
{
  "folke/snacks.nvim",
  init = function()
    if vim.env.TERM_PROGRAM == "herdr" and vim.env.GHOSTTY_RESOURCES_DIR then
      vim.env.SNACKS_GHOSTTY = "true"
    end
  end,
  opts = {
    image = { enabled = true },
  },
}
```

If you run Neovim inside tmux, also add `set -g allow-passthrough on` to your tmux configuration so terminal image sequences pass through to Ghostty or Kitty.

## Installation

### lazy.nvim

The plugin lives in `libs/MmdToImg`. Add that directory to the runtime path, the list of directories that Neovim searches for plugins, before you call `setup()`.

Add this plugin specification:

```lua
{
  "skapoor8/MmdToImg",
  version = "*",
  lazy = false,
  opts = {
    theme = "nvim", -- or "default" for monochrome light/dark
  },
  config = function(plugin, opts)
    vim.opt.runtimepath:append(plugin.dir .. "/libs/MmdToImg")
    require("mmdtoimg").setup(opts)
  end,
}
```

### vim-plug

Add the plugin to your `vim-plug` block and run `:PlugInstall`:

```vim
call plug#begin(stdpath('data') . '/plugged')
Plug 'skapoor8/MmdToImg', { 'tag': '*' }
call plug#end()
```

After `plug#end()`, configure the plugin:

```lua
local root = vim.fn.stdpath("data") .. "/plugged/MmdToImg"
vim.opt.runtimepath:append(root .. "/libs/MmdToImg")
require("mmdtoimg").setup()
```

If you use a different `vim-plug` directory, update `root` to match it.

### Native Git packages

Clone the plugin into the Neovim package directory:

```sh
git clone --depth 1 https://github.com/skapoor8/MmdToImg.git \
  ~/.local/share/nvim/site/pack/plugins/start/MmdToImg
```

Add this block to your Neovim configuration:

```lua
local root = vim.fn.stdpath("data") .. "/site/pack/plugins/start/MmdToImg"
vim.opt.runtimepath:append(root .. "/libs/MmdToImg")
require("mmdtoimg").setup()
```

If you use a custom package directory, update `root` to match it.

## Usage

Save a `.mmd` file to generate its three image files. For example, `docs/diagrams/architecture.mmd` produces `architecture.svg`, `architecture.light.png`, and `architecture.dark.png` in the same directory. Link the SVG file in Markdown:

```markdown
![Architecture](diagrams/architecture.svg)
```

Commit all three image files with their `.mmd` source. Readers can view the diagrams without Neovim or MmdToImg.

MmdToImg provides these commands:

- `:MmdToImg` renders the current `.mmd` file.
- `:MmdToImg path/to/diagram.mmd` renders another file.
- `:MmdToImgAll` renders all `.mmd` files beneath the Git root or current directory.
- `:MmdToImgAll path/to/diagrams` renders all `.mmd` files beneath a selected directory.
- `:MmdToImgView [path]` opens the interactive zoom and pan modal viewer for the Mermaid block, linked image, or `.mmd` file under the cursor.

The directory scan skips `.git`, `node_modules`, `target`, and `.cache`. Rendering runs in the background with parallel workers bounded by `max_concurrency` (default `3`). If you save a file again, MmdToImg queues a fresh render. If a Mermaid command fails, MmdToImg keeps the existing images intact.

## Inline Mermaid blocks

MmdToImg detects top-level fenced `mermaid` blocks and renders them with the same pipeline as `.mmd` files. `snacks.nvim` only displays the finished PNG. Owned top-level blocks bypass `Snacks.image.doc._img`, so `snacks.nvim` does not write duplicate `*-content.chart.mmd` files to its cache. The image replaces the block visually while the Markdown text stays intact.

By default, previews appear in normal mode even when the cursor is inside the block. Enter Insert mode inside a block to edit its source. Return to normal mode to restore the preview. Opening Markdown, scrolling, editing, external reloads (`FileChangedShellPost`, `FocusGained`, or `require("mmdtoimg").refresh()`), and colorscheme or `background` changes refresh previews automatically.

Inline previews compose the generic `image_viewer` module in `libs/MmdToImg/lua/image_viewer/`. Images fill the full usable window text width up to `inline_max_height_ratio` (default `0.75` of window height). On Neovim 0.11.4 and later, fence lines and wrapped body lines collapse with `conceal_lines` so no trailing blank rows appear below the preview. Inline detection does not require Treesitter.

To bound memory use on multi-diagram documents, inline previews mount only diagrams near the visible viewport and unmount off-screen diagrams on `WinScrolled`. Editing one block keeps untouched sibling blocks mounted. Visible blocks jump to the front of the parallel render queue and render only the active `vim.o.background` PNG. The inline cache prunes old files automatically and keeps the newest 80 PNG files.

If an inline render fails, MmdToImg displays formatted `MmdToImgError` virtual lines without concealing the source. Set `inline_mermaid = false` to restore the built-in Mermaid renderer of `snacks.nvim`.

An optional `inline_source_visible(buf, first, last)` callback overrides visibility for each block. The fence line numbers are one-based and inclusive. Return `true` to show source, `false` to show the preview, or `nil` to use the default rule. This callback runs in every mode so plugins such as `render-markdown.nvim` can keep control of visibility.

Neovim has a [scrolling bug around concealed and virtual lines](https://github.com/neovim/neovim/issues/42317) that can stall upward scrolling. On Neovim 0.11.4 and later, buffers with inline diagrams enable a local guard for `Ctrl-Y` and upward mouse scrolling. The guard preserves existing user mappings and pauses `snacks.nvim` scroll animations only in those buffers. Previous buffer options and mappings return when previews close.

## Interactive modal viewer

Run `:MmdToImgView [path]` or press `viewer_keymap` (default `<leader>mv`) to inspect a diagram in a floating modal backed by `image_viewer` and `Snacks.win`. The modal matches the `Normal` background of Neovim, styles its border and hints with `FloatTitle`, and locks window scrolling so the view cannot drift below the image.

The modal displays any cached inline PNG immediately while upgrading to a higher-resolution render (`viewer_max_png_dimension`, `viewer_max_png_rgba`) in the background. Your active zoom and pan position stay intact during the upgrade. Use these keys inside the modal:

- `+` or `=` zooms in up to `viewer_max_zoom` (default `8`, or 800%).
- `-` or `_` zooms out down to 25%.
- `h`, `j`, `k`, `l`, or arrow keys pan by 6% of the visible viewport.
- `H`, `J`, `K`, or `L` pan by 40% of the visible viewport.
- `0` or `f` resets the view to fit the modal window.
- `q` or `<Esc>` closes the modal and frees terminal image memory.

In `auto` mode (the default), the modal decodes the PNG once into memory with `magick`. Each zoom or pan slices the visible area in memory and transmits a bounded raw `f=32` frame over Kitty Unicode placeholders, terminal cells that display an image by ID. Each new frame deletes the previous terminal image ID immediately, so at most one modal image lives in terminal memory. Modal crop temp files use a two-file ring and delete on close or Neovim exit. The viewer cache prunes old files automatically and keeps the newest 30 PNG files.

Set `viewer_crop_backend = "kitty"` to send native Kitty `x, y, w, h` crop coordinates instead of in-memory RGBA crops. Set `viewer_crop_backend = "magick"` to force ImageMagick-backed cropping.

## Snacks image previews

MmdToImg detects `snacks.nvim` and configures image previews automatically. No extra `snacks.nvim` resolver configuration is needed. MmdToImg preserves any existing custom resolver and maps Mermaid `.svg` links to the matching light or dark PNG. Run `:set background=light` or `:set background=dark` to switch the preview theme. Set `snacks = false` to disable automatic integration.

## Configuration

Pass a configuration table to `setup()`:

```lua
require("mmdtoimg").setup({
  command = "mmdc",
  auto_render = true,
  snacks = true,
  inline_mermaid = true,
  theme = "default", -- monochrome light/dark, or "nvim" to match your colorscheme
  scale = 2,
  max_png_rgba = 12 * 1024 * 1024,
  max_png_dimension = 2400,
  inline_max_png_rgba = 8 * 1024 * 1024,
  inline_max_png_dimension = 2400,
  inline_max_height_ratio = 0.75,
  viewer_max_png_rgba = 24 * 1024 * 1024,
  viewer_max_png_dimension = 3600,
  viewer_max_zoom = 8,
  viewer_crop_backend = "auto", -- "auto", "kitty", or "magick"
  viewer_keymap = "<leader>mv", -- set false to disable
  max_concurrency = 3,
  timeout = 120000,
  -- light_config = "/path/to/light.json",
  -- dark_config = "/path/to/dark.json",
  -- puppeteer_config = "/path/to/puppeteer.json",
  -- inline_source_visible = function(buf, first, last) return nil end,
})
```

The default theme (`theme = "default"`) renders clean black-and-white monochrome diagrams for light and dark mode. It does not inject colored node overrides, so diagrams keep any custom colors defined in their Mermaid source. Set `theme = "nvim"` to derive colors from the active Neovim highlights (`Normal`, `Function`, `Comment`, `String`, `Type`, and `DiagnosticWarn`).

If `Normal` has a transparent background, `theme = "nvim"` uses an opaque monochrome canvas fallback (`#0a0a0a` for dark, `#ffffff` for light). Only the variant matching `vim.o.background` adopts Neovim colors, while the opposite variant uses the bundled monochrome preset. Custom `light_config` and `dark_config` files override both presets and set the PNG canvas color via `themeVariables.background`. Diagram frontmatter can override Mermaid colors.

`scale` sets the PNG resolution multiplier. `max_png_rgba` and `max_png_dimension` limit standalone exports. `inline_max_png_rgba`, `inline_max_png_dimension`, and `inline_max_height_ratio` bound inline previews. `viewer_max_png_rgba`, `viewer_max_png_dimension`, `viewer_max_zoom`, `viewer_crop_backend`, and `viewer_keymap` configure the modal viewer. `max_concurrency` sets the parallel worker limit and `timeout` sets the per-command timeout in milliseconds.

## Development

The plugin lives in `libs/MmdToImg` (`lua/image_viewer/`, `lua/mmdtoimg/`, `themes/`, `tests/`, and `docs/`). Embedded-Neovim TypeScript end-to-end tests live in `e2e/`. The root `doc` symlink exposes `libs/MmdToImg/docs` to Neovim help. Run `:helptags ALL` once after a manual install, then open `:help mmdtoimg.txt`.

Install Mise 2026.10.15 or later and run the verification tasks:

```sh
mise trust
mise -C libs/MmdToImg install --locked
mise run //libs/MmdToImg:install
mise run //libs/MmdToImg:build
mise run //libs/MmdToImg:lint
mise run //libs/MmdToImg:test
mise run e2e:install
mise run e2e:typecheck
mise run e2e:test
```

To test a local checkout in your Neovim setup without editing your plugin specification manually, run `mise run install:local`. Run `mise run install:latest` to switch back to the remote release.

## License

[MIT](LICENSE).
