-- Configuration defaults, validation, and directory exclusion constants.
local M = {}

M.EXCLUDED_DIRS = {
	[".git"] = true,
	node_modules = true,
	target = true,
	[".cache"] = true,
}

M.defaults = {
	command = "mmdc",
	auto_render = true,
	snacks = true,
	inline_mermaid = true,
	theme = "default",
	scale = 2,
	max_png_rgba = 12 * 1024 * 1024,
	max_png_dimension = 2400,
	inline_max_png_rgba = 8 * 1024 * 1024,
	inline_max_png_dimension = 2400,
	inline_max_height_ratio = 0.75,
	viewer_max_png_rgba = 24 * 1024 * 1024,
	viewer_max_png_dimension = 3600,
	viewer_max_zoom = 8,
	viewer_crop_backend = "auto",
	viewer_keymap = "<leader>mv",
	max_concurrency = 3,
	timeout = 120000,
}

function M.merge(current, opts)
	local base = current or vim.deepcopy(M.defaults)
	local updated = vim.tbl_extend("force", base, opts or {})
	assert(updated.theme == "default" or updated.theme == "nvim", 'theme must be "default" or "nvim"')
	assert(
		type(updated.max_concurrency) == "number" and updated.max_concurrency >= 1,
		"max_concurrency must be a positive number"
	)
	assert(
		type(updated.inline_max_height_ratio) == "number"
			and updated.inline_max_height_ratio > 0
			and updated.inline_max_height_ratio <= 1,
		"inline_max_height_ratio must be a number in (0, 1]"
	)
	assert(
		type(updated.viewer_max_zoom) == "number" and updated.viewer_max_zoom >= 1,
		"viewer_max_zoom must be a number >= 1"
	)
	assert(
		updated.viewer_crop_backend == "auto"
			or updated.viewer_crop_backend == "kitty"
			or updated.viewer_crop_backend == "magick",
		'viewer_crop_backend must be "auto", "kitty", or "magick"'
	)
	assert(
		updated.viewer_keymap == false or (type(updated.viewer_keymap) == "string" and updated.viewer_keymap ~= ""),
		"viewer_keymap must be a non-empty string or false"
	)
	return updated
end

return M
