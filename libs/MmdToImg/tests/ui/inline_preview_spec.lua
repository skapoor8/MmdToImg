local bdd = require("tests.bdd")
local helpers = require("tests.helpers")
local plugin = require("mmdtoimg")
local InlinePreview = require("mmdtoimg.ui.inline_preview")

bdd.describe("Given InlinePreview UI component orchestration", function()
	-- fixtures ------------------------------------------------------------------

	local root = vim.uv.cwd()
	local original_mode
	local saved_level
	local saved_cursor
	local saved_background
	local created_bases
	local preview
	local buf

	bdd.before_each(function()
		original_mode = vim.api.nvim_get_mode
		saved_level, saved_cursor = vim.wo.conceallevel, vim.wo.concealcursor
		saved_background = vim.o.background
		vim.wo.conceallevel, vim.wo.concealcursor = 0, ""
		created_bases = {}
		preview = InlinePreview.new()
		buf = nil
	end)

	bdd.after_each(function()
		preview:stop()
		vim.api.nvim_get_mode = original_mode
		vim.o.background = saved_background
		vim.wo.conceallevel, vim.wo.concealcursor = saved_level, saved_cursor
		if buf and vim.api.nvim_buf_is_valid(buf) then
			vim.api.nvim_buf_delete(buf, { force = true })
		end
		helpers.cleanup_cache_bases(created_bases)
	end)

	-- tests ---------------------------------------------------------------------

	bdd.describe("Given a single Markdown Mermaid fence with a stub renderer", function()
		local backend
		local backend_state
		local opts
		local calls
		local callbacks
		local source

		bdd.before_each(function()
			backend, backend_state = helpers.fake_snacks_backend()
			opts = { command = "mmdc", scale = 2, snacks = true, inline_mermaid = true }
			calls, callbacks = {}, {}
			local fake = {
				render = function(path, cb)
					calls[#calls + 1] = path
					created_bases[path:gsub("%.mmd$", "")] = true
					callbacks[#callbacks + 1] = cb
				end,
			}
			preview:configure(fake, opts, root, backend)
			source = { "# Diagram", "", "```mermaid", "flowchart LR", "A --> B", "```", "after" }
			vim.cmd.enew()
			buf = vim.api.nvim_get_current_buf()
			vim.bo[buf].filetype = "markdown"
			vim.api.nvim_buf_set_lines(buf, 0, -1, false, source)
			vim.api.nvim_win_set_cursor(0, { 1, 0 })
		end)

		bdd.it(
			"when rendered in normal mode, then placement fits bounds, anchors below opening fence, and preserves source",
			function()
				-- Act
				preview:render(buf)
				assert(#calls == 1)
				local base = calls[1]:gsub("%.mmd$", "")
				callbacks[1]()

				-- Assert
				assert(#backend_state.placements == 1)
				assert(
					backend_state.placements[1].opts.pos[1] == 4,
					"Image must anchor below the concealed opening fence"
				)
				assert(
					backend_state.placements[1].opts.range[1] == 4 and backend_state.placements[1].opts.range[3] == 5,
					"Image range must exclude both fences"
				)
				assert(backend_state.placements[1].src == base .. "." .. vim.o.background .. ".png")
				local width, height = preview:bounds(buf)
				assert(
					backend_state.placements[1].opts.max_width == width
						and backend_state.placements[1].opts.max_height == height
				)
				assert(vim.deep_equal(source, vim.api.nvim_buf_get_lines(buf, 0, -1, false)))
			end
		)

		bdd.it(
			"when moving the cursor inside the fence, then normal mode preserves the image and insert mode removes it",
			function()
				-- Arrange
				preview:render(buf)
				callbacks[1]()

				-- Act & Assert: normal mode keeps placement
				vim.api.nvim_win_set_cursor(0, { 4, 0 })
				preview:visibility(buf)
				assert(backend_state.closed == 0, "Normal-mode movement must preserve the Mermaid image")

				-- Act & Assert: insert mode closes placement and suppresses re-display
				vim.api.nvim_get_mode = function()
					return { mode = "i" }
				end
				preview:visibility(buf)
				assert(backend_state.closed > 0, "Entering the fence must remove the image and all concealment")
				callbacks[#callbacks]()
				assert(#backend_state.placements == 1, "Editing the fence must show source, not an image")
			end
		)

		bdd.it("when renderer options change, then the inline cache key invalidates", function()
			-- Arrange
			local key = preview:key("flowchart LR\nA --> B")

			-- Act
			opts.scale = 3
			local updated = preview:key("flowchart LR\nA --> B")

			-- Assert
			assert(updated ~= key, "Renderer changes must invalidate cache")
		end)

		bdd.it("when Snacks doc.find runs, then only owned Markdown Mermaid charts are filtered out", function()
			-- Arrange
			backend_state.matches = {
				{ lang = "mermaid", type = "chart", range = { 3, 0, 6, 3 } },
				{ lang = "markdown", type = "image" },
			}

			-- Act & Assert: owned Mermaid chart filtered
			backend.doc.find(buf, function(result)
				assert(#result == 1 and result[1].type == "image")
			end)

			-- Act & Assert: opt-out lets Snacks handle all matches and ignores stale callbacks
			preview:render(buf)
			callbacks[1]()
			opts.inline_mermaid = false
			backend.doc.find(buf, function(result)
				assert(#result == 2)
			end)
			preview:render(buf)
			callbacks[1]()
			assert(#backend_state.placements == 1, "Stale callbacks must not replace updated buffer")

			-- Act & Assert: unowned range and other filetypes pass through to Snacks
			opts.inline_mermaid = true
			backend_state.matches = { { lang = "mermaid", type = "chart", range = { 9, 0, 11, 3 } } }
			backend.doc.find(buf, function(result)
				assert(#result == 1, "Unowned Mermaid matches must reach Snacks")
			end)
			vim.bo[buf].filetype = "org"
			backend_state.matches[1].range = { 3, 0, 6, 3 }
			backend.doc.find(buf, function(result)
				assert(#result == 1, "Other filetypes must retain Snacks previews")
			end)
		end)
	end)

	bdd.it("when closing and re-displaying a placement, then img.sent resets and image data re-transmits", function()
		-- Arrange
		local backend, backend_state = helpers.fake_snacks_backend()
		local mode = "n"
		vim.api.nvim_get_mode = function()
			return { mode = mode }
		end
		local fake_opts = { command = "mmdc", scale = 2, snacks = true, inline_mermaid = true, theme = "default" }
		local fake_plugin = {
			render = function(path, cb)
				local base = path:gsub("%.mmd$", "")
				created_bases[base] = true
				helpers.write_bytes(base .. ".light.png", helpers.MINIMAL_PNG)
				helpers.write_bytes(base .. ".dark.png", helpers.MINIMAL_PNG)
				cb()
			end,
		}
		vim.cmd.enew()
		buf = vim.api.nvim_get_current_buf()
		vim.bo[buf].filetype = "markdown"
		local unique = vim.fn.tempname()
		vim.api.nvim_buf_set_lines(buf, 0, -1, false, {
			"```mermaid",
			"flowchart LR",
			"A[" .. unique .. "] --> B",
			"```",
		})
		vim.api.nvim_win_set_cursor(0, { 2, 0 })
		preview:configure(fake_plugin, fake_opts, root, backend)

		-- Act
		preview:render(buf)
		assert(backend_state.sent_count == 1, "Initial display must send image once")
		mode = "i"
		preview:visibility(buf)
		for _, img in pairs(backend_state.images) do
			assert(img.sent == false, "Closing the last placement must reset img.sent to false")
		end
		mode = "n"
		preview:visibility(buf)

		-- Assert
		assert(
			backend_state.sent_count == 2,
			"Re-display after close must re-transmit image data (got " .. backend_state.sent_count .. ")"
		)
	end)

	bdd.it("when inline render fails, then errors cache per key, hide in insert mode, and clear after fix", function()
		-- Arrange
		local backend, backend_state = helpers.fake_snacks_backend()
		local mode = "n"
		vim.api.nvim_get_mode = function()
			return { mode = mode }
		end
		local render_calls, should_fail = 0, true
		local fake_opts = { command = "mmdc", scale = 2, snacks = true, inline_mermaid = true, theme = "default" }
		local fake_plugin = {
			render = function(path, cb)
				render_calls = render_calls + 1
				local base = path:gsub("%.mmd$", "")
				created_bases[base] = true
				if should_fail then
					cb("Error: Parse error on line 2:\n    at #evaluate (file:///puppeteer-core/x.js:1:1)")
				else
					helpers.write_bytes(base .. ".light.png", helpers.MINIMAL_PNG)
					helpers.write_bytes(base .. ".dark.png", helpers.MINIMAL_PNG)
					cb()
				end
			end,
		}
		vim.cmd.enew()
		buf = vim.api.nvim_get_current_buf()
		vim.bo[buf].filetype = "markdown"
		local unique = vim.fn.tempname()
		vim.api.nvim_buf_set_lines(buf, 0, -1, false, {
			"```mermaid",
			"flowchart TD",
			"  A[" .. unique .. "] --> [broken",
			"```",
		})
		vim.api.nvim_win_set_cursor(0, { 1, 0 })
		preview:configure(fake_plugin, fake_opts, root, backend)

		-- Act & Assert: failure renders formatted error without placement
		preview:render(buf)
		local lines = helpers.read_error_lines(buf)
		assert(#backend_state.placements == 0, "Failed render must not create a placement")
		assert(#lines == 2 and lines[1]:find("MmdToImg: Mermaid render failed", 1, true))
		assert(lines[2]:find("Parse error on line 2", 1, true))

		-- Act & Assert: unchanged refresh reuses cached error
		local calls_before = render_calls
		preview:render(buf)
		assert(render_calls == calls_before, "Unchanged failed block must not re-run renderer")

		-- Act & Assert: insert mode hides error, normal mode restores cached error
		vim.api.nvim_win_set_cursor(0, { 3, 0 })
		mode = "i"
		preview:visibility(buf)
		assert(#helpers.read_error_lines(buf) == 0, "Edit mode must hide error virt_lines")
		mode = "n"
		preview:visibility(buf)
		assert(#helpers.read_error_lines(buf) == 2 and render_calls == calls_before)

		-- Act & Assert: fixing block clears error and creates placement
		should_fail = false
		vim.api.nvim_buf_set_lines(buf, 0, -1, false, {
			"```mermaid",
			"flowchart LR",
			"  A[" .. unique .. "] --> B[Fixed]",
			"```",
		})
		preview:render(buf)
		assert(#helpers.read_error_lines(buf) == 0, "Fixed block must clear error extmarks")
		assert(#backend_state.placements == 1, "Fixed block must create an image placement")
	end)

	bdd.it("when inline_source_visible policy is configured, then per-block overrides and nil fallback work", function()
		-- Arrange
		local backend, backend_state = helpers.fake_snacks_backend()
		local mode, policy = "n", nil
		local calls = 0
		vim.api.nvim_get_mode = function()
			return { mode = mode }
		end
		local opts = { command = "mmdc", scale = 2, snacks = true, inline_mermaid = true }
		local fake = {
			render = function(path, cb)
				local base = path:gsub("%.mmd$", "")
				created_bases[base] = true
				helpers.write_bytes(base .. ".light.png", helpers.TINY_PNG)
				helpers.write_bytes(base .. ".dark.png", helpers.TINY_PNG)
				cb()
			end,
		}
		vim.cmd.enew()
		buf = vim.api.nvim_get_current_buf()
		vim.bo[buf].filetype = "markdown"
		local unique = vim.fn.tempname()
		vim.api.nvim_buf_set_lines(buf, 0, -1, false, {
			"```mermaid",
			"A[" .. unique .. "] --> B",
			"```",
			"",
			"```mermaid",
			"C[" .. unique .. "] --> D",
			"```",
		})
		vim.api.nvim_win_set_cursor(0, { 2, 0 })
		opts.inline_source_visible = function(target, first, last)
			assert(
				target == buf and ((first == 1 and last == 3) or (first == 5 and last == 7)),
				"Policy needs the correct buffer and inclusive fence range"
			)
			calls = calls + 1
			if type(policy) == "table" then
				return policy[first]
			end
			return policy
		end

		-- Act & Assert
		preview:configure(fake, opts, root, backend)
		preview:render(buf)
		assert(
			backend_state.active_by_row[2] == 1 and backend_state.active_by_row[6] == 1,
			"nil policy must fall back to normal-mode previews"
		)

		policy = true
		vim.api.nvim_exec_autocmds("CursorMoved", { buffer = buf })
		assert(
			backend_state.active_by_row[2] == 0 and backend_state.active_by_row[6] == 0,
			"Policy must reveal source even in normal mode"
		)

		policy = false
		mode = "i"
		vim.api.nvim_exec_autocmds("ModeChanged", { pattern = "n:i" })
		assert(
			backend_state.active_by_row[2] == 1 and backend_state.active_by_row[6] == 1,
			"Explicit false must allow previews even in Insert mode"
		)

		policy = nil
		vim.api.nvim_exec_autocmds("CursorMovedI", { buffer = buf })
		assert(
			backend_state.active_by_row[2] == 0 and backend_state.active_by_row[6] == 1,
			"nil must fall back to Insert mode for the block under the cursor"
		)

		mode = "n"
		policy = { [1] = true, [5] = false }
		vim.api.nvim_exec_autocmds("ModeChanged", { pattern = "i:n" })
		assert(
			backend_state.active_by_row[2] == 0 and backend_state.active_by_row[6] == 1,
			"Each block must follow its own policy result"
		)

		local created_before = #backend_state.placements
		preview:render(buf)
		assert(#backend_state.placements == created_before, "Unchanged visibility must preserve placements")
		assert(calls > 0)
	end)

	bdd.describe("Given automatic editor autocmd integration via plugin.setup", function()
		local original_snacks
		local original_render
		local original_component_render
		local saved_normal
		local backend
		local backend_state
		local renders
		local source
		local live_preview = plugin.ui.inline_preview

		bdd.before_each(function()
			original_snacks = package.loaded.snacks
			original_render = plugin.render
			original_component_render = live_preview.render
			saved_normal = vim.api.nvim_get_hl(0, { name = "Normal" })
			backend, backend_state = helpers.fake_snacks_backend()
			package.loaded.snacks = { did_setup = true, config = { image = {} }, image = backend }
			renders = 0
			plugin.render = function(path, cb, settings, render_opts)
				renders = renders + 1
				assert(settings.themes, "Cache key and rendering must share a settings snapshot")
				local base = path:gsub("%.mmd$", "")
				created_bases[base] = true
				local variant = render_opts and render_opts.variant or vim.o.background
				helpers.write_bytes(base .. "." .. variant .. ".png", helpers.TINY_PNG)
				cb()
			end
			plugin.setup({ auto_render = false, snacks = true, inline_mermaid = true, theme = "nvim" })
			vim.cmd.enew()
			buf = vim.api.nvim_get_current_buf()
			source = { "```mermaid", "flowchart LR", "A[" .. vim.fn.tempname() .. "] --> B", "```" }
			vim.api.nvim_buf_set_lines(buf, 0, -1, false, source)
			vim.api.nvim_win_set_cursor(0, { 2, 0 })
			vim.bo[buf].filetype = "markdown"
			assert(
				vim.wait(2000, function()
					return backend_state.active == 1
				end),
				"Opening Markdown must automatically replace a fence in normal mode, even with cursor inside"
			)
		end)

		bdd.after_each(function()
			live_preview:stop()
			vim.api.nvim_set_hl(0, "Normal", saved_normal)
			plugin.render = original_render
			live_preview.render = original_component_render
			package.loaded.snacks = original_snacks
			plugin.setup({ auto_render = false, snacks = true, inline_mermaid = true, theme = "default" })
		end)

		bdd.it("when Markdown opens in normal mode, then fences conceal and buffer text stays unchanged", function()
			-- Assert
			assert(renders == 1 and vim.api.nvim_get_mode().mode == "n")
			assert(
				vim.wo.conceallevel == 2 and vim.wo.concealcursor == "n",
				"Normal-mode replacement must work with default conceal settings"
			)
			assert(helpers.fence_mark_count(buf) == 2, "Fence delimiters must be concealed without Treesitter")
			assert(vim.deep_equal(source, vim.api.nvim_buf_get_lines(buf, 0, -1, false)))
		end)

		bdd.it("when attach_snacks runs repeatedly, then deferred updates coalesce and preserve placements", function()
			-- Arrange
			local updates = 0
			live_preview.render = function(self, target, props)
				if target == buf then
					updates = updates + 1
				end
				return original_component_render(self, target, props)
			end
			local placement_count = #backend_state.placements

			-- Act
			plugin.attach_snacks()
			plugin.attach_snacks()
			plugin.attach_snacks()
			assert(vim.wait(1000, function()
				return updates > 0
			end))
			vim.wait(200, function()
				return false
			end)

			-- Assert
			assert(updates == 1, "Repeated attachment must coalesce into one deferred update")
			assert(#backend_state.placements == placement_count, "Unchanged refreshes must preserve placements")
		end)

		bdd.it("when switching between Normal and Insert mode, then source and conceal toggle automatically", function()
			-- Act & Assert: enter Insert mode
			vim.api.nvim_get_mode = function()
				return { mode = "i" }
			end
			vim.api.nvim_exec_autocmds("ModeChanged", { pattern = "n:i" })
			assert(backend_state.active == 0, "Insert mode must expose the source")
			assert(vim.wo.conceallevel == 0 and vim.wo.concealcursor == "", "Editing must restore window settings")
			assert(helpers.fence_mark_count(buf) == 0, "Editing must reveal fence delimiters")

			-- Act & Assert: return to Normal mode
			vim.api.nvim_get_mode = original_mode
			vim.api.nvim_exec_autocmds("ModeChanged", { pattern = "i:n" })
			assert(backend_state.active == 1, "Returning to normal mode must restore the preview without a command")
		end)

		bdd.it("when buffer text, ColorScheme, or background changes, then previews refresh automatically", function()
			-- Act & Assert: TextChanged
			source[3] = source[3] .. " --> C"
			vim.api.nvim_buf_set_lines(buf, 0, -1, false, source)
			local count = renders
			vim.api.nvim_exec_autocmds("TextChanged", { buffer = buf })
			assert(
				vim.wait(2000, function()
					return renders > count and backend_state.active == 1
				end),
				"Edits must automatically refresh previews"
			)

			-- Act & Assert: ColorScheme
			count = renders
			vim.api.nvim_set_hl(0, "Normal", { fg = "#abcdef", bg = "#102030" })
			vim.api.nvim_exec_autocmds("ColorScheme", { pattern = "test" })
			assert(
				vim.wait(2000, function()
					return renders > count and backend_state.active == 1
				end),
				"Colorscheme changes must automatically refresh previews"
			)

			-- Act & Assert: OptionSet background
			count = renders
			vim.o.background = vim.o.background == "dark" and "light" or "dark"
			vim.api.nvim_exec_autocmds("OptionSet", { pattern = "background" })
			assert(
				vim.wait(2000, function()
					return renders > count and backend_state.active == 1
				end),
				"Background changes must automatically refresh previews"
			)
			assert(
				backend_state.placements[#backend_state.placements].src:match("%." .. vim.o.background .. "%.png$"),
				"Preview must select the new background variant"
			)
		end)

		bdd.it("when FileChangedShellPost, FocusGained, or plugin.refresh fires, then previews update", function()
			-- Act & Assert: FileChangedShellPost after external edit
			source[3] = source[3] .. " --> External1"
			vim.api.nvim_buf_set_lines(buf, 0, -1, false, source)
			local count = renders
			vim.api.nvim_exec_autocmds("FileChangedShellPost", { buffer = buf })
			assert(
				vim.wait(2000, function()
					return renders > count and backend_state.active == 1
				end),
				"FileChangedShellPost must trigger inline preview refresh"
			)

			-- Act & Assert: FocusGained after external edit
			source[3] = source[3] .. " --> External2"
			vim.api.nvim_buf_set_lines(buf, 0, -1, false, source)
			count = renders
			vim.api.nvim_exec_autocmds("FocusGained", { buffer = buf })
			assert(
				vim.wait(2000, function()
					return renders > count and backend_state.active == 1
				end),
				"FocusGained must trigger inline preview refresh"
			)

			-- Act & Assert: plugin.refresh()
			source[3] = source[3] .. " --> ManualRefresh"
			vim.api.nvim_buf_set_lines(buf, 0, -1, false, source)
			count = renders
			plugin.refresh()
			assert(
				renders > count and backend_state.active == 1,
				"plugin.refresh() must immediately re-render inline Markdown previews"
			)
		end)

		bdd.it(
			"when opted out or stopped, then placements clear, conceal restores, and pending timers cancel",
			function()
				-- Act & Assert: opt-out via setup
				plugin.setup({ inline_mermaid = false })
				assert(backend_state.active == 0, "Opt-out must remove inline placements")
				assert(vim.wo.conceallevel == 0 and vim.wo.concealcursor == "", "Opt-out must restore conceal settings")

				-- Act & Assert: stop cancels pending debounced timer
				local updates = 0
				live_preview.render = function(self, target, props)
					if target == buf then
						updates = updates + 1
					end
					return original_component_render(self, target, props)
				end
				live_preview:configure(plugin, { snacks = true, inline_mermaid = true }, root, backend)
				live_preview:stop()
				vim.wait(250, function()
					return false
				end)
				assert(updates == 0, "Stopping must invalidate pending updates")
			end
		)
	end)

	bdd.it("when document spans multiple viewports, then only windowed blocks mount and scroll updates them", function()
		-- Arrange
		local backend, backend_state = helpers.fake_snacks_backend()
		local render_calls = {}
		local fake_opts = { command = "mmdc", scale = 2, snacks = true, inline_mermaid = true, theme = "default" }
		local fake_plugin = {
			render = function(path, cb, settings, render_opts)
				local base = path:gsub("%.mmd$", "")
				created_bases[base] = true
				render_calls[#render_calls + 1] = {
					path = path,
					variant = render_opts and render_opts.variant,
					priority = render_opts and render_opts.priority,
					max_png_rgba = settings.max_png_rgba,
					max_png_dimension = settings.max_png_dimension,
				}
				local variant = render_opts and render_opts.variant or vim.o.background
				helpers.write_bytes(base .. "." .. variant .. ".png", helpers.TINY_PNG)
				cb()
			end,
		}
		vim.cmd.enew()
		buf = vim.api.nvim_get_current_buf()
		vim.bo[buf].filetype = "markdown"
		local unique = vim.fn.tempname()
		local doc_lines = {
			"# Long Doc",
			"```mermaid",
			"A[" .. unique .. "-top] --> B",
			"```",
		}
		for i = 1, 180 do
			doc_lines[#doc_lines + 1] = "filler line " .. i
		end
		local bottom_start = #doc_lines + 1
		doc_lines[#doc_lines + 1] = "```mermaid"
		doc_lines[#doc_lines + 1] = "C[" .. unique .. "-bottom] --> D"
		doc_lines[#doc_lines + 1] = "```"
		vim.api.nvim_buf_set_lines(buf, 0, -1, false, doc_lines)
		vim.api.nvim_win_set_cursor(0, { 1, 0 })
		preview:configure(fake_plugin, fake_opts, root, backend)

		-- Act: render at top of document
		preview:render(buf)

		-- Assert: only top block mounts, active-only variant, tighter inline limits
		assert(backend_state.active == 1, "Only viewport-windowed top block should be mounted")
		assert(#render_calls == 1, "Off-screen bottom block should not be rendered yet")
		assert(render_calls[1].variant == vim.o.background)
		assert(render_calls[1].priority == true)
		assert(render_calls[1].max_png_rgba == 8 * 1024 * 1024)
		assert(render_calls[1].max_png_dimension == 2400)

		-- Act: scroll to bottom of document
		vim.api.nvim_win_set_cursor(0, { bottom_start + 1, 0 })
		vim.cmd("normal! zt")
		preview:render(buf)

		-- Assert: top block unmounted and bottom block mounted
		assert(backend_state.active == 1, "Only bottom block should remain mounted after scrolling away from top")
		assert(backend_state.closed == 1, "Off-screen top block must be closed")
		assert(#render_calls == 2)
		assert(render_calls[2].priority == true)
		assert(backend_state.active_by_row[bottom_start + 1] == 1)
	end)

	bdd.it("when editing one visible block, then sibling placements stay mounted without churn", function()
		-- Arrange
		local backend, backend_state = helpers.fake_snacks_backend()
		local mode = "n"
		vim.api.nvim_get_mode = function()
			return { mode = mode }
		end
		local fake_opts = { command = "mmdc", scale = 2, snacks = true, inline_mermaid = true, theme = "default" }
		local fake_plugin = {
			render = function(path, cb, _, render_opts)
				local base = path:gsub("%.mmd$", "")
				created_bases[base] = true
				helpers.write_bytes(
					base .. "." .. (render_opts and render_opts.variant or vim.o.background) .. ".png",
					helpers.TINY_PNG
				)
				cb()
			end,
		}
		vim.cmd.enew()
		buf = vim.api.nvim_get_current_buf()
		vim.bo[buf].filetype = "markdown"
		local unique = vim.fn.tempname()
		vim.api.nvim_buf_set_lines(buf, 0, -1, false, {
			"```mermaid",
			"A[" .. unique .. "] --> B",
			"```",
			"",
			"```mermaid",
			"C[" .. unique .. "] --> D",
			"```",
		})
		vim.api.nvim_win_set_cursor(0, { 2, 0 })
		preview:configure(fake_plugin, fake_opts, root, backend)
		preview:render(buf)
		assert(backend_state.active == 2 and backend_state.sent_count == 2 and backend_state.closed == 0)

		-- Act: enter Insert mode inside block 1, then return to Normal mode
		mode = "i"
		preview:visibility(buf)
		assert(backend_state.active == 1 and backend_state.closed == 1, "Only edited block 1 must close")
		assert(backend_state.active_by_row[2] == 0 and backend_state.active_by_row[6] == 1)

		mode = "n"
		preview:visibility(buf)

		-- Assert: block 1 re-transmitted once; untouched block 2 never closed or re-transmitted
		assert(backend_state.active == 2 and backend_state.closed == 1)
		assert(backend_state.sent_count == 3, "Only edited block 1 should re-transmit (2 initial + 1 restore)")
	end)

	bdd.it("when Snacks doc._img runs, then owned Mermaid blocks bypass disk writes and stop restores _img", function()
		-- Arrange
		local backend = helpers.fake_snacks_backend()
		local original_img_calls = 0
		local original_img = function(ctx)
			original_img_calls = original_img_calls + 1
			return { src = "written-by-snacks", lang = ctx.lang }
		end
		backend.doc._img = original_img
		local fake_opts = { command = "mmdc", scale = 2, snacks = true, inline_mermaid = true, theme = "default" }
		local fake_plugin = { render = function() end }
		vim.cmd.enew()
		buf = vim.api.nvim_get_current_buf()
		vim.bo[buf].filetype = "markdown"
		vim.api.nvim_buf_set_lines(buf, 0, -1, false, {
			"# Title",
			"```mermaid",
			"flowchart LR",
			"A --> B",
			"```",
			"> ```mermaid",
			"> C --> D",
			"> ```",
		})
		preview:configure(fake_plugin, fake_opts, root, backend)

		local function make_node(r1, c1, r2, c2)
			return {
				range = function()
					return r1, c1, 0, r2, c2, 0
				end,
			}
		end

		-- Act & Assert: owned top-level Markdown Mermaid block returns nil without calling original _img
		local bypassed = backend.doc._img({
			buf = buf,
			lang = "mermaid",
			meta = { ["image.ext"] = "chart.mmd" },
			pos = { node = make_node(1, 0, 5, 0), meta = {} },
		})
		assert(bypassed == nil, "Owned top-level Mermaid block must bypass Snacks.image.doc._img")
		assert(original_img_calls == 0, "Bypassed block must not invoke Snacks.image.doc._img")

		-- Act & Assert: blockquoted Mermaid block (unowned) passes through to original _img
		local unowned = backend.doc._img({
			buf = buf,
			lang = "mermaid",
			meta = { ["image.ext"] = "chart.mmd" },
			pos = { node = make_node(5, 2, 8, 0), meta = {} },
		})
		assert(unowned and unowned.src == "written-by-snacks")
		assert(original_img_calls == 1, "Unowned nested Mermaid block must pass through")

		-- Act & Assert: non-mermaid image passes through
		local normal_img = backend.doc._img({
			buf = buf,
			lang = "markdown",
			meta = { ["image.type"] = "image" },
			pos = { node = make_node(0, 0, 0, 7), meta = {} },
		})
		assert(normal_img and normal_img.src == "written-by-snacks")
		assert(original_img_calls == 2)

		-- Act & Assert: stop restores original _img
		preview:stop()
		assert(backend.doc._img == original_img, "stop() must restore original Snacks.image.doc._img")
	end)

	bdd.describe("Given inline preview enabled on a Markdown buffer with viewer_keymap", function()
		local keymap_preview
		local view_calls
		local backend

		bdd.before_each(function()
			view_calls = 0
			backend = helpers.fake_snacks_backend()
			keymap_preview = InlinePreview.new({
				on_view = function()
					view_calls = view_calls + 1
				end,
			})
			vim.cmd.enew()
			buf = vim.api.nvim_get_current_buf()
			vim.bo[buf].filetype = "markdown"
			vim.api.nvim_buf_set_lines(buf, 0, -1, false, {
				"# Title",
				"```mermaid",
				"flowchart LR",
				"A --> B",
				"```",
			})
		end)

		bdd.after_each(function()
			keymap_preview:stop()
		end)

		bdd.it("when mounted with no conflicting user map, then viewer_keymap binds locally", function()
			-- Arrange
			local fake = {
				render = function(_, cb)
					cb()
				end,
			}
			keymap_preview:configure(
				fake,
				{ command = "mmdc", scale = 2, snacks = true, inline_mermaid = true, viewer_keymap = "gV" },
				root,
				backend
			)

			-- Act
			keymap_preview:render(buf)
			local mapped = vim.api.nvim_buf_call(buf, function()
				return vim.fn.maparg("gV", "n", false, true)
			end)
			mapped.callback()

			-- Assert
			assert(type(mapped.callback) == "function")
			assert(view_calls == 1)
		end)

		bdd.it("when mounted with an existing user map on viewer_keymap, then the user map stays intact", function()
			-- Arrange
			local user_calls = 0
			local user_cb = function()
				user_calls = user_calls + 1
			end
			vim.keymap.set("n", "gV", user_cb, { buffer = buf })
			local fake = {
				render = function(_, cb)
					cb()
				end,
			}
			keymap_preview:configure(
				fake,
				{ command = "mmdc", scale = 2, snacks = true, inline_mermaid = true, viewer_keymap = "gV" },
				root,
				backend
			)

			-- Act
			keymap_preview:render(buf)
			local mapped = vim.api.nvim_buf_call(buf, function()
				return vim.fn.maparg("gV", "n", false, true)
			end)
			mapped.callback()

			-- Assert
			assert(mapped.callback == user_cb)
			assert(user_calls == 1 and view_calls == 0)
		end)

		bdd.it("when unmounted, then the plugin-owned viewer_keymap is removed", function()
			-- Arrange
			local fake = {
				render = function(_, cb)
					cb()
				end,
			}
			keymap_preview:configure(
				fake,
				{ command = "mmdc", scale = 2, snacks = true, inline_mermaid = true, viewer_keymap = "gV" },
				root,
				backend
			)
			keymap_preview:render(buf)

			-- Act
			keymap_preview:unmount(buf)
			local mapped = vim.api.nvim_buf_call(buf, function()
				return vim.fn.maparg("gV", "n", false, true)
			end)

			-- Assert
			assert(vim.tbl_isempty(mapped))
		end)
	end)
end)
