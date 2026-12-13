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

function M.resolve_backend(configured, terminal_env)
	if configured == "kitty" or configured == "magick" then
		return configured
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

function M.magick_args(src_png, out_png, rect, bg_hex, target_px_w, target_px_h)
	local px_w = math.max(1, math.floor(target_px_w or rect.w))
	local px_h = math.max(1, math.floor(target_px_h or rect.h))
	return {
		"magick",
		src_png,
		"-crop",
		string.format("%dx%d+%d+%d", rect.w, rect.h, rect.x, rect.y),
		"+repage",
		"-resize",
		string.format("%dx%d", px_w, px_h),
		"-background",
		bg_hex or "none",
		"-gravity",
		"center",
		"-extent",
		string.format("%dx%d", px_w, px_h),
		out_png,
	}
end

return M
