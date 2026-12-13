-- Public plugin entry point for MmdToImg: wiring, user commands, and autocmds.
local Config = require("mmdtoimg.config")
local Fence = require("mmdtoimg.utils.fence")
local Mmdc = require("mmdtoimg.utils.mmdc")
local Outputs = require("mmdtoimg.utils.outputs")
local Png = require("mmdtoimg.utils.png")
local Resolver = require("mmdtoimg.utils.resolver")
local Svg = require("mmdtoimg.utils.svg")
local Theme = require("mmdtoimg.utils.theme")
local Service = require("mmdtoimg.services.service")
local RenderService = require("mmdtoimg.services.render_service")
local SnacksService = require("mmdtoimg.services.snacks_service")
local Component = require("mmdtoimg.ui.component")
local InlinePreview = require("mmdtoimg.ui.inline_preview")
local InlineView = require("mmdtoimg.ui.inline_view")
local ScrollGuard = require("mmdtoimg.ui.scroll_guard")

local plugin_dir = vim.fs.dirname(vim.fs.dirname(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2))))
local options = Config.merge(nil, nil)

local M = {}

local inline_preview = InlinePreview.new()

local snacks_service = SnacksService.new({
	get_options = function()
		return options
	end,
	resolve = function(file, src)
		return M.resolve(file, src)
	end,
	on_attached = function(image)
		inline_preview:configure(M, options, plugin_dir, image)
	end,
})

local render_service = RenderService.new({
	get_settings = function()
		return M.settings()
	end,
	get_max_concurrency = function()
		return options.max_concurrency
	end,
	on_error = function(err)
		vim.notify("MmdToImg: " .. err, vim.log.levels.ERROR)
	end,
	on_rendered = function()
		snacks_service:refresh()
	end,
})

M.defaults = Config.defaults
M.config = Config
M.utils = {
	fence = Fence,
	mmdc = Mmdc,
	outputs = Outputs,
	png = Png,
	resolver = Resolver,
	svg = Svg,
	theme = Theme,
}
M.services = {
	base = Service,
	render = render_service,
	snacks = snacks_service,
	RenderService = RenderService,
	SnacksService = SnacksService,
}
M.ui = {
	component = Component,
	inline_preview = inline_preview,
	InlinePreview = InlinePreview,
	InlineView = InlineView,
	ScrollGuard = ScrollGuard,
}

M.png_scale = Png.scale

function M.settings()
	return Theme.snapshot(options, plugin_dir)
end

function M.resolve(file, src)
	return Resolver.resolve(file, src)
end

function M.refresh()
	snacks_service:refresh()
	inline_preview:refresh()
end

function M.attach_snacks()
	snacks_service:attach()
end

function M.render(path, callback, settings, opts)
	render_service:render(path, callback, settings, opts)
end

function M.render_all(dir, callback)
	render_service:render_all(dir, callback)
end

function M.setup(opts)
	options = Config.merge(options, opts)
	if not options.snacks then
		inline_preview:stop()
	end
	vim.api.nvim_create_user_command("MmdToImg", function(args)
		M.render(args.args ~= "" and args.args or nil)
	end, { nargs = "?", complete = "file", force = true })
	vim.api.nvim_create_user_command("MmdToImgAll", function(args)
		M.render_all(args.args ~= "" and args.args or nil, function(err, count)
			if not err then
				vim.notify("MmdToImg: rendered " .. count .. " diagrams")
			end
		end)
	end, { nargs = "?", complete = "dir", force = true })
	local group = vim.api.nvim_create_augroup("MmdToImg", { clear = true })
	if options.auto_render then
		vim.api.nvim_create_autocmd("BufWritePost", {
			group = group,
			pattern = "*.mmd",
			callback = function(ev)
				M.render(ev.file)
			end,
		})
	end
	vim.api.nvim_create_autocmd({ "FocusGained", "BufEnter", "ColorScheme", "VimEnter" }, {
		group = group,
		callback = function()
			M.attach_snacks()
			M.refresh()
		end,
	})
	vim.api.nvim_create_autocmd("User", {
		group = group,
		pattern = { "LazyLoad", "VeryLazy" },
		callback = function()
			M.attach_snacks()
		end,
	})
	M.attach_snacks()
	vim.api.nvim_create_autocmd("OptionSet", {
		group = group,
		pattern = "background",
		callback = function()
			vim.schedule(function()
				M.refresh()
			end)
		end,
	})
end

return M
