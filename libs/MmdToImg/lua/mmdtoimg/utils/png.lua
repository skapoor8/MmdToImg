-- Pure PNG IHDR validation and terminal-safe PNG scale clamping.
local M = {}

-- Verify that path is a readable PNG with positive IHDR dimensions.
function M.valid_png(path)
	local fd = io.open(path, "rb")
	if not fd then
		return false, "PNG output is not readable: " .. path
	end
	local header = fd:read(24)
	fd:close()
	if not header or #header < 24 or header:sub(1, 8) ~= "\137PNG\r\n\26\n" or header:sub(13, 16) ~= "IHDR" then
		return false, "Invalid PNG header: " .. path
	end
	local width = header:byte(17) * 16777216 + header:byte(18) * 65536 + header:byte(19) * 256 + header:byte(20)
	local height = header:byte(21) * 16777216 + header:byte(22) * 65536 + header:byte(23) * 256 + header:byte(24)
	if width <= 0 or height <= 0 then
		return false, "Invalid PNG dimensions: " .. path
	end
	return true, width, height
end

-- Clamp PNG scale for tall/wide diagrams so decoded RGBA fits terminal image limits.
function M.scale(width, height, scale, max_rgba, max_dim, target_pixel_width)
	local effective = scale or 2
	if not width or not height or width <= 0 or height <= 0 then
		return effective
	end
	local base_w = math.min(width, 800)
	local base_h = height * (base_w / width)
	if target_pixel_width and target_pixel_width > 0 then
		effective = math.max(effective, target_pixel_width / base_w)
	end
	if max_dim and max_dim > 0 then
		local max_side = math.max(base_w, base_h)
		if max_side * effective > max_dim then
			effective = math.min(effective, max_dim / max_side)
		end
	end
	if max_rgba and max_rgba > 0 then
		local base_rgba = base_w * base_h * 4
		if base_rgba * effective * effective > max_rgba then
			effective = math.min(effective, math.sqrt(max_rgba / base_rgba))
		end
	end
	return math.max(0.5, math.floor(effective * 100) / 100)
end

return M
