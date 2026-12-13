-- Terminal capability detection, PNG header sizing, Kitty a=p payloads, and ImageMagick args.
local M = {}

local DEFAULT_CELL_W = 9
local DEFAULT_CELL_H = 18

function M.read_png_dimensions(path)
	if type(path) ~= "string" or path == "" then
		return nil, "PNG path is required"
	end
	local fd = io.open(path, "rb")
	if not fd then
		return nil, "PNG output is not readable: " .. path
	end
	local header = fd:read(24)
	fd:close()
	if not header or #header < 24 or header:sub(1, 8) ~= "\137PNG\r\n\26\n" or header:sub(13, 16) ~= "IHDR" then
		return nil, "Invalid PNG header: " .. path
	end
	local width = header:byte(17) * 16777216 + header:byte(18) * 65536 + header:byte(19) * 256 + header:byte(20)
	local height = header:byte(21) * 16777216 + header:byte(22) * 65536 + header:byte(23) * 256 + header:byte(24)
	if width <= 0 or height <= 0 then
		return nil, "Invalid PNG dimensions: " .. path
	end
	return width, height
end

function M.terminal_cell_size(terminal)
	if type(terminal) == "table" and type(terminal.size) == "function" then
		local ok, size = pcall(terminal.size)
		if ok and type(size) == "table" then
			local cw = tonumber(size.cell_width)
			local ch = tonumber(size.cell_height)
			if cw and cw > 0 and ch and ch > 0 then
				return cw, ch
			end
		end
	end
	return DEFAULT_CELL_W, DEFAULT_CELL_H
end

-- Ghostty ignores source-rect x/y/w/h on U=1 virtual placements, so auto mode prefers magick
-- cropping when available and displays the cropped PNG cleanly via Kitty U=1 c/r scaling.
function M.resolve_backend(configured, terminal_env, has_magick)
	if configured == "kitty" or configured == "magick" then
		return configured
	end
	local magick_ok = has_magick
	if magick_ok == nil then
		magick_ok = vim.fn.executable("magick") == 1
	end
	if magick_ok then
		return "magick"
	end
	if type(terminal_env) == "table" and terminal_env.placeholders == true then
		return "kitty"
	end
	return "magick"
end

function M.kitty_request(img_id, placement_id, rect)
	return {
		a = "p",
		U = 1,
		i = img_id,
		p = placement_id,
		C = 1,
		x = rect.x,
		y = rect.y,
		w = rect.w,
		h = rect.h,
		c = rect.dst_cols,
		r = rect.dst_rows,
	}
end

function M.kitty_put_request(img_id, placement_id, cols, rows)
	return {
		a = "p",
		U = 1,
		i = img_id,
		p = placement_id,
		C = 1,
		c = cols,
		r = rows,
	}
end

function M.kitty_rgba_transmit(img_id, rgba_path, width, height)
	return {
		t = "f",
		f = 32,
		s = width,
		v = height,
		i = img_id,
		data = vim.base64.encode(rgba_path),
	}
end

function M.magick_args(src_png, out_png, rect, bg_hex, target_px_w, target_px_h)
	local args = {
		"magick",
		src_png,
		"-crop",
		string.format("%dx%d+%d+%d", rect.w, rect.h, rect.x, rect.y),
		"+repage",
	}
	if target_px_w and target_px_h then
		local px_w = math.max(1, math.floor(target_px_w))
		local px_h = math.max(1, math.floor(target_px_h))
		vim.list_extend(args, {
			"-resize",
			string.format("%dx%d", px_w, px_h),
			"-background",
			bg_hex or "none",
			"-gravity",
			"center",
			"-extent",
			string.format("%dx%d", px_w, px_h),
		})
	end
	vim.list_extend(args, { "-define", "png:compression-level=1", out_png })
	return args
end

return M
