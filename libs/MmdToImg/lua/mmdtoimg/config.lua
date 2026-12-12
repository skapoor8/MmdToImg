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
	timeout = 120000,
}

function M.merge(current, opts)
	local base = current or vim.deepcopy(M.defaults)
	local updated = vim.tbl_extend("force", base, opts or {})
	assert(updated.theme == "default" or updated.theme == "nvim", 'theme must be "default" or "nvim"')
	return updated
end

return M
