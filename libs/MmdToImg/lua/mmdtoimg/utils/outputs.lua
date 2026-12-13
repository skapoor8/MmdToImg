-- Atomic staging, backup, publication, and rollback for rendered diagram outputs.
local png = require("mmdtoimg.utils.png")
local uv = vim.uv

local M = {}

-- Atomically stage, validate, and publish a single PNG output without leaving partial files.
function M.publish_png(source, destination)
	local valid, reason = png.valid_png(source)
	assert(valid, reason)
	local token = vim.fn.sha256(vim.fn.tempname()):sub(1, 16)
	local staged = destination .. ".mmdtoimg-" .. token
	local ok, err = pcall(function()
		assert(uv.fs_copyfile(source, staged))
		assert(uv.fs_rename(staged, destination))
	end)
	if not ok then
		uv.fs_unlink(staged)
		error(tostring(err))
	end
end

-- Stage and back up the complete output set before replacing any destination.
function M.publish(temp, base)
	for _, name in ipairs({ "light.png", "dark.png" }) do
		local valid, reason = png.valid_png(temp .. "/" .. name)
		assert(valid, reason)
	end
	local outputs = {}
	local token = vim.fn.sha256(vim.fn.tempname()):sub(1, 16)
	local ok, err = pcall(function()
		for _, output in ipairs({
			{ "light.png", ".light.png" },
			{ "dark.png", ".dark.png" },
			{ "combined.svg", ".svg" },
		}) do
			local destination = base .. output[2]
			local entry = {
				destination = destination,
				staged = destination .. ".mmdtoimg-" .. token,
				backup = destination .. ".mmdtoimg-backup-" .. token,
			}
			outputs[#outputs + 1] = entry
			assert(uv.fs_copyfile(temp .. "/" .. output[1], entry.staged))
			local stat, stat_err, code = uv.fs_stat(destination)
			assert(stat or code == "ENOENT", stat_err)
			if stat then
				assert(stat.type == "file", "Output is not a file: " .. destination)
				assert(uv.fs_copyfile(destination, entry.backup))
				entry.existed = true
			end
		end
		for _, entry in ipairs(outputs) do
			assert(uv.fs_rename(entry.staged, entry.destination))
			entry.published = true
		end
	end)
	local recovery = {}
	for _, entry in ipairs(outputs) do
		if not ok and entry.published then
			local restored, restore_err
			if entry.existed then
				restored, restore_err = uv.fs_rename(entry.backup, entry.destination)
			else
				restored, restore_err = uv.fs_unlink(entry.destination)
			end
			if not restored then
				recovery[#recovery + 1] = tostring(restore_err) .. "; backup retained at " .. entry.backup
				entry.keep_backup = true
			end
		end
		uv.fs_unlink(entry.staged)
		if not entry.keep_backup then
			uv.fs_unlink(entry.backup)
		end
	end
	if not ok then
		error(tostring(err) .. (#recovery > 0 and "\n" .. table.concat(recovery, "\n") or ""))
	end
end

-- Keep a cache directory bounded to the newest `max_pngs` rendered PNGs and clean stale .mmd sources.
function M.prune_cache(dir, max_pngs)
	if type(dir) ~= "string" or dir == "" or type(max_pngs) ~= "number" or max_pngs < 1 then
		return 0
	end
	local handle = uv.fs_scandir(dir)
	if not handle then
		return 0
	end
	local pngs = {}
	while true do
		local name, kind = uv.fs_scandir_next(handle)
		if not name then
			break
		end
		if kind == "file" and name:match("%.png$") then
			local full = dir .. "/" .. name
			local st = uv.fs_stat(full)
			pngs[#pngs + 1] = {
				path = full,
				base = full:gsub("%.[^%.]+%.png$", ""),
				mtime = st and st.mtime and (st.mtime.sec * 1e9 + (st.mtime.nsec or 0)) or 0,
			}
		end
	end
	if #pngs <= max_pngs then
		return 0
	end
	table.sort(pngs, function(a, b)
		return a.mtime > b.mtime
	end)
	local kept_bases = {}
	for i = 1, max_pngs do
		kept_bases[pngs[i].base] = true
	end
	local removed = 0
	for i = max_pngs + 1, #pngs do
		pcall(vim.fn.delete, pngs[i].path)
		removed = removed + 1
		if not kept_bases[pngs[i].base] then
			pcall(vim.fn.delete, pngs[i].base .. ".mmd")
		end
	end
	return removed
end

return M
