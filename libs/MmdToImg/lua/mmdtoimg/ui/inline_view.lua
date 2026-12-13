-- Buffer UI component owning per-block fence conceal extmarks, error virtual lines, and Snacks placements.
local Component = require("mmdtoimg.ui.component")

local fences_ns = vim.api.nvim_create_namespace("mmdtoimg.fences")
local errors_ns = vim.api.nvim_create_namespace("mmdtoimg.errors")

local function ensure_error_hl()
	vim.api.nvim_set_hl(0, "MmdToImgError", { default = true, link = "DiagnosticError" })
end

ensure_error_hl()

local function compute_bounds(buf)
	local width, height = 80, 40
	for _, win in ipairs(vim.fn.win_findbuf(buf)) do
		local info = vim.fn.getwininfo(win)[1]
		-- Reserve sign/number columns and margins; Snacks fits the PNG proportionally.
		width = math.min(width, info.width - info.textoff - 2)
		height = math.min(height, info.height - 4)
	end
	return math.max(1, width), math.max(1, height)
end

local function apply_conceal(buf, state)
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

local function restore_conceal(state)
	for win, saved in pairs(state.windows) do
		if vim.api.nvim_win_is_valid(win) then
			if vim.wo[win].conceallevel == saved.applied_level then
				vim.wo[win].conceallevel = saved.level
			end
			if vim.wo[win].concealcursor == saved.applied_cursor then
				vim.wo[win].concealcursor = saved.cursor
			end
		end
		state.windows[win] = nil
	end
end

local function has_image_blocks(state)
	for _, entry in pairs(state.blocks) do
		if entry.kind == "image" then
			return true
		end
	end
	return false
end

local function close_placement(placement)
	if not placement then
		return
	end
	local img = placement.img
	placement:close()
	-- Snacks deletes the terminal image on last placement close without clearing img.sent.
	if img and img.sent and (not img.placements or next(img.placements) == nil) then
		img.sent = false
	end
end

local function remove_block_entry(buf, state, id)
	local entry = state.blocks[id]
	if not entry then
		return
	end
	state.blocks[id] = nil
	close_placement(entry.placement)
	if vim.api.nvim_buf_is_valid(buf) then
		for _, mark_id in ipairs(entry.fence_marks or {}) do
			pcall(vim.api.nvim_buf_del_extmark, buf, fences_ns, mark_id)
		end
		if entry.error_mark then
			pcall(vim.api.nvim_buf_del_extmark, buf, errors_ns, entry.error_mark)
		end
	end
	if not has_image_blocks(state) then
		restore_conceal(state)
	end
end

local InlineView = Component.define({
	name = "InlineView",
	initial_buffer_state = function()
		return {
			blocks = {},
			windows = {},
		}
	end,
	render = function(_, buf, state, props)
		if type(props) ~= "table" then
			return nil
		end
		local id = props.id or (props.block.first .. ":" .. props.block.last)
		local existing = state.blocks[id]

		if props.kind == "error" then
			if
				existing
				and existing.kind == "error"
				and existing.last == props.block.last
				and vim.deep_equal(existing.error_lines, props.error_lines)
			then
				return existing.error_mark
			end
			remove_block_entry(buf, state, id)
			ensure_error_hl()
			local virt_lines = {}
			for idx, text in ipairs(props.error_lines) do
				local prefix = idx == 1 and "! " or "  "
				virt_lines[idx] = { { prefix .. text, "MmdToImgError" } }
			end
			local mark_id = vim.api.nvim_buf_set_extmark(buf, errors_ns, props.block.last - 1, 0, {
				virt_lines = virt_lines,
			})
			state.blocks[id] = {
				kind = "error",
				first = props.block.first,
				last = props.block.last,
				error_lines = vim.deepcopy(props.error_lines),
				error_mark = mark_id,
			}
			return mark_id
		end

		if props.kind == "image" then
			local width, height = compute_bounds(buf)
			if
				existing
				and existing.kind == "image"
				and existing.png_path == props.png_path
				and existing.first == props.block.first
				and existing.last == props.block.last
				and existing.width == width
				and existing.height == height
			then
				apply_conceal(buf, state)
				return existing.placement
			end
			remove_block_entry(buf, state, id)
			apply_conceal(buf, state)
			local fence_marks = {}
			for _, row in ipairs({ props.block.first, props.block.last }) do
				fence_marks[#fence_marks + 1] = vim.api.nvim_buf_set_extmark(
					buf,
					fences_ns,
					row - 1,
					0,
					{ end_col = #props.lines[row], conceal = "" }
				)
			end
			local placement = props.backend.placement.new(buf, props.png_path, {
				pos = { props.block.first + 1, 0 },
				-- Fence delimiters may have conceal_lines from Markdown highlighting.
				-- Anchor and reserve image rows on visible content instead.
				range = { props.block.first + 1, 0, props.block.last - 1, #props.lines[props.block.last - 1] },
				inline = true,
				conceal = true,
				type = "chart",
				max_width = width,
				max_height = height,
			})
			state.blocks[id] = {
				kind = "image",
				first = props.block.first,
				last = props.block.last,
				png_path = props.png_path,
				width = width,
				height = height,
				fence_marks = fence_marks,
				placement = placement,
			}
			return placement
		end

		error("Unknown InlineView render kind: " .. tostring(props.kind), 0)
	end,
	unmount = function(_, buf, state)
		local ids = {}
		for id in pairs(state.blocks) do
			ids[#ids + 1] = id
		end
		for _, id in ipairs(ids) do
			remove_block_entry(buf, state, id)
		end
		restore_conceal(state)
		if vim.api.nvim_buf_is_valid(buf) then
			vim.api.nvim_buf_clear_namespace(buf, fences_ns, 0, -1)
			vim.api.nvim_buf_clear_namespace(buf, errors_ns, 0, -1)
		end
	end,
	methods = {
		bounds = function(_, buf)
			return compute_bounds(buf)
		end,

		remove_block = function(self, buf, id)
			local state = self:get_state(buf)
			if state then
				remove_block_entry(buf, state, id)
			end
		end,

		sync_blocks = function(self, buf, keep_ids)
			local state = self:get_state(buf)
			if not state then
				return
			end
			local stale = {}
			for id in pairs(state.blocks) do
				if not keep_ids[id] then
					stale[#stale + 1] = id
				end
			end
			for _, id in ipairs(stale) do
				remove_block_entry(buf, state, id)
			end
		end,

		has_images = function(self, buf)
			local state = self:get_state(buf)
			return state ~= nil and has_image_blocks(state)
		end,
	},
})

return InlineView
