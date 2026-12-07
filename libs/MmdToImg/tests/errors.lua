-- Fast headless Lua unit specs for PNG validation, error formatting, re-send, and inline error state.
local inline = require("mmdtoimg.inline")
local outputs = require("mmdtoimg.outputs")

local temp = vim.fn.tempname()
vim.fn.mkdir(temp, "p")
local created_cache_bases = {}
local original_mode = vim.api.nvim_get_mode

local function write_bytes(path, bytes)
	local fd = assert(io.open(path, "wb"))
	fd:write(bytes)
	fd:close()
end

local function read_error_lines(buf)
	local ns = vim.api.nvim_get_namespaces()["mmdtoimg.errors"]
	if not ns then
		return {}
	end
	local marks = vim.api.nvim_buf_get_extmarks(buf, ns, 0, -1, { details = true })
	local lines = {}
	for _, mark in ipairs(marks) do
		for _, vl in ipairs(mark[4].virt_lines or {}) do
			local chunks = {}
			for _, chunk in ipairs(vl) do
				chunks[#chunks + 1] = chunk[1]
			end
			lines[#lines + 1] = table.concat(chunks)
		end
	end
	return lines
end

local minimal_png = "\137PNG\r\n\26\n\0\0\0\13IHDR\0\0\0\2\0\0\0\3"

local ok, err = pcall(function()
	-- Given PNG scale clamping for terminal image limits ------------------------
	do
		local plugin = require("mmdtoimg")
		-- Small diagram retains full configured scale
		assert(plugin.png_scale(400, 200, 2, 12 * 1024 * 1024, 2400) == 2, "Small diagrams must keep full scale")
		-- Tall PLAN.md diagram-1 (861x2077) clamps below 2400px height and 12 MiB RGBA
		local clamped = plugin.png_scale(861, 2077, 2, 12 * 1024 * 1024, 2400)
		local est_w = 800 * clamped
		local est_h = (2077 * (800 / 861)) * clamped
		assert(clamped < 2 and clamped >= 1, "Tall diagram must clamp scale cleanly (got " .. clamped .. ")")
		assert(est_h <= 2400, "Clamped height must stay within max_png_dimension")
		assert(est_w * est_h * 4 <= 12 * 1024 * 1024, "Clamped RGBA size must stay within max_png_rgba")
	end

	-- Given PNG output validation ------------------------------------------------
	do
		-- Arrange
		local good = temp .. "/good.png"
		local empty = temp .. "/empty.png"
		local corrupt = temp .. "/corrupt.png"
		write_bytes(good, minimal_png)
		write_bytes(empty, "")
		write_bytes(corrupt, "not a png at all")

		-- Act & Assert
		local valid, w, h = outputs.valid_png(good)
		assert(valid and w == 2 and h == 3, "Valid PNG must report positive IHDR dimensions")
		assert(not outputs.valid_png(empty), "Empty PNG must fail validation")
		assert(not outputs.valid_png(corrupt), "Corrupt PNG must fail validation")

		local base = temp .. "/existing"
		write_bytes(base .. ".light.png", minimal_png .. "PRIOR")
		write_bytes(base .. ".dark.png", minimal_png .. "PRIOR")
		vim.fn.writefile({ "<svg/>" }, base .. ".svg")
		local staging = temp .. "/bad-staging"
		vim.fn.mkdir(staging, "p")
		write_bytes(staging .. "/light.png", "")
		write_bytes(staging .. "/dark.png", minimal_png)
		vim.fn.writefile({ "<svg/>" }, staging .. "/combined.svg")

		local published = pcall(outputs.publish, staging, base)
		assert(not published, "outputs.publish must reject empty or corrupt PNGs")
		local fd = assert(io.open(base .. ".light.png", "rb"))
		local kept = fd:read("*a")
		fd:close()
		assert(kept == minimal_png .. "PRIOR", "Failed PNG validation must preserve prior outputs")
	end

	-- Given error formatting -----------------------------------------------------
	do
		-- Arrange
		local raw = table.concat({
			"Generating single mermaid chart",
			"",
			"Error: Parse error on line 2:",
			"...lowchart TD  A --> [broken {{{",
			"----------------------^",
			"Expecting 'AMP', got 'SQS'",
			"Parser.parseError (https://mermaid-cli-intercept.invalid/mermaid.mjs:409:21)",
			"    at #evaluate (file:///puppeteer-core/ExecutionContext.js:402:19)",
			"    at async renderMermaid (file:///mermaid-cli/src/index.js:689:22)",
		}, "\n")

		-- Act
		local lines = inline.format_error(raw)

		-- Assert
		assert(lines[1] == "MmdToImg: Mermaid render failed")
		assert(lines[2] == "Error: Parse error on line 2:")
		for _, line in ipairs(lines) do
			assert(not line:find("puppeteer-core", 1, true), "Stack frames must be stripped")
			assert(not line:find("Parser.parseError", 1, true), "Parser.parseError frame must be stripped")
		end
	end

	-- Given an inline image placement whose terminal image is deleted on close ---
	do
		-- Arrange
		local sent_count = 0
		local cached_images = {}
		local backend = {
			doc = {
				find = function(_, cb)
					cb({})
				end,
			},
			placement = {
				new = function(_, src)
					local img = cached_images[src]
					if not img then
						img = { src = src, sent = false, placements = {} }
						cached_images[src] = img
					end
					if not img.sent then
						img.sent = true
						sent_count = sent_count + 1
					end
					local p = { img = img }
					img.placements[p] = true
					p.close = function()
						img.placements[p] = nil
					end
					return p
				end,
			},
		}
		local mode = "n"
		vim.api.nvim_get_mode = function()
			return { mode = mode }
		end
		local fake_opts = { command = "mmdc", scale = 2, snacks = true, inline_mermaid = true, theme = "default" }
		local fake_plugin = {
			render = function(path, cb)
				local base = path:gsub("%.mmd$", "")
				created_cache_bases[base] = true
				write_bytes(base .. ".light.png", minimal_png)
				write_bytes(base .. ".dark.png", minimal_png)
				cb()
			end,
		}
		vim.cmd.enew()
		local buf = vim.api.nvim_get_current_buf()
		vim.bo[buf].filetype = "markdown"
		local unique = vim.fn.tempname()
		vim.api.nvim_buf_set_lines(buf, 0, -1, false, {
			"```mermaid",
			"flowchart LR",
			"A[" .. unique .. "] --> B",
			"```",
		})
		vim.api.nvim_win_set_cursor(0, { 2, 0 })
		inline.setup(fake_plugin, fake_opts, vim.uv.cwd(), backend)

		-- Act
		inline.update(buf)
		assert(sent_count == 1, "Initial display must send image once")
		mode = "i"
		inline.visibility(buf)
		for _, img in pairs(cached_images) do
			assert(img.sent == false, "Closing the last placement must reset img.sent to false")
		end
		mode = "n"
		inline.visibility(buf)

		-- Assert
		assert(sent_count == 2, "Re-display after close must re-transmit image data (got " .. sent_count .. ")")

		inline.stop()
		vim.api.nvim_get_mode = original_mode
		vim.api.nvim_buf_delete(buf, { force = true })
	end

	-- Given a failing inline render (unit state transitions) ---------------------
	do
		-- Arrange
		local placements, render_calls = 0, 0
		local backend = {
			doc = {
				find = function(_, cb)
					cb({})
				end,
			},
			placement = {
				new = function()
					placements = placements + 1
					return { close = function() end }
				end,
			},
		}
		local mode = "n"
		vim.api.nvim_get_mode = function()
			return { mode = mode }
		end
		local should_fail = true
		local fake_opts = { command = "mmdc", scale = 2, snacks = true, inline_mermaid = true, theme = "default" }
		local fake_plugin = {
			render = function(path, cb)
				render_calls = render_calls + 1
				local base = path:gsub("%.mmd$", "")
				created_cache_bases[base] = true
				if should_fail then
					cb("Error: Parse error on line 2:\n    at #evaluate (file:///puppeteer-core/x.js:1:1)")
				else
					write_bytes(base .. ".light.png", minimal_png)
					write_bytes(base .. ".dark.png", minimal_png)
					cb()
				end
			end,
		}
		vim.cmd.enew()
		local buf = vim.api.nvim_get_current_buf()
		vim.bo[buf].filetype = "markdown"
		local unique = vim.fn.tempname()
		vim.api.nvim_buf_set_lines(buf, 0, -1, false, {
			"```mermaid",
			"flowchart TD",
			"  A[" .. unique .. "] --> [broken",
			"```",
		})
		vim.api.nvim_win_set_cursor(0, { 1, 0 })
		inline.setup(fake_plugin, fake_opts, vim.uv.cwd(), backend)

		-- Act: render failure displays error without creating an image placement
		inline.update(buf)
		local lines = read_error_lines(buf)

		-- Assert
		assert(placements == 0, "Failed render must not create a placement")
		assert(#lines == 2 and lines[1]:find("MmdToImg: Mermaid render failed", 1, true))
		assert(lines[2]:find("Parse error on line 2", 1, true))

		-- Act & Assert: unchanged refresh reuses cached error without re-invoking render
		local calls_before = render_calls
		inline.update(buf)
		assert(render_calls == calls_before, "Unchanged failed block must not re-run renderer")

		-- Act & Assert: edit mode hides error and returning restores cached error
		vim.api.nvim_win_set_cursor(0, { 3, 0 })
		mode = "i"
		inline.visibility(buf)
		assert(#read_error_lines(buf) == 0, "Edit mode must hide error virt_lines")
		mode = "n"
		inline.visibility(buf)
		assert(#read_error_lines(buf) == 2 and render_calls == calls_before)

		-- Act & Assert: fixing block clears error and creates placement
		should_fail = false
		vim.api.nvim_buf_set_lines(buf, 0, -1, false, {
			"```mermaid",
			"flowchart LR",
			"  A[" .. unique .. "] --> B[Fixed]",
			"```",
		})
		inline.update(buf)
		assert(#read_error_lines(buf) == 0, "Fixed block must clear error extmarks")
		assert(placements == 1, "Fixed block must create an image placement")

		inline.stop()
		vim.api.nvim_get_mode = original_mode
		vim.api.nvim_buf_delete(buf, { force = true })
	end
end)

inline.stop()
vim.api.nvim_get_mode = original_mode
for base in pairs(created_cache_bases) do
	for _, suffix in ipairs({ ".mmd", ".light.png", ".dark.png", ".svg" }) do
		vim.fn.delete(base .. suffix)
	end
end
vim.fn.delete(temp, "rf")
assert(ok, err)
print("Error display, PNG validation, and re-send unit tests passed")
