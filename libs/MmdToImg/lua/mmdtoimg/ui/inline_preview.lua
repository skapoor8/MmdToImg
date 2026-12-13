-- Inline Markdown Mermaid preview UI component composing InlineView and ScrollGuard.
local Component = require("mmdtoimg.ui.component")
local InlineView = require("mmdtoimg.ui.inline_view")
local ScrollGuard = require("mmdtoimg.ui.scroll_guard")
local fence = require("mmdtoimg.utils.fence")
local png = require("mmdtoimg.utils.png")
local theme_util = require("mmdtoimg.utils.theme")

local function read_settings(self)
	local s = self.state
	return s.plugin.settings and s.plugin.settings() or theme_util.snapshot(s.options, s.plugin_dir)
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

local function owns_match(self, buf, match)
	local options = self.state.options
	if
		not options
		or not options.inline_mermaid
		or not options.snacks
		or not vim.api.nvim_buf_is_valid(buf)
		or not vim.api.nvim_buf_is_loaded(buf)
		or vim.bo[buf].filetype ~= "markdown"
		or match.lang ~= "mermaid"
		or match.type ~= "chart"
		or not match.range
	then
		return false
	end
	for _, block in ipairs(fence.blocks(vim.api.nvim_buf_get_lines(buf, 0, -1, false))) do
		if block.last > block.first + 1 and match.range[1] >= block.first and match.range[3] <= block.last then
			return true
		end
	end
	return false
end

local function schedule_render_all(self)
	self.state.generation = self.state.generation + 1
	local current = self.state.generation
	vim.defer_fn(function()
		if not self.state.enabled or current ~= self.state.generation then
			return
		end
		for _, buf in ipairs(vim.api.nvim_list_bufs()) do
			self:render(buf)
		end
	end, 150)
end

local InlinePreview = Component.define({
	name = "InlinePreview",
	initial_state = function(deps)
		return {
			enabled = false,
			attached = false,
			generation = 0,
			plugin = nil,
			options = nil,
			plugin_dir = nil,
			image = nil,
			original_find = nil,
			wrapped_find = nil,
			rendering = {},
			render_errors = {},
			view = deps.view or InlineView.new(),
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
		local ok, snapshot = pcall(read_settings, self)
		if not ok then
			vim.notify("MmdToImg: " .. tostring(snapshot), vim.log.levels.ERROR)
			return
		end
		local width, height = s.view:bounds(buf)
		local signature =
			vim.inspect({ tick, wins, width, height, visible_source, vim.o.background, self:key("", snapshot) })
		-- Keep extmarks and virtual rows stable while scrolling or revisiting a buffer.
		if previous and previous.signature == signature then
			return
		end
		self:unmount(buf)
		local buf_state = self:mount(buf)
		buf_state.blocks = blocks
		buf_state.editing = visible_source
		buf_state.tick = tick
		buf_state.signature = signature
		for index, block in ipairs(blocks) do
			if block.last > block.first + 1 then
				local key = self:key(block.content, snapshot)
				local dir = vim.fn.stdpath("cache") .. "/mmdtoimg/inline"
				vim.fn.mkdir(dir, "p")
				local base = dir .. "/" .. key
				local theme = vim.o.background
				local function display(err)
					if err then
						local formatted = type(err) == "table" and err or fence.format_error(err)
						s.render_errors[key] = formatted
						if
							self:get_state(buf) ~= buf_state
							or not vim.api.nvim_buf_is_valid(buf)
							or buf_state.editing[index]
						then
							return
						end
						if tick ~= vim.api.nvim_buf_get_changedtick(buf) or theme ~= vim.o.background then
							return
						end
						s.view:render(buf, { kind = "error", block = block, error_lines = formatted })
						return
					end
					s.render_errors[key] = nil
					if
						self:get_state(buf) ~= buf_state
						or not vim.api.nvim_buf_is_valid(buf)
						or buf_state.editing[index]
					then
						return
					end
					if tick ~= vim.api.nvim_buf_get_changedtick(buf) or theme ~= vim.o.background then
						return
					end
					s.scroll_guard:mount(buf)
					s.view:render(buf, {
						kind = "image",
						block = block,
						lines = lines,
						png_path = base .. "." .. theme .. ".png",
						backend = s.image,
					})
				end
				if png.valid_png(base .. ".light.png") and png.valid_png(base .. ".dark.png") then
					display()
				elseif s.render_errors[key] then
					display(s.render_errors[key])
				else
					if vim.fn.filereadable(base .. ".mmd") == 0 then
						vim.fn.writefile(vim.split(block.content, "\n"), base .. ".mmd")
					end
					if s.rendering[base] then
						s.rendering[base][#s.rendering[base] + 1] = display
					else
						s.rendering[base] = { display }
						s.plugin.render(base .. ".mmd", function(err)
							local callbacks = s.rendering[base] or {}
							s.rendering[base] = nil
							for _, callback in ipairs(callbacks) do
								callback(err)
							end
						end, snapshot)
					end
				end
			end
		end
	end,
	unmount = function(self, buf)
		self.state.scroll_guard:unmount(buf)
		self.state.view:unmount(buf)
	end,
	methods = {
		key = function(self, content, snapshot)
			return theme_util.key(content, snapshot or read_settings(self))
		end,

		bounds = function(self, buf)
			return self.state.view:bounds(buf)
		end,

		visibility = function(self, buf)
			local buf_state = self:get_state(buf)
			if
				buf_state
				and buf_state.blocks
				and not vim.deep_equal(compute_editing(self, buf, buf_state.blocks), buf_state.editing)
			then
				-- Remove placements entirely when editing, including any concealed lines.
				self:render(buf)
			end
		end,

		stop = function(self)
			local s = self.state
			s.enabled = false
			s.attached = false
			s.generation = s.generation + 1
			s.render_errors = {}
			pcall(vim.api.nvim_del_augroup_by_name, "MmdToImgInline")
			self:unmount_all()
			if s.image and s.image.doc.find == s.wrapped_find then
				s.image.doc.find = s.original_find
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
				"WinResized",
				"ColorScheme",
			}, {
				group = group,
				callback = function()
					schedule_render_all(self)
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
