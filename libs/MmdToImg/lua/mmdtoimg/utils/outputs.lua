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

return M
