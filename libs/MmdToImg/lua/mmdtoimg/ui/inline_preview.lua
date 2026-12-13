-- Inline Markdown Mermaid preview UI component composing InlineView and ScrollGuard.
local config = require("mmdtoimg.config")
local Component = require("mmdtoimg.ui.component")
local InlineView = require("mmdtoimg.ui.inline_view")
local ScrollGuard = require("mmdtoimg.ui.scroll_guard")
local fence = require("mmdtoimg.utils.fence")
local outputs = require("mmdtoimg.utils.outputs")
local png = require("mmdtoimg.utils.png")
local theme_util = require("mmdtoimg.utils.theme")

local function read_settings(self, buf)
	local s = self.state
	local snapshot = s.plugin.settings and s.plugin.settings() or theme_util.snapshot(s.options, s.plugin_dir)
	-- Apply tighter RGBA/dimension limits for inline previews to avoid exhausting terminal image storage.
	local inline_snapshot = vim.deepcopy(snapshot)
	local inline_rgba = s.options.inline_max_png_rgba or config.defaults.inline_max_png_rgba
	local inline_dim = s.options.inline_max_png_dimension or config.defaults.inline_max_png_dimension
	if inline_rgba and (not inline_snapshot.max_png_rgba or inline_rgba < inline_snapshot.max_png_rgba) then
		inline_snapshot.max_png_rgba = inline_rgba
	end
	if inline_dim and (not inline_snapshot.max_png_dimension or inline_dim < inline_snapshot.max_png_dimension) then
		inline_snapshot.max_png_dimension = inline_dim
	end
	if buf and vim.api.nvim_buf_is_valid(buf) then
		local px_w = s.viewer and s.viewer:target_pixel_width(buf, s.image) or s.view:target_pixel_width(buf, s.image)
		if px_w and px_w > 800 then
			inline_snapshot.target_pixel_width = px_w
		end
	end
	return inline_snapshot
end

local function bind_viewer_keymap(self, buf, buf_state)
	local s = self.state
	local lhs = s.options and s.options.viewer_keymap
	if lhs == nil then
		lhs = config.defaults.viewer_keymap
	end
	if not lhs or lhs == false or type(s.on_view) ~= "function" then
		return
	end
	if buf_state.viewer_keymap and buf_state.viewer_keymap.lhs == lhs then
		return
	end
	if buf_state.viewer_keymap then
		local prev = buf_state.viewer_keymap
		local current = vim.api.nvim_buf_call(buf, function()
			return vim.fn.maparg(prev.lhs, "n", false, true)
		end)
		if current.callback == prev.callback then
			pcall(vim.keymap.del, "n", prev.lhs, { buffer = buf })
		end
		buf_state.viewer_keymap = nil
	end
	local existing = vim.api.nvim_buf_call(buf, function()
		return vim.fn.maparg(lhs, "n", false, true)
	end)
	if not vim.tbl_isempty(existing) then
		return
	end
	local callback = function()
		s.on_view()
	end
	vim.keymap.set("n", lhs, callback, {
		buffer = buf,
		silent = true,
		desc = "MmdToImg: open diagram in interactive viewer",
	})
	buf_state.viewer_keymap = { lhs = lhs, callback = callback }
end

local function unbind_viewer_keymap(buf, buf_state)
	if not buf_state or not buf_state.viewer_keymap or not vim.api.nvim_buf_is_valid(buf) then
		return
	end
	local saved = buf_state.viewer_keymap
	buf_state.viewer_keymap = nil
	local current = vim.api.nvim_buf_call(buf, function()
		return vim.fn.maparg(saved.lhs, "n", false, true)
	end)
	if current.callback == saved.callback then
		pcall(vim.keymap.del, "n", saved.lhs, { buffer = buf })
	end
end

local function compute_editing(self, buf, blocks)
	local hidden = {}
	local current = vim.api.nvim_get_current_buf() == buf
	local row = current and vim.api.nvim_win_get_cursor(0)[1] or -1
	local mode = vim.api.nvim_get_mode().mode
	for index, block in ipairs(blocks) do
		local policy = self.state.options.inline_source_visible
		local reveal
		if type(policy) == "function" then
			reveal = policy(buf, block.first, block.last)
		end
		if reveal == nil then
			reveal = current
				and (mode:sub(1, 1) == "i" or mode:sub(1, 1) == "R")
				and row >= block.first
				and row <= block.last
		end
		if reveal then
			hidden[index] = true
		end
	end
	return hidden
end

local function viewport_ranges(buf)
	local ranges = {}
	for _, win in ipairs(vim.fn.win_findbuf(buf)) do
		local info = vim.fn.getwininfo(win)[1]
		if info then
			local height = math.max(1, info.height or 40)
			local topline = math.max(1, info.topline or 1)
			local botline = math.max(info.botline or topline, topline + height)
			local margin = math.max(10, height)
			ranges[#ranges + 1] = {
				core_from = topline,
				core_to = botline,
				from = math.max(1, topline - margin),
				to = botline + margin,
			}
		end
	end
	return ranges
end

local function block_in_ranges(block, ranges)
	local in_window, in_core = false, false
	for _, r in ipairs(ranges) do
		if block.last >= r.from and block.first <= r.to then
			in_window = true
		end
		if block.last >= r.core_from and block.first <= r.core_to then
			in_core = true
		end
	end
	return in_window, in_core
end

local function cached_blocks(self, buf)
	local tick = vim.api.nvim_buf_get_changedtick(buf)
	local buf_state = self:get_state(buf)
	if buf_state and buf_state.tick == tick and buf_state.blocks then
		return buf_state.blocks
	end
	return fence.blocks(vim.api.nvim_buf_get_lines(buf, 0, -1, false))
end

local function owns_range(self, buf, row_start, row_end)
	local options = self.state.options
	if
		not options
		or not options.inline_mermaid
		or not options.snacks
		or not vim.api.nvim_buf_is_valid(buf)
		or not vim.api.nvim_buf_is_loaded(buf)
		or vim.bo[buf].filetype ~= "markdown"
	then
		return false
	end
	for _, block in ipairs(cached_blocks(self, buf)) do
		if block.last > block.first + 1 and row_start >= block.first and row_end <= block.last then
			return true
		end
	end
	return false
end

local function owns_match(self, buf, match)
	if match.lang ~= "mermaid" or match.type ~= "chart" or not match.range then
		return false
	end
	return owns_range(self, buf, match.range[1], match.range[3])
end

-- Intercept Snacks.image.doc._img before it writes duplicate *-content.chart.mmd files to disk.
local function owns_ctx(self, ctx)
	if type(ctx) ~= "table" or ctx.lang ~= "mermaid" then
		return false
	end
	local meta = ctx.meta or {}
	local kind = meta["image.type"]
	if not kind and meta["image.ext"] then
		kind = tostring(meta["image.ext"]):match("^(%w+)%.")
	end
	if kind ~= "chart" then
		return false
	end
	local pos = ctx.pos or ctx.src or ctx.content
	if not pos or not pos.node then
		return false
	end
	local ok, range6 = pcall(vim.treesitter.get_range, pos.node, ctx.buf, pos.meta)
	if not ok or type(range6) ~= "table" then
		return false
	end
	local row_start = range6[1] + 1
	local row_end = range6[4] + 1
	if range6[4] > 0 and range6[5] == 0 then
		row_end = row_end - 1
	end
	return owns_range(self, ctx.buf, row_start, row_end)
end

local function schedule_render_all(self, delay)
	self.state.generation = self.state.generation + 1
	local current = self.state.generation
	vim.defer_fn(function()
		if not self.state.enabled or current ~= self.state.generation then
			return
		end
		for _, buf in ipairs(vim.api.nvim_list_bufs()) do
			self:render(buf)
		end
	end, delay or 150)
end

local function schedule_viewport_render(self, buf)
	self.state.scroll_generation = self.state.scroll_generation + 1
	local current = self.state.scroll_generation
	vim.defer_fn(function()
		if not self.state.enabled or current ~= self.state.scroll_generation then
			return
		end
		if vim.api.nvim_buf_is_valid(buf) then
			self:render(buf)
		end
	end, 50)
end

local InlinePreview = Component.define({
	name = "InlinePreview",
	initial_state = function(deps)
		return {
			enabled = false,
			attached = false,
			generation = 0,
			scroll_generation = 0,
			plugin = nil,
			options = nil,
			plugin_dir = nil,
			image = nil,
			original_find = nil,
			wrapped_find = nil,
			original_img = nil,
			wrapped_img = nil,
			rendering = {},
			render_errors = {},
			viewer = deps.viewer,
			on_view = deps.on_view,
			view = deps.view or InlineView.new({ inline_canvas = deps.viewer and deps.viewer.inline or nil }),
			scroll_guard = deps.scroll_guard or ScrollGuard.new(),
		}
	end,
	render = function(self, buf)
		local s = self.state
		if not s.enabled then
			return
		end
		if not vim.api.nvim_buf_is_valid(buf) or not vim.api.nvim_buf_is_loaded(buf) then
			return
		end
		if not s.options.inline_mermaid or not s.options.snacks or vim.bo[buf].filetype ~= "markdown" then
			self:unmount(buf)
			return
		end
		local wins = vim.fn.win_findbuf(buf)
		if #wins == 0 then
			self:unmount(buf)
			return
		end
		local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
		local tick = vim.api.nvim_buf_get_changedtick(buf)
		local previous = self:get_state(buf)
		local blocks = previous and previous.tick == tick and previous.blocks or fence.blocks(lines)
		local visible_source = compute_editing(self, buf, blocks)
		local ranges = viewport_ranges(buf)
		local ok, snapshot = pcall(read_settings, self, buf)
		if not ok then
			vim.notify("MmdToImg: " .. tostring(snapshot), vim.log.levels.ERROR)
			return
		end
		local height_ratio = s.options.inline_max_height_ratio or config.defaults.inline_max_height_ratio
		local width, height = s.view:bounds(buf, height_ratio)
		local theme = vim.o.background
		local theme_sig = self:key("", snapshot)
		local signature = vim.inspect({ tick, wins, ranges, width, height, visible_source, theme, theme_sig })
		-- Keep extmarks and virtual rows stable when viewport, edits, and theme are unchanged.
		if previous and previous.signature == signature then
			return
		end

		local buf_state = previous or self:mount(buf)
		bind_viewer_keymap(self, buf, buf_state)
		buf_state.blocks = blocks
		buf_state.editing = visible_source
		buf_state.tick = tick
		buf_state.signature = signature
		buf_state.theme = theme

		-- Collect only blocks within the active viewport window and not hidden for editing.
		local targets = {}
		local keep_ids = {}
		for index, block in ipairs(blocks) do
			if block.last > block.first + 1 and not visible_source[index] then
				local in_window, in_core = block_in_ranges(block, ranges)
				if in_window then
					local block_id = block.first .. ":" .. block.last
					keep_ids[block_id] = true
					targets[#targets + 1] = {
						index = index,
						id = block_id,
						block = block,
						in_core = in_core,
					}
				end
			end
		end

		-- Unmount only blocks that moved out of the viewport or entered edit mode; keep unchanged siblings live.
		s.view:sync_blocks(buf, keep_ids)
		if not s.view:has_images(buf) then
			s.scroll_guard:unmount(buf)
		end

		-- Process visible core-viewport blocks before margin blocks.
		table.sort(targets, function(a, b)
			if a.in_core ~= b.in_core then
				return a.in_core
			end
			return a.index < b.index
		end)

		local dir = vim.fn.stdpath("cache") .. "/mmdtoimg/inline"
		for _, target in ipairs(targets) do
			local block = target.block
			local key = self:key(block.content, snapshot)
			vim.fn.mkdir(dir, "p")
			local base = dir .. "/" .. key
			local png_path = base .. "." .. theme .. ".png"
			local render_key = base .. "::" .. theme

			local function display(err)
				local current_state = self:get_state(buf)
				if not current_state or not vim.api.nvim_buf_is_valid(buf) then
					return
				end
				if err then
					local formatted = type(err) == "table" and err or fence.format_error(err)
					s.render_errors[key] = formatted
					if
						tick ~= vim.api.nvim_buf_get_changedtick(buf)
						or theme ~= vim.o.background
						or current_state.editing[target.index]
					then
						return
					end
					if not block_in_ranges(block, viewport_ranges(buf)) then
						return
					end
					s.view:render(buf, {
						kind = "error",
						id = target.id,
						block = block,
						error_lines = formatted,
					})
					return
				end
				s.render_errors[key] = nil
				if
					tick ~= vim.api.nvim_buf_get_changedtick(buf)
					or theme ~= vim.o.background
					or current_state.editing[target.index]
				then
					return
				end
				if not block_in_ranges(block, viewport_ranges(buf)) then
					return
				end
				s.scroll_guard:mount(buf)
				s.view:render(buf, {
					kind = "image",
					id = target.id,
					block = block,
					lines = lines,
					png_path = png_path,
					backend = s.image,
					max_height_ratio = height_ratio,
				})
			end

			if png.valid_png(png_path) then
				display()
			elseif s.render_errors[key] then
				display(s.render_errors[key])
			else
				if vim.fn.filereadable(base .. ".mmd") == 0 then
					vim.fn.writefile(vim.split(block.content, "\n"), base .. ".mmd")
				end
				if s.rendering[render_key] then
					s.rendering[render_key][#s.rendering[render_key] + 1] = display
				else
					s.rendering[render_key] = { display }
					s.plugin.render(base .. ".mmd", function(err)
						if not err then
							outputs.prune_cache(dir, 80)
						end
						local callbacks = s.rendering[render_key] or {}
						s.rendering[render_key] = nil
						for _, callback in ipairs(callbacks) do
							callback(err)
						end
					end, snapshot, { variant = theme, priority = target.in_core })
				end
			end
		end
	end,
	unmount = function(self, buf, buf_state)
		unbind_viewer_keymap(buf, buf_state)
		self.state.scroll_guard:unmount(buf)
		self.state.view:unmount(buf)
	end,
	methods = {
		key = function(self, content, snapshot)
			return theme_util.key(content, snapshot or read_settings(self))
		end,

		inline_png_path = function(self, buf, block)
			if not self.state.options or not block then
				return nil
			end
			local ok, snapshot = pcall(read_settings, self, buf)
			if not ok then
				return nil
			end
			local key = self:key(block.content, snapshot)
			local dir = vim.fn.stdpath("cache") .. "/mmdtoimg/inline"
			return dir .. "/" .. key .. "." .. vim.o.background .. ".png"
		end,

		bounds = function(self, buf)
			local ratio = self.state.options and self.state.options.inline_max_height_ratio or nil
			return self.state.view:bounds(buf, ratio)
		end,

		refresh = function(self)
			if not self.state.enabled then
				return
			end
			for _, buf in ipairs(vim.api.nvim_list_bufs()) do
				if vim.api.nvim_buf_is_loaded(buf) and vim.bo[buf].filetype == "markdown" then
					self:render(buf)
				end
			end
		end,

		visibility = function(self, buf)
			local buf_state = self:get_state(buf)
			if
				buf_state
				and buf_state.blocks
				and not vim.deep_equal(compute_editing(self, buf, buf_state.blocks), buf_state.editing)
			then
				-- Diff placements per block so only the edited block hides while siblings stay mounted.
				self:render(buf)
			end
		end,

		stop = function(self)
			local s = self.state
			s.enabled = false
			s.attached = false
			s.generation = s.generation + 1
			s.scroll_generation = s.scroll_generation + 1
			s.render_errors = {}
			pcall(vim.api.nvim_del_augroup_by_name, "MmdToImgInline")
			self:unmount_all()
			if s.image and s.image.doc then
				if s.image.doc.find == s.wrapped_find then
					s.image.doc.find = s.original_find
				end
				if s.wrapped_img and s.image.doc._img == s.wrapped_img then
					s.image.doc._img = s.original_img
				end
			end
		end,

		configure = function(self, renderer, opts, root, backend)
			local s = self.state
			if s.image ~= backend then
				self:stop()
			end
			s.plugin, s.options, s.plugin_dir, s.image = renderer, opts, root, backend
			if not opts.inline_mermaid or not opts.snacks then
				self:stop()
				return
			end
			s.enabled = true
			-- Bypass Snacks.image.doc._img before it writes duplicate *-content.chart.mmd files to disk.
			if type(s.image.doc._img) == "function" and s.image.doc._img ~= s.wrapped_img then
				s.original_img = s.image.doc._img
				local previous_img = s.original_img
				s.wrapped_img = function(ctx)
					if owns_ctx(self, ctx) then
						return nil
					end
					return previous_img(ctx)
				end
				s.image.doc._img = s.wrapped_img
			end
			-- Keep Snacks previews for blocks and document types this component cannot handle.
			if s.image.doc.find ~= s.wrapped_find then
				s.original_find = s.image.doc.find
				local previous = s.original_find
				s.wrapped_find = function(buf, callback, find_opts)
					return previous(buf, function(matches)
						callback(vim.tbl_filter(function(match)
							return not owns_match(self, buf, match)
						end, matches))
					end, find_opts)
				end
				s.image.doc.find = s.wrapped_find
			end
			if s.attached then
				schedule_render_all(self)
				return
			end
			s.attached = true
			local group = vim.api.nvim_create_augroup("MmdToImgInline", { clear = true })
			vim.api.nvim_create_autocmd({
				"BufEnter",
				"BufWinEnter",
				"FileType",
				"TextChanged",
				"TextChangedI",
				"BufWritePost",
				"FileChangedShellPost",
				"FocusGained",
				"WinResized",
				"ColorScheme",
			}, {
				group = group,
				callback = function()
					schedule_render_all(self)
				end,
			})
			vim.api.nvim_create_autocmd("WinScrolled", {
				group = group,
				callback = function(ev)
					if vim.api.nvim_buf_is_valid(ev.buf) and vim.bo[ev.buf].filetype == "markdown" then
						schedule_viewport_render(self, ev.buf)
					end
				end,
			})
			vim.api.nvim_create_autocmd("OptionSet", {
				group = group,
				pattern = "background",
				callback = function()
					schedule_render_all(self)
				end,
			})
			vim.api.nvim_create_autocmd({ "CursorMoved", "CursorMovedI", "ModeChanged" }, {
				group = group,
				callback = function()
					self:visibility(vim.api.nvim_get_current_buf())
				end,
			})
			vim.api.nvim_create_autocmd({ "BufWipeout", "BufWinLeave" }, {
				group = group,
				callback = function(ev)
					self:unmount(ev.buf)
					schedule_render_all(self)
				end,
			})
			schedule_render_all(self)
		end,
	},
})

return InlinePreview
