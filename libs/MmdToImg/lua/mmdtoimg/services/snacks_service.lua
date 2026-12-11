-- Optional Snacks.nvim image integration, resolver wrapping, and targeted refresh.
local SnacksService = {}
SnacksService.__index = SnacksService

function SnacksService.new(deps)
	local self = setmetatable({}, SnacksService)
	self._deps = deps or {}
	self._resolver = nil
	return self
end

function SnacksService:refresh()
	for _, buf in ipairs(vim.api.nvim_list_bufs()) do
		if
			vim.api.nvim_buf_is_loaded(buf)
			and vim.bo[buf].filetype == "markdown"
			and vim.b[buf].snacks_image_attached
		then
			-- Refresh only Snacks' image observer, never scroll animations or other plugins.
			local group = "snacks.image.inline." .. buf
			if vim.fn.exists("#" .. group .. "#WinScrolled") == 1 then
				vim.api.nvim_exec_autocmds("WinScrolled", { group = group, buffer = buf, modeline = false })
			end
		end
	end
end

-- Attach after Snacks loads without requiring it for users who do not install it.
function SnacksService:attach()
	local options = self._deps.get_options()
	local snacks = self._deps.get_snacks and self._deps.get_snacks() or nil
	if not self._deps.get_snacks then
		snacks = package.loaded["snacks"]
	end
	if not options.snacks or not snacks or not snacks.did_setup then
		return
	end
	snacks.config.image.enabled = true
	local image = snacks.image
	image.config.enabled = true
	image.config.doc.enabled = true
	if self._deps.setup_inline then
		self._deps.setup_inline(image)
	end
	if image.config.resolve ~= self._resolver or not self._resolver then
		local previous = image.config.resolve
		self._resolver = function(file, src)
			local resolved = previous and previous(file, src) or nil
			return self._deps.resolve(file, resolved or src) or resolved
		end
		image.config.resolve = self._resolver
		snacks.config.image.resolve = self._resolver
	end
	image.setup()
	for _, buf in ipairs(vim.api.nvim_list_bufs()) do
		if vim.api.nvim_buf_is_loaded(buf) and vim.bo[buf].filetype == "markdown" then
			image.doc.attach(buf)
		end
	end
end

return SnacksService
