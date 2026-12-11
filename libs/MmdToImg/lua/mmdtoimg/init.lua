-- Public plugin entry point for MmdToImg.
local app = require("mmdtoimg.app")
local config = require("mmdtoimg.models.config")

local M = {}

M.png_scale = config.png_scale

function M.settings()
	return app.settings()
end

function M.refresh()
	return app.refresh()
end

function M.resolve(file, src)
	return app.resolve(file, src)
end

function M.attach_snacks()
	return app.attach_snacks()
end

function M.render(path, callback, settings)
	return app.render(path, callback, settings)
end

function M.render_all(dir, callback)
	return app.render_all(dir, callback)
end

function M.setup(opts)
	return app.setup(opts)
end

app.bind(M)

return M
