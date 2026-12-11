-- Pure Neovim buffer/window UI primitives for inline Mermaid previews and error virtual lines.
local M = {}

local fences_ns = vim.api.nvim_create_namespace("mmdtoimg.fences")
local errors_ns = vim.api.nvim_create_namespace("mmdtoimg.errors")

local function ensure_error_hl()
	vim.api.nvim_set_hl(0, "MmdToImgError", { default = true, link = "DiagnosticError" })
end

ensure_error_hl()

function M.bounds(buf)
	local width, height = 80, 40
	for _, win in ipairs(vim.fn.win_findbuf(buf)) do
		local info = vim.fn.getwininfo(win)[1]
		-- Reserve sign/number columns and margins; Snacks fits the PNG proportionally.
		width = math.min(width, info.width - info.textoff - 2)
		height = math.min(height, info.height - 4)
	end
	return math.max(1, width), math.max(1, height)
end

function M.show_error(buf, block, error_lines)
	ensure_error_hl()
	local virt_lines = {}
	for idx, text in ipairs(error_lines) do
		local prefix = idx == 1 and "! " or "  "
		virt_lines[idx] = { { prefix .. text, "MmdToImgError" } }
	end
	vim.api.nvim_buf_set_extmark(buf, errors_ns, block.last - 1, 0, {
		virt_lines = virt_lines,
	})
end

function M.apply_conceal(buf, state)
	-- Conceal must remain active on the cursor line in normal mode.
	-- Restore the user's window settings when source editing resumes or we detach.
	for _, win in ipairs(vim.fn.win_findbuf(buf)) do
		if not state.windows[win] then
			local level, cursor = vim.wo[win].conceallevel, vim.wo[win].concealcursor
			local applied_level = math.max(2, level)
			local applied_cursor = cursor:find("n", 1, true) and cursor or cursor .. "n"
			state.windows[win] = {
				level = level,
				cursor = cursor,
				applied_level = applied_level,
				applied_cursor = applied_cursor,
			}
			vim.wo[win].conceallevel, vim.wo[win].concealcursor = applied_level, applied_cursor
		end
	end
end

function M.conceal_fences(buf, block, lines)
	for _, row in ipairs({ block.first, block.last }) do
		vim.api.nvim_buf_set_extmark(buf, fences_ns, row - 1, 0, { end_col = #lines[row], conceal = "" })
	end
end

function M.show_image(buf, state, block, lines, png_path, image_backend)
	M.apply_conceal(buf, state)
	M.conceal_fences(buf, block, lines)
	local width, height = M.bounds(buf)
	local placement = image_backend.placement.new(buf, png_path, {
		pos = { block.first + 1, 0 },
		-- Fence delimiters may have conceal_lines from Markdown highlighting.
		-- Anchor and reserve image rows on visible content instead.
		range = { block.first + 1, 0, block.last - 1, #lines[block.last - 1] },
		inline = true,
		conceal = true,
		type = "chart",
		max_width = width,
		max_height = height,
	})
	state.placements[#state.placements + 1] = placement
	return placement
end

function M.clear(buf, state)
	if not state then
		return
	end
	for _, placement in ipairs(state.placements) do
		local img = placement.img
		placement:close()
		-- Snacks deletes the terminal image on last placement close without clearing img.sent.
		if img and img.sent and (not img.placements or next(img.placements) == nil) then
			img.sent = false
		end
	end
	for win, saved in pairs(state.windows) do
		if vim.api.nvim_win_is_valid(win) then
			if vim.wo[win].conceallevel == saved.applied_level then
				vim.wo[win].conceallevel = saved.level
			end
			if vim.wo[win].concealcursor == saved.applied_cursor then
				vim.wo[win].concealcursor = saved.cursor
			end
		end
	end
	if vim.api.nvim_buf_is_valid(buf) then
		vim.api.nvim_buf_clear_namespace(buf, fences_ns, 0, -1)
		vim.api.nvim_buf_clear_namespace(buf, errors_ns, 0, -1)
	end
end

return M
