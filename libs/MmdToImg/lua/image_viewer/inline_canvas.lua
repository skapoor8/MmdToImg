-- Generic buffer-scoped inline image canvas subcomponent with full-width bounds and wrap-safe concealment.
local Cropper = require("image_viewer.cropper")
local Viewport = require("image_viewer.viewport")

local M = {}
M.__index = M

local function has_conceal_lines()
	return vim.fn.has("nvim-0.11.4") == 1
end

local function compute_bounds(buf, max_height_ratio)
	local ratio = max_height_ratio or 0.75
	local width, height = nil, nil
	for _, win in ipairs(vim.fn.win_findbuf(buf)) do
		local info = vim.fn.getwininfo(win)[1]
		if info then
			local usable_w = math.max(1, (info.width or 80) - (info.textoff or 0) - 2)
			local max_win_h = math.max(1, (info.height or 24) - 2)
			local ratio_h = math.floor((info.height or 24) * ratio)
			local usable_h = math.min(max_win_h, math.max(math.min(4, max_win_h), ratio_h))
			width = width and math.min(width, usable_w) or usable_w
			height = height and math.min(height, usable_h) or usable_h
		end
	end
	if not width then
		local fallback_w = math.max(1, (vim.o.columns or 80) - 4)
		local max_win_h = math.max(1, (vim.o.lines or 24) - 4)
		local ratio_h = math.floor((vim.o.lines or 24) * ratio)
		width = fallback_w
		height = math.min(max_win_h, math.max(math.min(4, max_win_h), ratio_h))
	end
	return math.max(1, width), math.max(1, height)
end

local function needs_wrap_collapse(buf, lines, first, last)
	if not lines or last - 1 <= first + 1 then
		return false
	end
	local max_text_width = 0
	for row = first + 1, last - 1 do
		local line = lines[row] or ""
		max_text_width = math.max(max_text_width, vim.api.nvim_strwidth(line))
	end
	if max_text_width == 0 then
		return false
	end
	for _, win in ipairs(vim.fn.win_findbuf(buf)) do
		if vim.wo[win].wrap then
			local info = vim.fn.getwininfo(win)[1]
			if info and ((info.width or 80) - (info.textoff or 0)) < max_text_width then
				return true
			end
		end
	end
	return false
end

local function apply_conceal(buf, state)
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

local function conceal_delimiter(buf, ns, row, line_text)
	if has_conceal_lines() then
		return vim.api.nvim_buf_set_extmark(buf, ns, row - 1, 0, {
			conceal_lines = "",
		})
	end
	return vim.api.nvim_buf_set_extmark(buf, ns, row - 1, 0, {
		end_col = #(line_text or ""),
		conceal = "",
	})
end

function M.new(deps)
	deps = deps or {}
	local self = setmetatable({}, M)
	self.deps = deps
	local ns_name = deps.delimiter_ns or "image_viewer.delimiters"
	self.ns = vim.api.nvim_create_namespace(ns_name)
	self.body_ns = vim.api.nvim_create_namespace(ns_name .. ".body")
	self.cropper = deps.cropper or Cropper
	self.viewport = deps.viewport or Viewport
	self.buffers = {}
	return self
end

function M:_get_or_init(buf)
	local state = self.buffers[buf]
	if not state then
		state = {
			blocks = {},
			windows = {},
		}
		self.buffers[buf] = state
	end
	return state
end

function M:_default_height_ratio()
	if type(self.deps.get_options) == "function" then
		local opts = self.deps.get_options()
		if type(opts) == "table" and type(opts.max_height_ratio) == "number" then
			return opts.max_height_ratio
		end
	end
	return 0.75
end

function M:bounds(buf, max_height_ratio)
	return compute_bounds(buf, max_height_ratio or self:_default_height_ratio())
end

function M:target_pixel_width(buf, backend)
	local cols = self:bounds(buf)
	local resolved = backend or (type(self.deps.get_backend) == "function" and self.deps.get_backend() or nil)
	local terminal = type(resolved) == "table" and resolved.terminal or nil
	local cell_w = self.cropper.terminal_cell_size(terminal)
	-- Account for 2x HiDPI terminals when TIOCGWINSZ falls back to default 9px cell width.
	local effective_cell_w = cell_w <= 10 and (cell_w * 2) or cell_w
	return math.max(1, math.floor(cols * effective_cell_w + 0.5))
end

function M:_remove_entry(buf, state, id)
	local entry = state.blocks[id]
	if not entry then
		return
	end
	state.blocks[id] = nil
	close_placement(entry.placement)
	if vim.api.nvim_buf_is_valid(buf) then
		for _, mark_id in ipairs(entry.delimiter_marks or {}) do
			pcall(vim.api.nvim_buf_del_extmark, buf, self.ns, mark_id)
		end
		if entry.body_mark then
			pcall(vim.api.nvim_buf_del_extmark, buf, self.body_ns, entry.body_mark)
		end
	end
	if next(state.blocks) == nil then
		restore_conceal(state)
	end
end

function M:mount_block(buf, spec)
	assert(type(spec) == "table", "InlineCanvas.mount_block requires a spec table")
	local state = self:_get_or_init(buf)
	local id = spec.id or (spec.first .. ":" .. spec.last)
	local width, height = self:bounds(buf, spec.max_height_ratio)
	local wrap_collapsed = has_conceal_lines() and needs_wrap_collapse(buf, spec.lines, spec.first, spec.last)
	local existing = state.blocks[id]

	if
		existing
		and existing.png_path == spec.png_path
		and existing.first == spec.first
		and existing.last == spec.last
		and existing.width == width
		and existing.height == height
		and existing.wrap_collapsed == wrap_collapsed
	then
		apply_conceal(buf, state)
		return existing.placement
	end

	self:_remove_entry(buf, state, id)
	apply_conceal(buf, state)

	local delimiter_marks = {}
	for _, row in ipairs({ spec.first, spec.last }) do
		delimiter_marks[#delimiter_marks + 1] = conceal_delimiter(buf, self.ns, row, spec.lines and spec.lines[row])
	end

	local anchor_row = spec.first + 1
	local range
	local body_mark = nil
	if wrap_collapsed then
		-- Restrict Snacks range to a single anchor row and conceal remaining body rows to avoid blank trailing lines.
		range = { anchor_row, 0, anchor_row, #(spec.lines[anchor_row] or "") }
		body_mark = vim.api.nvim_buf_set_extmark(buf, self.body_ns, anchor_row, 0, {
			end_row = spec.last - 2,
			conceal_lines = "",
		})
	else
		range = { anchor_row, 0, spec.last - 1, #(spec.lines and spec.lines[spec.last - 1] or "") }
	end

	local backend = spec.backend or (type(self.deps.get_backend) == "function" and self.deps.get_backend() or nil)
	assert(backend and backend.placement and backend.placement.new, "InlineCanvas requires a Snacks placement backend")

	local fitted = nil
	local img_w, img_h = self.cropper.read_png_dimensions(spec.png_path)
	if img_w and img_h then
		local cell_w, cell_h = self.cropper.terminal_cell_size(backend.terminal)
		fitted = self.viewport.fit_inline(img_w, img_h, width, height, cell_w, cell_h)
	end

	local placement = backend.placement.new(buf, spec.png_path, {
		pos = { anchor_row, 0 },
		range = range,
		inline = true,
		conceal = true,
		type = spec.type or "chart",
		width = fitted and fitted.cols or nil,
		height = fitted and fitted.rows or nil,
		max_width = width,
		max_height = height,
	})
	-- Bypass Snacks.image.util.fit()'s refusal to upscale below raw pixel/cell width so inline diagrams
	-- genuinely fill the usable buffer width up to max_height_ratio on Retina displays.
	if fitted and type(placement.state) == "function" then
		local orig_state = placement.state
		placement.state = function(p)
			local st = orig_state(p)
			if st and st.loc then
				st.loc.width = fitted.cols
				st.loc.height = fitted.rows
			end
			return st
		end
	end

	state.blocks[id] = {
		first = spec.first,
		last = spec.last,
		png_path = spec.png_path,
		width = width,
		height = height,
		wrap_collapsed = wrap_collapsed,
		delimiter_marks = delimiter_marks,
		body_mark = body_mark,
		placement = placement,
	}
	return placement
end

function M:remove_block(buf, id)
	local state = self.buffers[buf]
	if state then
		self:_remove_entry(buf, state, id)
	end
end

function M:sync_blocks(buf, keep_ids)
	local state = self.buffers[buf]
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
		self:_remove_entry(buf, state, id)
	end
end

function M:has_images(buf)
	local state = self.buffers[buf]
	return state ~= nil and next(state.blocks) ~= nil
end

function M:unmount(buf)
	local state = self.buffers[buf]
	if not state then
		return
	end
	self.buffers[buf] = nil
	local ids = {}
	for id in pairs(state.blocks) do
		ids[#ids + 1] = id
	end
	for _, id in ipairs(ids) do
		self:_remove_entry(buf, state, id)
	end
	restore_conceal(state)
	if vim.api.nvim_buf_is_valid(buf) then
		vim.api.nvim_buf_clear_namespace(buf, self.ns, 0, -1)
		vim.api.nvim_buf_clear_namespace(buf, self.body_ns, 0, -1)
	end
end

function M:unmount_all()
	local bufs = {}
	for buf in pairs(self.buffers) do
		bufs[#bufs + 1] = buf
	end
	for _, buf in ipairs(bufs) do
		self:unmount(buf)
	end
end

return M
