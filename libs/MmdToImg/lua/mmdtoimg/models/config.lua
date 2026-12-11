-- Pure configuration defaults, validation, and PNG scale clamping math.
local M = {}

M.EXCLUDED_DIRS = {
	[".git"] = true,
	node_modules = true,
	target = true,
	[".cache"] = true,
}

function M.defaults()
	return {
		command = "mmdc",
		auto_render = true,
		snacks = true,
		inline_mermaid = true,
		theme = "default",
		scale = 2,
		max_png_rgba = 12 * 1024 * 1024,
		max_png_dimension = 2400,
		timeout = 120000,
	}
end

function M.merge(current, opts)
	local updated = vim.tbl_extend("force", current or M.defaults(), opts or {})
	assert(updated.theme == "default" or updated.theme == "nvim", 'theme must be "default" or "nvim"')
	return updated
end

-- Clamp PNG scale for tall/wide diagrams so decoded RGBA fits terminal image limits.
function M.png_scale(width, height, scale, max_rgba, max_dim)
	local effective = scale or 2
	if not width or not height or width <= 0 or height <= 0 then
		return effective
	end
	local base_w = math.min(width, 800)
	local base_h = height * (base_w / width)
	if max_dim and max_dim > 0 then
		local max_side = math.max(base_w, base_h)
		if max_side * effective > max_dim then
			effective = math.min(effective, max_dim / max_side)
		end
	end
	if max_rgba and max_rgba > 0 then
		local base_rgba = base_w * base_h * 4
		if base_rgba * effective * effective > max_rgba then
			effective = math.min(effective, math.sqrt(max_rgba / base_rgba))
		end
	end
	return math.max(0.5, math.floor(effective * 100) / 100)
end

return M
