-- Pure Mermaid CLI (mmdc) argument builder and SVG viewBox scale helper.
local png = require("mmdtoimg.utils.png")

local M = {}

function M.build_args(settings, temp, theme, ext, scale)
	local args = {
		settings.command,
		"-i",
		temp .. "/source.mmd",
		"-o",
		temp .. "/" .. theme .. "." .. ext,
		"-c",
		temp .. "/" .. theme .. ".json",
		"-b",
		settings.themes[theme].background,
	}
	if settings.puppeteer then
		vim.list_extend(args, { "-p", temp .. "/puppeteer.json" })
	end
	if ext == "png" then
		vim.list_extend(args, { "-s", tostring(scale) })
	end
	return args
end

function M.scale_from_svg(svg_text, settings)
	local viewbox = svg_text and svg_text:match('viewBox="([^"]+)"') or nil
	local dims = viewbox and vim.split(viewbox, "%s+", { trimempty = true }) or {}
	return png.scale(
		tonumber(dims[3]),
		tonumber(dims[4]),
		settings.scale,
		settings.max_png_rgba,
		settings.max_png_dimension,
		settings.target_pixel_width
	)
end

return M
