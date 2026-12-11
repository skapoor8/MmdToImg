local bdd = require("tests.bdd")
local helpers = require("tests.helpers")
local plugin = require("mmdtoimg")
local inline = require("mmdtoimg.features.inline_preview")

bdd.describe("Given inline Mermaid preview orchestration", function()
	-- fixtures ------------------------------------------------------------------

	local root = vim.uv.cwd()
	local original_mode
	local saved_level
	local saved_cursor
	local saved_background
	local created_bases
	local buf

	bdd.before_each(function()
		original_mode = vim.api.nvim_get_mode
		saved_level, saved_cursor = vim.wo.conceallevel, vim.wo.concealcursor
		saved_background = vim.o.background
		vim.wo.conceallevel, vim.wo.concealcursor = 0, ""
		created_bases = {}
		buf = nil
	end)

	bdd.after_each(function()
		inline.stop()
		vim.api.nvim_get_mode = original_mode
		vim.o.background = saved_background
		vim.wo.conceallevel, vim.wo.concealcursor = saved_level, saved_cursor
		if buf and vim.api.nvim_buf_is_valid(buf) then
			vim.api.nvim_buf_delete(buf, { force = true })
		end
		helpers.cleanup_cache_bases(created_bases)
	end)

	-- tests ---------------------------------------------------------------------

	bdd.it(
		"when rendering a fence, then placements fit bounds, preserve source, respect insert mode, and filter doc.find",
		function()
			-- Arrange
			local backend, backend_state = helpers.fake_snacks_backend()
			local opts = { command = "mmdc", scale = 2, snacks = true, inline_mermaid = true }
			local calls, callbacks = {}, {}
			local fake = {
				render = function(path, cb)
					calls[#calls + 1] = path
					created_bases[path:gsub("%.mmd$", "")] = true
					callbacks[#callbacks + 1] = cb
				end,
			}
			inline.setup(fake, opts, root, backend)
			local source = { "# Diagram", "", "```mermaid", "flowchart LR", "A --> B", "```", "after" }
			vim.cmd.enew()
			buf = vim.api.nvim_get_current_buf()
			vim.bo[buf].filetype = "markdown"
			vim.api.nvim_buf_set_lines(buf, 0, -1, false, source)
			vim.api.nvim_win_set_cursor(0, { 1, 0 })

			-- Act & Assert: initial render
			inline.update(buf)
			assert(#calls == 1)
			local base = calls[1]:gsub("%.mmd$", "")
			callbacks[1]()
			assert(#backend_state.placements == 1)
			assert(backend_state.placements[1].opts.pos[1] == 4, "Image must anchor below the concealed opening fence")
			assert(
				backend_state.placements[1].opts.range[1] == 4 and backend_state.placements[1].opts.range[3] == 5,
				"Image range must exclude both fences"
			)
			assert(backend_state.placements[1].src == base .. "." .. vim.o.background .. ".png")
			local width, height = inline.bounds(buf)
			assert(
				backend_state.placements[1].opts.max_width == width
					and backend_state.placements[1].opts.max_height == height
			)
			assert(vim.deep_equal(source, vim.api.nvim_buf_get_lines(buf, 0, -1, false)))

			-- Act & Assert: normal-mode cursor inside fence preserves image; insert mode hides it
			vim.api.nvim_win_set_cursor(0, { 4, 0 })
			inline.visibility(buf)
			assert(backend_state.closed == 0, "Normal-mode movement must preserve the Mermaid image")
			vim.api.nvim_get_mode = function()
				return { mode = "i" }
			end
			vim.api.nvim_win_set_cursor(0, { 4, 0 })
			inline.visibility(buf)
			assert(backend_state.closed > 0, "Entering the fence must remove the image and all concealment")
			callbacks[#callbacks]()
			assert(#backend_state.placements == 1, "Editing the fence must show source, not an image")
			vim.api.nvim_get_mode = original_mode
			vim.api.nvim_win_set_cursor(0, { 1, 0 })

			-- Act & Assert: renderer changes invalidate cache key
			local key = inline.key("flowchart LR\nA --> B")
			opts.scale = 3
			assert(inline.key("flowchart LR\nA --> B") ~= key, "Renderer changes must invalidate cache")
			opts.scale = 2

			-- Act & Assert: Snacks doc.find filtering respects ownership, opt-out, and filetype
			backend_state.matches = {
				{ lang = "mermaid", type = "chart", range = { 3, 0, 6, 3 } },
				{ lang = "markdown", type = "image" },
			}
			backend.doc.find(buf, function(result)
				assert(#result == 1 and result[1].type == "image")
			end)
			opts.inline_mermaid = false
			backend.doc.find(buf, function(result)
				assert(#result == 2)
			end)
			inline.update(buf)
			callbacks[1]()
			assert(#backend_state.placements == 1, "Stale callbacks must not replace updated buffer")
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
		end
	)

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
		inline.setup(fake_plugin, fake_opts, root, backend)

		-- Act
		inline.update(buf)
		assert(backend_state.sent_count == 1, "Initial display must send image once")
		mode = "i"
		inline.visibility(buf)
		for _, img in pairs(backend_state.images) do
			assert(img.sent == false, "Closing the last placement must reset img.sent to false")
		end
		mode = "n"
		inline.visibility(buf)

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
		inline.setup(fake_plugin, fake_opts, root, backend)

		-- Act & Assert: failure renders formatted error without placement
		inline.update(buf)
		local lines = helpers.read_error_lines(buf)
		assert(#backend_state.placements == 0, "Failed render must not create a placement")
		assert(#lines == 2 and lines[1]:find("MmdToImg: Mermaid render failed", 1, true))
		assert(lines[2]:find("Parse error on line 2", 1, true))

		-- Act & Assert: unchanged refresh reuses cached error
		local calls_before = render_calls
		inline.update(buf)
		assert(render_calls == calls_before, "Unchanged failed block must not re-run renderer")

		-- Act & Assert: insert mode hides error, normal mode restores cached error
		vim.api.nvim_win_set_cursor(0, { 3, 0 })
		mode = "i"
		inline.visibility(buf)
		assert(#helpers.read_error_lines(buf) == 0, "Edit mode must hide error virt_lines")
		mode = "n"
		inline.visibility(buf)
		assert(#helpers.read_error_lines(buf) == 2 and render_calls == calls_before)

		-- Act & Assert: fixing block clears error and creates placement
		should_fail = false
		vim.api.nvim_buf_set_lines(buf, 0, -1, false, {
			"```mermaid",
			"flowchart LR",
			"  A[" .. unique .. "] --> B[Fixed]",
			"```",
		})
		inline.update(buf)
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
		inline.setup(fake, opts, root, backend)
		inline.update(buf)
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
		inline.update(buf)
		assert(#backend_state.placements == created_before, "Unchanged visibility must preserve placements")
		assert(calls > 0)
	end)

	bdd.it(
		"when driven automatically through plugin.setup and editor autocmds, then open, debounce, edit, theme, and opt-out work",
		function()
			-- Arrange
			local original_snacks = package.loaded.snacks
			local original_render = plugin.render
			local original_update = inline.update
			local saved_normal = vim.api.nvim_get_hl(0, { name = "Normal" })
			local backend, backend_state = helpers.fake_snacks_backend()
			package.loaded.snacks = { did_setup = true, config = { image = {} }, image = backend }
			local renders, updates = 0, 0
			plugin.render = function(path, cb, settings)
				renders = renders + 1
				assert(settings.themes, "Cache key and rendering must share a settings snapshot")
				local base = path:gsub("%.mmd$", "")
				created_bases[base] = true
				helpers.write_bytes(base .. ".light.png", helpers.TINY_PNG)
				helpers.write_bytes(base .. ".dark.png", helpers.TINY_PNG)
				cb()
			end

			local ok, err = pcall(function()
				plugin.setup({ auto_render = false, snacks = true, inline_mermaid = true, theme = "nvim" })
				vim.cmd.enew()
				buf = vim.api.nvim_get_current_buf()
				local source = { "```mermaid", "flowchart LR", "A[" .. vim.fn.tempname() .. "] --> B", "```" }
				vim.api.nvim_buf_set_lines(buf, 0, -1, false, source)
				vim.api.nvim_win_set_cursor(0, { 2, 0 })
				vim.bo[buf].filetype = "markdown"

				assert(
					vim.wait(2000, function()
						return backend_state.active == 1
					end),
					"Opening Markdown must automatically replace a fence in normal mode, even with cursor inside"
				)
				assert(renders == 1 and vim.api.nvim_get_mode().mode == "n")
				assert(
					vim.wo.conceallevel == 2 and vim.wo.concealcursor == "n",
					"Normal-mode replacement must work with default conceal settings"
				)
				assert(helpers.fence_mark_count(buf) == 2, "Fence delimiters must be concealed without Treesitter")
				assert(vim.deep_equal(source, vim.api.nvim_buf_get_lines(buf, 0, -1, false)))

				-- Repeated attachment coalesces into one deferred update without rebuilding placements
				inline.update = function(target)
					if target == buf then
						updates = updates + 1
					end
					return original_update(target)
				end
				local placement_count = #backend_state.placements
				plugin.attach_snacks()
				plugin.attach_snacks()
				plugin.attach_snacks()
				assert(vim.wait(1000, function()
					return updates > 0
				end))
				vim.wait(200, function()
					return false
				end)
				assert(updates == 1, "Repeated attachment must coalesce into one deferred update")
				assert(#backend_state.placements == placement_count, "Unchanged refreshes must preserve placements")

				-- Insert mode reveals source and restores conceal; Normal mode restores preview
				vim.api.nvim_get_mode = function()
					return { mode = "i" }
				end
				vim.api.nvim_exec_autocmds("ModeChanged", { pattern = "n:i" })
				assert(backend_state.active == 0, "Insert mode must expose the source")
				assert(vim.wo.conceallevel == 0 and vim.wo.concealcursor == "", "Editing must restore window settings")
				assert(helpers.fence_mark_count(buf) == 0, "Editing must reveal fence delimiters")
				vim.api.nvim_get_mode = original_mode
				vim.api.nvim_exec_autocmds("ModeChanged", { pattern = "i:n" })
				assert(backend_state.active == 1, "Returning to normal mode must restore the preview without a command")

				-- TextChanged, ColorScheme, and background changes trigger automatic refreshes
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

				count = renders
				vim.api.nvim_set_hl(0, "Normal", { fg = "#abcdef", bg = "#102030" })
				vim.api.nvim_exec_autocmds("ColorScheme", { pattern = "test" })
				assert(
					vim.wait(2000, function()
						return renders > count and backend_state.active == 1
					end),
					"Colorscheme changes must automatically refresh previews"
				)
				vim.api.nvim_set_hl(0, "Normal", saved_normal)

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

				-- Opt-out removes placements and stop invalidates pending debounced updates
				plugin.setup({ inline_mermaid = false })
				assert(backend_state.active == 0, "Opt-out must remove inline placements")
				assert(vim.wo.conceallevel == 0 and vim.wo.concealcursor == "", "Opt-out must restore conceal settings")
				updates = 0
				inline.setup(plugin, { snacks = true, inline_mermaid = true }, root, backend)
				inline.stop()
				vim.wait(250, function()
					return false
				end)
				assert(updates == 0, "Stopping must invalidate pending updates")
			end)

			-- Restore globals
			inline.stop()
			vim.api.nvim_set_hl(0, "Normal", saved_normal)
			plugin.render = original_render
			inline.update = original_update
			package.loaded.snacks = original_snacks
			plugin.setup({ auto_render = false, snacks = true, inline_mermaid = true, theme = "default" })
			assert(ok, err)
		end
	)
end)
