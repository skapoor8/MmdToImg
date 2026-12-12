-- Stateless local SVG/PNG link resolver returning themed versioned cache symlinks.
local uv = vim.uv

local M = {}

function M.resolve(file, src)
	if src:match("^%a[%w+.-]*://") or not src:lower():match("%.[ps][nv]g$") then
		return
	end
	local path = vim.fs.normalize(src:sub(1, 1) == "/" and src or vim.fs.dirname(file) .. "/" .. src)
	local stem = path:match("^(.*)%.light%.png$") or path:match("^(.*)%.dark%.png$") or path:match("^(.*)%.svg$")
	if stem then
		local themed = stem .. "." .. vim.o.background .. ".png"
		if uv.fs_stat(themed) then
			path = themed
		end
	end
	local stat = uv.fs_stat(path)
	if not stat or stat.type ~= "file" then
		return
	end
	local cache = vim.fn.stdpath("cache") .. "/mmdtoimg"
	local version = vim.fn.sha256(path .. stat.mtime.sec .. stat.mtime.nsec .. stat.size):sub(1, 12)
	local cached = cache .. "/" .. version .. "-" .. vim.fs.basename(path)
	if not uv.fs_stat(cached) then
		vim.fn.mkdir(cache, "p")
		local ok = uv.fs_symlink(path, cached)
		if not ok then
			return path
		end
	end
	return cached
end

return M
