-- Shared test fixtures and cleanup helpers for headless Lua BDD specs.
local M = {}

M.MINIMAL_PNG = "\137PNG\r\n\26\n\0\0\0\13IHDR\0\0\0\2\0\0\0\3"
M.TINY_PNG = "\137PNG\r\n\26\n\0\0\0\13IHDR\0\0\0\1\0\0\0\1"

function M.make_png(width, height)
	local function u32be(n)
		local b1 = math.floor(n / 16777216) % 256
		local b2 = math.floor(n / 65536) % 256
		local b3 = math.floor(n / 256) % 256
		local b4 = n % 256
		return string.char(b1, b2, b3, b4)
	end
	return "\137PNG\r\n\26\n\0\0\0\13IHDR" .. u32be(width) .. u32be(height)
end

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
		requests = {},
		active = 0,
		active_by_row = {},
		closed = 0,
		sent_count = 0,
		setups = 0,
		matches = opts.matches or {},
	}
	local next_img_id = 100
	local cell_w = opts.cell_width or 9
	local cell_h = opts.cell_height or 18
	local placeholders = opts.placeholders ~= false
	local backend = {
		config = { enabled = false, doc = { enabled = false }, resolve = opts.resolve },
		setup = function()
			state.setups = state.setups + 1
		end,
		terminal = {
			size = function()
				return {
					cell_width = cell_w,
					cell_height = cell_h,
					columns = vim.o.columns,
					rows = vim.o.lines,
					width = vim.o.columns * cell_w,
					height = vim.o.lines * cell_h,
				}
			end,
			env = function()
				return {
					name = placeholders and "ghostty" or "wezterm",
					supported = true,
					placeholders = placeholders,
				}
			end,
			request = function(req)
				state.requests[#state.requests + 1] = vim.deepcopy(req)
			end,
		},
		image = {
			new = function(src)
				local img = state.images[src]
				if not img then
					next_img_id = next_img_id + 1
					img = { id = next_img_id, src = src, sent = false, placements = {} }
					function img:send()
						if not self.sent then
							self.sent = true
							state.sent_count = state.sent_count + 1
							state.requests[#state.requests + 1] = { t = "f", i = self.id, src = self.src }
						end
					end
					state.images[src] = img
				end
				if not img.sent then
					img:send()
				end
				return img
			end,
		},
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
					next_img_id = next_img_id + 1
					img = { id = next_img_id, src = src, sent = false, placements = {} }
					function img:send()
						if not self.sent then
							self.sent = true
							state.sent_count = state.sent_count + 1
						end
					end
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
