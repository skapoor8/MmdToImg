-- Fast in-memory LuaJIT FFI RGBA buffer for sub-millisecond zoom and pan cropping.
local M = {}

local ok_ffi, ffi = pcall(require, "ffi")
local bit = require("bit")

function M.available()
	return ok_ffi and ffi ~= nil
end

function M.from_bytes(raw_bytes, width, height)
	if not M.available() then
		return nil, "LuaJIT FFI is unavailable"
	end
	if type(raw_bytes) ~= "string" or width <= 0 or height <= 0 then
		return nil, "Invalid RGBA buffer input"
	end
	local expected = width * height * 4
	if #raw_bytes < expected then
		return nil, string.format("RGBA buffer too short (%d < %d)", #raw_bytes, expected)
	end
	return {
		data = raw_bytes,
		ptr = ffi.cast("const uint8_t*", raw_bytes),
		width = width,
		height = height,
	}
end

function M.decode_async(png_path, width, height, cache_dir, system, on_ready)
	if not M.available() then
		on_ready("LuaJIT FFI is unavailable", nil)
		return
	end
	vim.fn.mkdir(cache_dir, "p")
	local raw_path = cache_dir .. "/decode-" .. tostring(vim.uv.hrtime()) .. ".rgba"
	local run = system or vim.system
	local ok, err = pcall(
		run,
		{ "magick", png_path, "rgba:" .. raw_path },
		{ text = true, timeout = 15000 },
		function(res)
			vim.schedule(function()
				if not res or res.code ~= 0 then
					pcall(vim.fn.delete, raw_path)
					local msg = res and (res.stderr ~= "" and res.stderr or res.stdout) or "magick decode failed"
					on_ready(vim.trim(tostring(msg)), nil)
					return
				end
				local fd = io.open(raw_path, "rb")
				if not fd then
					pcall(vim.fn.delete, raw_path)
					on_ready("Failed to read decoded RGBA file", nil)
					return
				end
				local bytes = fd:read("*a")
				fd:close()
				pcall(vim.fn.delete, raw_path)
				local buf_obj, buf_err = M.from_bytes(bytes, width, height)
				if not buf_obj then
					on_ready(buf_err, nil)
					return
				end
				on_ready(nil, buf_obj)
			end)
		end
	)
	if not ok then
		pcall(vim.fn.delete, raw_path)
		on_ready(tostring(err), nil)
	end
end

-- Crop rect from an in-memory RGBA buffer and write raw 32-bit RGBA bytes to out_path (~1ms).
function M.crop_to_file(buf_obj, rect, out_path, max_dim)
	if not M.available() or not buf_obj then
		return nil, nil, "RGBA buffer unavailable"
	end
	local img_w, img_h = buf_obj.width, buf_obj.height
	local cx = math.max(0, math.min(img_w - 1, math.floor(rect.x or 0)))
	local cy = math.max(0, math.min(img_h - 1, math.floor(rect.y or 0)))
	local cw = math.max(1, math.min(img_w - cx, math.floor(rect.w or img_w)))
	local ch = math.max(1, math.min(img_h - cy, math.floor(rect.h or img_h)))

	local cap = max_dim or 1400
	local step = math.max(1, math.ceil(math.max(cw, ch) / cap))
	local out_w = math.max(1, math.floor(cw / step))
	local out_h = math.max(1, math.floor(ch / step))

	local total_bytes = out_w * out_h * 4
	local out_buf = ffi.new("uint8_t[?]", total_bytes)
	if step == 1 then
		local row_bytes = out_w * 4
		local src_ptr = buf_obj.ptr
		for y = 0, out_h - 1 do
			ffi.copy(out_buf + y * row_bytes, src_ptr + ((cy + y) * img_w + cx) * 4, row_bytes)
		end
	else
		local src32 = ffi.cast("const uint32_t*", buf_obj.ptr)
		local dst32 = ffi.cast("uint32_t*", out_buf)
		local band, rshift = bit.band, bit.rshift
		local mask_hi = 0xFEFEFEFE
		local mask_lo = 0x01010101
		for y = 0, out_h - 1 do
			local sy = (cy + y * step) * img_w + cx
			local sy1 = sy + img_w
			local dy = y * out_w
			for x = 0, out_w - 1 do
				local sx = x * step
				local p00 = src32[sy + sx]
				local p01 = src32[sy + sx + 1]
				local p10 = src32[sy1 + sx]
				local p11 = src32[sy1 + sx + 1]
				local ab = rshift(band(p00, mask_hi), 1) + rshift(band(p01, mask_hi), 1) + band(p00, p01, mask_lo)
				local cd = rshift(band(p10, mask_hi), 1) + rshift(band(p11, mask_hi), 1) + band(p10, p11, mask_lo)
				dst32[dy + x] = rshift(band(ab, mask_hi), 1) + rshift(band(cd, mask_hi), 1) + band(ab, cd, mask_lo)
			end
		end
	end

	local fd, open_err = io.open(out_path, "wb")
	if not fd then
		return nil, nil, tostring(open_err)
	end
	fd:write(ffi.string(out_buf, total_bytes))
	fd:close()
	return out_w, out_h, nil
end

return M
