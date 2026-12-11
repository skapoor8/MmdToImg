-- Inline Markdown Mermaid preview feature: debounce, visibility policy, and render orchestration.
local fence = require("mmdtoimg.models.fence")
local png = require("mmdtoimg.models.png")
local theme_service = require("mmdtoimg.services.theme_service")
local inline_view = require("mmdtoimg.ui.inline_view")
local scroll_guard = require("mmdtoimg.features.scroll_guard")

local M = {}

local states = {}
local enabled = false
local plugin, options, plugin_dir, image
local original_find, wrapped_find
local rendering = {}
local generation = 0
local attached = false
local render_errors = {}

M.format_error = fence.format_error
M.blocks = fence.blocks
M.bounds = inline_view.bounds

local function settings()
	return plugin.settings and plugin.settings() or theme_service.snapshot(options, plugin_dir)
end

function M.key(content, snapshot)
	return theme_service.key(content, snapshot or settings())
end

local function clear(buf)
	scroll_guard.detach(buf)
	local state = states[buf]
	if state then
		inline_view.clear(buf, state)
	end
	states[buf] = nil
end

local function editing(buf, blocks)
	local hidden = {}
	local current = vim.api.nvim_get_current_buf() == buf
	local row = current and vim.api.nvim_win_get_cursor(0)[1] or -1
	local mode = vim.api.nvim_get_mode().mode
	for index, block in ipairs(blocks) do
		local policy = options.inline_source_visible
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

function M.visibility(buf)
	local state = states[buf]
	if state and not vim.deep_equal(editing(buf, state.blocks), state.editing) then
		-- Remove placements entirely when editing, including any concealed lines.
		M.update(buf)
	end
end

function M.update(buf)
	if not enabled then
		return
	end
	if not vim.api.nvim_buf_is_valid(buf) or not vim.api.nvim_buf_is_loaded(buf) then
		return
	end
	if not options.inline_mermaid or not options.snacks or vim.bo[buf].filetype ~= "markdown" then
		clear(buf)
		return
	end
	local wins = vim.fn.win_findbuf(buf)
	if #wins == 0 then
		clear(buf)
		return
	end
	local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
	local tick = vim.api.nvim_buf_get_changedtick(buf)
	local previous = states[buf]
	local blocks = previous and previous.tick == tick and previous.blocks or M.blocks(lines)
	local visible_source = editing(buf, blocks)
	local ok, snapshot = pcall(settings)
	if not ok then
		vim.notify("MmdToImg: " .. tostring(snapshot), vim.log.levels.ERROR)
		return
	end
	local width, height = M.bounds(buf)
	local signature = vim.inspect({ tick, wins, width, height, visible_source, vim.o.background, M.key("", snapshot) })
	-- Keep extmarks and virtual rows stable while scrolling or revisiting a buffer.
	if previous and previous.signature == signature then
		return
	end
	clear(buf)
	local state =
		{ placements = {}, windows = {}, blocks = blocks, editing = visible_source, tick = tick, signature = signature }
	states[buf] = state
	for index, block in ipairs(blocks) do
		if block.last > block.first + 1 then
			local key = M.key(block.content, snapshot)
			local dir = vim.fn.stdpath("cache") .. "/mmdtoimg/inline"
			vim.fn.mkdir(dir, "p")
			local base = dir .. "/" .. key
			local theme = vim.o.background
			local function display(err)
				if err then
					local formatted = type(err) == "table" and err or M.format_error(err)
					render_errors[key] = formatted
					if states[buf] ~= state or not vim.api.nvim_buf_is_valid(buf) or state.editing[index] then
						return
					end
					if tick ~= vim.api.nvim_buf_get_changedtick(buf) or theme ~= vim.o.background then
						return
					end
					inline_view.show_error(buf, block, formatted)
					return
				end
				render_errors[key] = nil
				if states[buf] ~= state or not vim.api.nvim_buf_is_valid(buf) or state.editing[index] then
					return
				end
				if tick ~= vim.api.nvim_buf_get_changedtick(buf) or theme ~= vim.o.background then
					return
				end
				scroll_guard.attach(buf)
				inline_view.show_image(buf, state, block, lines, base .. "." .. theme .. ".png", image)
			end
			if png.valid_png(base .. ".light.png") and png.valid_png(base .. ".dark.png") then
				display()
			elseif render_errors[key] then
				display(render_errors[key])
			else
				if vim.fn.filereadable(base .. ".mmd") == 0 then
					vim.fn.writefile(vim.split(block.content, "\n"), base .. ".mmd")
				end
				if rendering[base] then
					rendering[base][#rendering[base] + 1] = display
				else
					rendering[base] = { display }
					plugin.render(base .. ".mmd", function(err)
						local callbacks = rendering[base] or {}
						rendering[base] = nil
						for _, callback in ipairs(callbacks) do
							callback(err)
						end
					end, snapshot)
				end
			end
		end
	end
end

function M.stop()
	enabled = false
	attached = false
	generation = generation + 1
	render_errors = {}
	pcall(vim.api.nvim_del_augroup_by_name, "MmdToImgInline")
	for buf in pairs(states) do
		clear(buf)
	end
	if image and image.doc.find == wrapped_find then
		image.doc.find = original_find
	end
end

local function schedule_update()
	generation = generation + 1
	local current = generation
	vim.defer_fn(function()
		if not enabled or current ~= generation then
			return
		end
		for _, buf in ipairs(vim.api.nvim_list_bufs()) do
			M.update(buf)
		end
	end, 150)
end

local function owns(buf, match)
	if
		not options.inline_mermaid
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
	for _, block in ipairs(M.blocks(vim.api.nvim_buf_get_lines(buf, 0, -1, false))) do
		if block.last > block.first + 1 and match.range[1] >= block.first and match.range[3] <= block.last then
			return true
		end
	end
	return false
end

function M.setup(renderer, opts, root, backend)
	if image ~= backend then
		M.stop()
	end
	plugin, options, plugin_dir, image = renderer, opts, root, backend
	if not opts.inline_mermaid or not opts.snacks then
		M.stop()
		return
	end
	enabled = true
	-- Keep Snacks previews for blocks and document types this module cannot handle.
	if image.doc.find ~= wrapped_find then
		original_find = image.doc.find
		local previous = original_find
		wrapped_find = function(buf, callback, find_opts)
			return previous(buf, function(matches)
				callback(vim.tbl_filter(function(match)
					return not owns(buf, match)
				end, matches))
			end, find_opts)
		end
		image.doc.find = wrapped_find
	end
	if attached then
		schedule_update()
		return
	end
	attached = true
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
	}, { group = group, callback = schedule_update })
	vim.api.nvim_create_autocmd("OptionSet", { group = group, pattern = "background", callback = schedule_update })
	vim.api.nvim_create_autocmd({ "CursorMoved", "CursorMovedI", "ModeChanged" }, {
		group = group,
		callback = function()
			M.visibility(vim.api.nvim_get_current_buf())
		end,
	})
	vim.api.nvim_create_autocmd({ "BufWipeout", "BufWinLeave" }, {
		group = group,
		callback = function(ev)
			clear(ev.buf)
			schedule_update()
		end,
	})
	schedule_update()
end

return M
