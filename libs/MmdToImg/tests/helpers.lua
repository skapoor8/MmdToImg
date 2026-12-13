-- Shared test fixtures and cleanup helpers for headless Lua BDD specs.
local M = {}

M.MINIMAL_PNG = "\137PNG\r\n\26\n\0\0\0\13IHDR\0\0\0\2\0\0\0\3"
M.TINY_PNG = "\137PNG\r\n\26\n\0\0\0\13IHDR\0\0\0\1\0\0\0\1"

function M.write_bytes(path, bytes)
	local fd = assert(io.open(path, "wb"))
	fd:write(bytes)
	fd:close()
end

function M.read_bytes(path)
	local fd = assert(io.open(path, "rb"))
	local data = fd:read("*a")
	fd:close()
	return data
end

function M.read_error_lines(buf)
	local ns = vim.api.nvim_get_namespaces()["mmdtoimg.errors"]
	if not ns then
		return {}
	end
	local marks = vim.api.nvim_buf_get_extmarks(buf, ns, 0, -1, { details = true })
	local lines = {}
	for _, mark in ipairs(marks) do
		for _, vl in ipairs(mark[4].virt_lines or {}) do
			local chunks = {}
			for _, chunk in ipairs(vl) do
				chunks[#chunks + 1] = chunk[1]
			end
			lines[#lines + 1] = table.concat(chunks)
		end
	end
	return lines
end

function M.fence_mark_count(buf)
	local ns = vim.api.nvim_get_namespaces()["mmdtoimg.fences"]
	if not ns then
		return 0
	end
	return #vim.api.nvim_buf_get_extmarks(buf, ns, 0, -1, {})
end

-- Create a deterministic Snacks image backend fake that models img.sent and placement lifecycles.
function M.fake_snacks_backend(opts)
	opts = opts or {}
	local state = {
		placements = {},
		images = {},
		active = 0,
		active_by_row = {},
		closed = 0,
		sent_count = 0,
		setups = 0,
		matches = opts.matches or {},
	}
	local backend = {
		config = { enabled = false, doc = { enabled = false }, resolve = opts.resolve },
		setup = function()
			state.setups = state.setups + 1
		end,
		doc = {
			attach = function() end,
			find = function(_, cb)
				cb(state.matches)
			end,
		},
		placement = {
			new = function(_, src, config)
				local img = state.images[src]
				if not img then
					img = { src = src, sent = false, placements = {} }
					state.images[src] = img
				end
				if not img.sent then
					img.sent = true
					state.sent_count = state.sent_count + 1
				end
				local row = config and config.pos and config.pos[1] or 0
				state.active = state.active + 1
				state.active_by_row[row] = (state.active_by_row[row] or 0) + 1
				local closed = false
				local placement = {
					src = src,
					opts = config,
					img = img,
				}
				img.placements[placement] = true
				placement.close = function()
					if closed then
						return
					end
					closed = true
					state.closed = state.closed + 1
					state.active = state.active - 1
					state.active_by_row[row] = state.active_by_row[row] - 1
					img.placements[placement] = nil
				end
				placement.hide = function() end
				placement.show = function() end
				state.placements[#state.placements + 1] = placement
				return placement
			end,
		},
	}
	return backend, state
end

function M.cleanup_cache_bases(bases)
	for base in pairs(bases) do
		for _, suffix in ipairs({ ".mmd", ".light.png", ".dark.png", ".svg" }) do
			vim.fn.delete(base .. suffix)
		end
	end
end

return M
