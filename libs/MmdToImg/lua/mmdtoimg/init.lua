-- Public plugin entry point for MmdToImg: wiring, ImageViewer composition, user commands, and autocmds.
local ImageViewer = require("image_viewer")
local Config = require("mmdtoimg.config")
local Fence = require("mmdtoimg.utils.fence")
local Mmdc = require("mmdtoimg.utils.mmdc")
local Outputs = require("mmdtoimg.utils.outputs")
local Png = require("mmdtoimg.utils.png")
local Resolver = require("mmdtoimg.utils.resolver")
local Svg = require("mmdtoimg.utils.svg")
local Target = require("mmdtoimg.utils.target")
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

local snacks_service
local inline_preview

local viewer = ImageViewer.new({
	delimiter_ns = "mmdtoimg.fences",
	get_backend = function()
		return snacks_service:image()
	end,
	get_win = function()
		local snacks = package.loaded["snacks"]
		return snacks and snacks.win or nil
	end,
	get_options = function()
		return {
			max_height_ratio = options.inline_max_height_ratio,
			max_zoom = options.viewer_max_zoom,
			crop_backend = options.viewer_crop_backend,
			cache_dir = vim.fn.stdpath("cache") .. "/mmdtoimg/viewer",
		}
	end,
})

local inline_view = InlineView.new({
	inline_canvas = viewer.inline,
})

inline_preview = InlinePreview.new({
	view = inline_view,
	viewer = viewer,
	on_view = function()
		M.view()
	end,
})

snacks_service = SnacksService.new({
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
M.viewer = viewer
M.utils = {
	fence = Fence,
	mmdc = Mmdc,
	outputs = Outputs,
	png = Png,
	resolver = Resolver,
	svg = Svg,
	target = Target,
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

local VIEWER_CACHE_MAX_PNGS = 30

local function build_viewer_hires_loader(resolved, snapshot, theme)
	if resolved.kind ~= "fence" and not resolved.mmd_path then
		return nil
	end
	local content
	if resolved.kind == "fence" then
		content = resolved.block.content
	else
		local ok_read, lines = pcall(vim.fn.readfile, resolved.mmd_path)
		if not ok_read then
			return nil
		end
		content = table.concat(lines, "\n")
	end

	local viewer_snapshot = vim.deepcopy(snapshot)
	viewer_snapshot.max_png_rgba = options.viewer_max_png_rgba or Config.defaults.viewer_max_png_rgba
	viewer_snapshot.max_png_dimension = options.viewer_max_png_dimension or Config.defaults.viewer_max_png_dimension
	viewer_snapshot.target_pixel_width = viewer_snapshot.max_png_dimension

	local dir = vim.fn.stdpath("cache") .. "/mmdtoimg/viewer"
	local key = Theme.key(content, viewer_snapshot)
	local base = dir .. "/" .. key
	local hires_png = base .. "." .. theme .. ".png"

	return function(on_ready)
		if Png.valid_png(hires_png) then
			vim.schedule(function()
				on_ready(nil, hires_png)
			end)
			return
		end
		vim.fn.mkdir(dir, "p")
		local mmd_file = base .. ".mmd"
		if vim.fn.filereadable(mmd_file) == 0 then
			vim.fn.writefile(vim.split(content, "\n"), mmd_file)
		end
		M.render(mmd_file, function(err)
			if err then
				on_ready(Fence.format_error(err), nil)
				return
			end
			Outputs.prune_cache(dir, VIEWER_CACHE_MAX_PNGS)
			on_ready(nil, hires_png)
		end, viewer_snapshot, { variant = theme, priority = true })
	end
end

function M.view(target_arg)
	if not options.snacks then
		vim.notify("MmdToImg: Snacks image integration is disabled", vim.log.levels.WARN)
		return nil
	end
	if not snacks_service:image() then
		M.attach_snacks()
	end
	if not snacks_service:image() then
		vim.notify("MmdToImg: Snacks image backend is unavailable", vim.log.levels.WARN)
		return nil
	end

	local buf = vim.api.nvim_get_current_buf()
	local cursor = vim.api.nvim_win_get_cursor(0)
	local resolved, reason = Target.resolve(buf, cursor[1], cursor[2], target_arg, {
		resolve = M.resolve,
		inline_png_path = function(block)
			return inline_preview:inline_png_path(buf, block)
		end,
	})
	if not resolved then
		vim.notify("MmdToImg: " .. tostring(reason), vim.log.levels.WARN)
		return nil
	end

	local ok, snapshot = pcall(M.settings)
	if not ok then
		vim.notify("MmdToImg: " .. tostring(snapshot), vim.log.levels.ERROR)
		return nil
	end
	local theme = vim.o.background
	local bg_hex = snapshot.themes and snapshot.themes[theme] and snapshot.themes[theme].background or nil
	local load_hires = build_viewer_hires_loader(resolved, snapshot, theme)

	return viewer:open_modal({
		label = resolved.label,
		png_path = resolved.png_path,
		bg_hex = bg_hex,
		load_hires = load_hires,
	})
end

function M.setup(opts)
	options = Config.merge(options, opts)
	if not options.snacks then
		inline_preview:stop()
		viewer:close_modal()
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
	vim.api.nvim_create_user_command("MmdToImgView", function(args)
		M.view(args.args ~= "" and args.args or nil)
	end, { nargs = "?", complete = "file", force = true })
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
