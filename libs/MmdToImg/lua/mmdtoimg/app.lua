-- Application lifecycle orchestrator: options state, service wiring, commands, and autocmds.
local config = require("mmdtoimg.models.config")
local theme_service = require("mmdtoimg.services.theme_service")
local resolver_service = require("mmdtoimg.services.resolver_service")
local RenderService = require("mmdtoimg.services.render_service")
local SnacksService = require("mmdtoimg.services.snacks_service")
local inline_preview = require("mmdtoimg.features.inline_preview")

local plugin_dir = vim.fs.dirname(vim.fs.dirname(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2))))

local App = {}

local options = config.defaults()
local facade = nil
local render_service = nil
local snacks_service = nil

local function ensure_services()
	if not snacks_service then
		snacks_service = SnacksService.new({
			get_options = function()
				return options
			end,
			resolve = function(file, src)
				return (facade and facade.resolve or resolver_service.resolve)(file, src)
			end,
			setup_inline = function(image)
				inline_preview.setup(facade or App, options, plugin_dir, image)
			end,
		})
	end
	if not render_service then
		render_service = RenderService.new({
			get_settings = function()
				return App.settings()
			end,
			on_rendered = function()
				App.refresh()
			end,
		})
	end
end

function App.bind(public_facade)
	facade = public_facade
	ensure_services()
end

function App.settings()
	return theme_service.snapshot(options, plugin_dir)
end

function App.resolve(file, src)
	return resolver_service.resolve(file, src)
end

function App.refresh()
	ensure_services()
	snacks_service:refresh()
end

function App.attach_snacks()
	ensure_services()
	snacks_service:attach()
end

function App.render(path, callback, settings)
	ensure_services()
	render_service:render(path, callback, settings)
end

function App.render_all(dir, callback)
	ensure_services()
	render_service:render_all(dir, callback)
end

function App.setup(opts)
	ensure_services()
	options = config.merge(options, opts)
	if not options.snacks then
		inline_preview.stop()
	end
	local target = facade or App
	vim.api.nvim_create_user_command("MmdToImg", function(args)
		target.render(args.args ~= "" and args.args or nil)
	end, { nargs = "?", complete = "file", force = true })
	vim.api.nvim_create_user_command("MmdToImgAll", function(args)
		target.render_all(args.args ~= "" and args.args or nil, function(err, count)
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
				target.render(ev.file)
			end,
		})
	end
	vim.api.nvim_create_autocmd({ "FocusGained", "BufEnter", "ColorScheme", "VimEnter" }, {
		group = group,
		callback = function()
			target.attach_snacks()
			target.refresh()
		end,
	})
	vim.api.nvim_create_autocmd("User", {
		group = group,
		pattern = { "LazyLoad", "VeryLazy" },
		callback = function()
			target.attach_snacks()
		end,
	})
	target.attach_snacks()
	vim.api.nvim_create_autocmd("OptionSet", {
		group = group,
		pattern = "background",
		callback = function()
			vim.schedule(function()
				target.refresh()
			end)
		end,
	})
end

return App
