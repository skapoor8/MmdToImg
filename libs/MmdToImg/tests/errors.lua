-- BDD integration and real-mmdc E2E tests for blank-image re-send, PNG validation, and inline error display.
local plugin = require("mmdtoimg")
local inline = require("mmdtoimg.inline")
local outputs = require("mmdtoimg.outputs")

local temp = vim.fn.tempname()
vim.fn.mkdir(temp, "p")
local created_cache_bases = {}
local original_notify = vim.notify
local original_mode = vim.api.nvim_get_mode
local notices = {}
vim.notify = function(msg, level)
	notices[#notices + 1] = { msg = msg, level = level }
end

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
	-- Given PNG output validation ------------------------------------------------
	do
		-- Arrange
		local good = temp .. "/good.png"
		local empty = temp .. "/empty.png"
		local corrupt = temp .. "/corrupt.png"
		write_bytes(good, minimal_png)
		write_bytes(empty, "")
		write_bytes(corrupt, "not a png at all")

		-- Act & Assert: valid PNG passes with dimensions; empty/corrupt fail
		local valid, w, h = outputs.valid_png(good)
		assert(valid and w == 2 and h == 3, "Valid PNG must report positive IHDR dimensions")
		assert(not outputs.valid_png(empty), "Empty PNG must fail validation")
		assert(not outputs.valid_png(corrupt), "Corrupt PNG must fail validation")

		-- Arrange: existing published outputs + staging dir with corrupt PNG
		local base = temp .. "/existing"
		write_bytes(base .. ".light.png", minimal_png .. "PRIOR")
		write_bytes(base .. ".dark.png", minimal_png .. "PRIOR")
		vim.fn.writefile({ "<svg/>" }, base .. ".svg")
		local staging = temp .. "/bad-staging"
		vim.fn.mkdir(staging, "p")
		write_bytes(staging .. "/light.png", "")
		write_bytes(staging .. "/dark.png", minimal_png)
		vim.fn.writefile({ "<svg/>" }, staging .. "/combined.svg")

		-- Act & Assert: publish rejects invalid PNG and preserves prior outputs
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
						-- Mirrors snacks.image.image:del(): deletes terminal image without clearing img.sent.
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

		-- Act: display, hide in insert mode (triggers clear -> close), then return to normal mode
		inline.update(buf)
		assert(sent_count == 1, "Initial display must send image once")
		mode = "i"
		inline.visibility(buf)
		for _, img in pairs(cached_images) do
			assert(img.sent == false, "Closing the last placement must reset img.sent to false")
		end
		mode = "n"
		inline.visibility(buf)

		-- Assert: returning to normal mode re-sends image data instead of showing a blank rectangle
		assert(sent_count == 2, "Re-display after close must re-transmit image data (got " .. sent_count .. ")")

		inline.stop()
		vim.api.nvim_get_mode = original_mode
		vim.api.nvim_buf_delete(buf, { force = true })
	end

	-- Given real mmdc E2E rendering of PLAN.md culprit and current diagrams ------
	do
		-- Arrange
		local diagrams = {
			{
				name = "plan_current_1",
				content = [[flowchart TD
  Pub["Stable release publication"]
  Pub --> Tag["Create or reuse vMAJOR.MINOR.PATCH tag"]
  Tag --> GH["Run GoReleaser to publish GitHub release"]
  GH -->|fails| ErrGH["Return error, floating tag untouched"]
  GH -->|succeeds| Opt{"workspace.release.floating_major_tags?"}
  Opt -->|false or omitted| Done["Done"]
  Opt -->|true| Stable{"Strict vMAJOR.MINOR.PATCH?"}
  Stable -->|no, RC| Done
  Stable -->|yes| Latest{"Highest stable tag in major?"}
  Latest -->|no| Skip["Skip move and log message"]
  Latest -->|yes| Push["Set local vMAJOR and force-push to origin"]
  Push -->|fails| Rollback["Restore local vMAJOR ref and return error"]
  Push -->|succeeds or up to date| Done]],
			},
			{
				name = "plan_current_2",
				content = [=[flowchart TD
  Manifest["premise.yaml with workspace.release"] --> Unknown{"Unknown key?"}
  Unknown -->|yes| RejectManifest["Reject manifest load"]
  Unknown -->|no| ValidManifest["State: Valid manifest"]
  ValidManifest --> Mode{"floating_major_tags?"}
  Mode -->|false or omitted| NoFloat["Publish stable v0.1.0, no v0 tag"]
  Mode -->|true| Channel{"Release channel"}
  Channel -->|rc| NoFloatRC["Publish RC, no v0 tag"]
  Channel -->|stable| GoRel{"GoReleaser succeeds?"}
  GoRel -->|no| NoFloatErr["Fail release, v0 untouched"]
  GoRel -->|yes| StatePublished["State: Stable GitHub release published"]
  StatePublished --> First["No v0 exists: create v0 at HEAD"]
  StatePublished --> Advance["v0 at older commit: move v0 to HEAD"]
  StatePublished --> Retry["v0 already at HEAD: succeed idempotently"]
  StatePublished --> Older["Higher v1.3.0 exists for v1.2.0: keep v1 unchanged"]
  StatePublished --> PushFail["Remote push fails: restore local v0 and error"]]=],
			},
			{
				name = "plan_original_culprit_1",
				content = [[flowchart TD
  Pub["Stable release publication\n(PublishRelease / PublishGitHubRelease / PublishStableRelease)"]
  Pub --> Tag["Create or reuse immutable vMAJOR.MINOR.PATCH tag"]
  Tag --> GH["Run GoReleaser to publish GitHub release"]
  GH -->|"fails"| ErrGH["Return error; floating tag untouched"]
  GH -->|"succeeds"| Opt{"workspace.release.floating_major_tags?"}
  Opt -->|"false or omitted"| Done["Done"]
  Opt -->|"true"| Stable{"Strict vMAJOR.MINOR.PATCH?"}
  Stable -->|"no (RC)"| Done
  Stable -->|"yes"| Latest{"Highest stable tag in major?"}
  Latest -->|"no"| Skip["Skip move; log message"]
  Latest -->|"yes"| Push["Set local refs/tags/vMAJOR and force-push to origin"]
  Push -->|"fails"| Rollback["Restore local vMAJOR ref; return error"]
  Push -->|"succeeds or already up to date"| Done]],
			},
			{
				name = "plan_original_culprit_2",
				content = [=[flowchart TD
  Manifest["premise.yaml with workspace.release"] --> Unknown{"Unknown key?"}
  Unknown -->|"yes"| RejectManifest["Reject manifest load"]
  Unknown -->|"no"| ValidManifest["State: Valid manifest"]
  ValidManifest --> Mode{"floating_major_tags?"}
  Mode -->|"false or omitted"| NoFloat["Publish stable v0.1.0; no v0 tag"]
  Mode -->|"true"| Channel{"Release channel"}
  Channel -->|"rc (v0.1.0-rc.1)"| NoFloatRC["Publish RC; no v0 tag"]
  Channel -->|"stable"| GoRel{"GoReleaser succeeds?"}
  GoRel -->|"no"| NoFloatErr["Fail release; v0 untouched"]
  GoRel -->|"yes"| StatePublished["State: Stable GitHub release published"]
  StatePublished --> First["No v0 exists -> create v0 at HEAD"]
  StatePublished --> Advance["v0 at older commit -> move v0 to HEAD"]
  StatePublished --> Retry["v0 already at HEAD -> succeed idempotently"]
  StatePublished --> Older["Higher v1.3.0 exists when publishing v1.2.0 -> keep v1 unchanged"]
  StatePublished --> PushFail["Remote push fails -> restore local v0 and return error"]]=],
			},
		}

		local placements = {}
		local backend = {
			doc = {
				find = function(_, cb)
					cb({})
				end,
			},
			placement = {
				new = function(_, src, popts)
					local p = { src = src, opts = popts, close = function() end }
					placements[#placements + 1] = p
					return p
				end,
			},
		}
		local e2e_opts = {
			command = "mmdc",
			scale = 2,
			snacks = true,
			inline_mermaid = true,
			theme = "default",
			timeout = 120000,
			puppeteer_config = vim.env.MMD_TO_IMG_PUPPETEER_CONFIG,
		}
		plugin.setup({
			auto_render = false,
			snacks = false,
			puppeteer_config = vim.env.MMD_TO_IMG_PUPPETEER_CONFIG,
		})
		inline.setup(plugin, e2e_opts, vim.uv.cwd(), backend)

		local md = { "# Culprit & Current PLAN.md Diagrams", "" }
		local diagram_by_pos = {}
		for _, d in ipairs(diagrams) do
			md[#md + 1] = "```mermaid"
			diagram_by_pos[#md + 1] = d.name
			vim.list_extend(md, vim.split(d.content, "\n", { plain = true }))
			md[#md + 1] = "```"
			md[#md + 1] = ""
		end
		vim.cmd.enew()
		local buf = vim.api.nvim_get_current_buf()
		vim.bo[buf].filetype = "markdown"
		vim.api.nvim_buf_set_lines(buf, 0, -1, false, md)
		vim.api.nvim_win_set_cursor(0, { 1, 0 })

		-- Act
		inline.update(buf)
		assert(
			vim.wait(120000, function()
				return #placements == #diagrams
			end),
			"Timed out rendering culprit/current PLAN.md diagrams (got " .. #placements .. ")"
		)

		-- Assert
		assert(#read_error_lines(buf) == 0, "Valid diagrams must produce zero error extmarks")
		for _, p in ipairs(placements) do
			local valid, w, h = outputs.valid_png(p.src)
			assert(valid and w > 0 and h > 0, "Rendered PNG must be valid: " .. p.src)
			local base = p.src:gsub("%.%a+%.png$", "")
			created_cache_bases[base] = true
			local stat = assert(vim.uv.fs_stat(p.src))
			local name = assert(diagram_by_pos[p.opts.pos[1]], "Unexpected placement row: " .. tostring(p.opts.pos[1]))
			print(string.format("E2E VALID [%s]: %dx%d (%d bytes) -> %s", name, w, h, stat.size, p.src))
		end

		-- Given genuinely invalid Mermaid (real mmdc E2E) --------------------------
		-- Arrange
		local invalid_md = {
			"# Invalid Mermaid Test",
			"",
			"```mermaid",
			"flowchart TD",
			"  A --> [broken syntax {{{",
			"```",
		}
		placements = {}
		local render_calls = 0
		local orig_render = plugin.render
		plugin.render = function(path, cb, settings)
			render_calls = render_calls + 1
			local base = path:gsub("%.mmd$", "")
			created_cache_bases[base] = true
			return orig_render(path, cb, settings)
		end
		vim.api.nvim_buf_set_lines(buf, 0, -1, false, invalid_md)
		vim.api.nvim_win_set_cursor(0, { 1, 0 })

		-- Act: render genuinely invalid Mermaid
		inline.update(buf)
		assert(
			vim.wait(60000, function()
				return #read_error_lines(buf) > 0
			end),
			"Invalid Mermaid must display inline error extmarks"
		)

		-- Assert: error displayed, zero placements, source unconcealed
		local err_lines = read_error_lines(buf)
		assert(#placements == 0, "Invalid Mermaid must not create an image placement")
		local fences_ns = vim.api.nvim_get_namespaces()["mmdtoimg.fences"]
		assert(
			#vim.api.nvim_buf_get_extmarks(buf, fences_ns, 0, -1, {}) == 0,
			"Invalid Mermaid must not conceal broken source fences"
		)
		assert(err_lines[1]:find("MmdToImg: Mermaid render failed", 1, true), "Header must appear in error virt_lines")
		local joined = table.concat(err_lines, "\n")
		assert(joined:find("Parse error", 1, true), "Parse error detail must appear in error virt_lines")
		print("E2E INVALID MERMAID ERROR DISPLAY:\n" .. joined)

		-- Act & Assert: unchanged refresh reuses cached error without re-spawning mmdc
		local calls_before = render_calls
		inline.update(buf)
		assert(render_calls == calls_before, "Unchanged failed block must reuse cached error without re-running mmdc")
		assert(#read_error_lines(buf) > 0, "Cached error must stay visible on unchanged refresh")

		-- Act & Assert: entering insert mode inside the block hides error virt_lines cleanly
		vim.api.nvim_get_mode = function()
			return { mode = "i" }
		end
		vim.api.nvim_win_set_cursor(0, { 4, 0 })
		inline.visibility(buf)
		assert(#read_error_lines(buf) == 0, "Error extmarks must hide while editing the broken block")
		vim.api.nvim_get_mode = original_mode
		inline.visibility(buf)
		assert(#read_error_lines(buf) > 0, "Error extmarks must reappear when leaving edit mode if still invalid")
		assert(render_calls == calls_before, "Returning from edit mode without edits must use cached error")

		-- Act & Assert: fixing the block clears errors and renders a valid image
		vim.api.nvim_buf_set_lines(buf, 0, -1, false, {
			"# Fixed Mermaid Test",
			"",
			"```mermaid",
			"flowchart LR",
			"  A[Fixed] --> B[Rendered]",
			"```",
		})
		vim.api.nvim_win_set_cursor(0, { 1, 0 })
		inline.update(buf)
		assert(
			vim.wait(60000, function()
				return #placements == 1
			end),
			"Fixing invalid Mermaid must render an inline image"
		)
		assert(#read_error_lines(buf) == 0, "Fixing invalid Mermaid must clear error extmarks")
		local valid, w, h = outputs.valid_png(placements[1].src)
		assert(valid and w > 0 and h > 0, "Fixed diagram must produce a valid PNG")
		print(string.format("E2E RECOVERED AFTER FIX: %dx%d -> %s", w, h, placements[1].src))

		plugin.render = orig_render
		inline.stop()
		vim.api.nvim_buf_delete(buf, { force = true })
	end
end)

inline.stop()
vim.notify = original_notify
vim.api.nvim_get_mode = original_mode
for base in pairs(created_cache_bases) do
	for _, suffix in ipairs({ ".mmd", ".light.png", ".dark.png", ".svg" }) do
		vim.fn.delete(base .. suffix)
	end
end
vim.fn.delete(temp, "rf")
assert(ok, err)
print("Error display, PNG validation, re-send, and culprit E2E tests passed")
