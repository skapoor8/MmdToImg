-- Pure PNG header and IHDR dimension validator.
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

return M
