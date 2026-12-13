local bdd = require("tests.bdd")
local helpers = require("tests.helpers")
local RgbaBuffer = require("image_viewer.rgba_buffer")

bdd.describe("Given RgbaBuffer in-memory FFI cropping", function()
	local temp_dir

	bdd.before_each(function()
		temp_dir = vim.fn.tempname()
		vim.fn.mkdir(temp_dir, "p")
	end)

	bdd.after_each(function()
		vim.fn.delete(temp_dir, "rf")
	end)

	bdd.it("when cropping a sub-rectangle at 1:1 step, then exact pixel bytes are written", function()
		-- Arrange: 4x4 RGBA image where pixel (x, y) has R=x, G=y, B=100, A=255
		local chunks = {}
		for y = 0, 3 do
			for x = 0, 3 do
				chunks[#chunks + 1] = string.char(x, y, 100, 255)
			end
		end
		local buf_obj = assert(RgbaBuffer.from_bytes(table.concat(chunks), 4, 4))
		local out = temp_dir .. "/crop.rgba"

		-- Act: crop 2x2 starting at (1, 2)
		local out_w, out_h, err = RgbaBuffer.crop_to_file(buf_obj, { x = 1, y = 2, w = 2, h = 2 }, out, 1400)
		local bytes = helpers.read_bytes(out)

		-- Assert
		assert(err == nil and out_w == 2 and out_h == 2)
		assert(#bytes == 2 * 2 * 4)
		-- Top-left cropped pixel must be source (1, 2) -> R=1, G=2, B=100, A=255
		assert(bytes:byte(1) == 1 and bytes:byte(2) == 2 and bytes:byte(3) == 100 and bytes:byte(4) == 255)
		-- Bottom-right cropped pixel must be source (2, 3) -> R=2, G=3, B=100, A=255
		assert(bytes:byte(13) == 2 and bytes:byte(14) == 3 and bytes:byte(15) == 100 and bytes:byte(16) == 255)
	end)

	bdd.it("when crop exceeds max_dim, then it downsamples cleanly within max_dim", function()
		-- Arrange: 20x10 solid RGBA buffer with max_dim = 10 -> step = 2 -> 10x5 output
		local buf_obj = assert(RgbaBuffer.from_bytes(string.rep("\1\2\3\255", 20 * 10), 20, 10))
		local out = temp_dir .. "/down.rgba"

		-- Act
		local out_w, out_h, err = RgbaBuffer.crop_to_file(buf_obj, { x = 0, y = 0, w = 20, h = 10 }, out, 10)
		local bytes = helpers.read_bytes(out)

		-- Assert
		assert(err == nil and out_w == 10 and out_h == 5)
		assert(#bytes == 10 * 5 * 4)
		assert(bytes:byte(1) == 1 and bytes:byte(2) == 2 and bytes:byte(3) == 3 and bytes:byte(4) == 255)
	end)
end)
