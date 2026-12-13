local bdd = require("tests.bdd")
local helpers = require("tests.helpers")
local png = require("mmdtoimg.utils.png")

bdd.describe("Given PNG files on disk", function()
	-- fixtures ------------------------------------------------------------------

	local temp

	bdd.before_each(function()
		temp = vim.fn.tempname()
		vim.fn.mkdir(temp, "p")
	end)

	bdd.after_each(function()
		vim.fn.delete(temp, "rf")
	end)

	-- tests ---------------------------------------------------------------------

	bdd.it(
		"when the file has a valid PNG signature and positive IHDR dimensions, then valid_png returns width and height",
		function()
			-- Arrange
			local good = temp .. "/good.png"
			helpers.write_bytes(good, helpers.MINIMAL_PNG)

			-- Act
			local valid, width, height = png.valid_png(good)

			-- Assert
			assert(valid and width == 2 and height == 3, "Valid PNG must report positive IHDR dimensions")
		end
	)

	bdd.it("when the file is missing, empty, or corrupt, then valid_png returns false with a reason", function()
		-- Arrange
		local empty = temp .. "/empty.png"
		local corrupt = temp .. "/corrupt.png"
		helpers.write_bytes(empty, "")
		helpers.write_bytes(corrupt, "not a png at all")

		-- Act
		local ok_missing, reason_missing = png.valid_png(temp .. "/missing.png")
		local ok_empty, reason_empty = png.valid_png(empty)
		local ok_corrupt, reason_corrupt = png.valid_png(corrupt)

		-- Assert
		assert(not ok_missing and reason_missing:find("not readable", 1, true))
		assert(not ok_empty and reason_empty:find("Invalid PNG header", 1, true))
		assert(not ok_corrupt and reason_corrupt:find("Invalid PNG header", 1, true))
	end)

	bdd.it("when IHDR reports zero dimensions, then valid_png rejects the file", function()
		-- Arrange
		local zero = temp .. "/zero.png"
		helpers.write_bytes(zero, "\137PNG\r\n\26\n\0\0\0\13IHDR\0\0\0\0\0\0\0\3")

		-- Act
		local ok, reason = png.valid_png(zero)

		-- Assert
		assert(not ok and reason:find("Invalid PNG dimensions", 1, true))
	end)
end)

bdd.describe("Given PNG dimensions and terminal image limits", function()
	-- tests ---------------------------------------------------------------------

	bdd.it("when the diagram fits within limits, then it keeps the full configured scale", function()
		-- Arrange
		local width, height, scale = 400, 200, 2

		-- Act
		local effective = png.scale(width, height, scale, 12 * 1024 * 1024, 2400)

		-- Assert
		assert(effective == 2, "Small diagrams must keep full scale")
	end)

	bdd.it("when a tall diagram exceeds max_dim or max_rgba, then it clamps within both limits", function()
		-- Arrange: PLAN.md diagram-1 dimensions (861x2077)
		local width, height = 861, 2077
		local max_rgba, max_dim = 12 * 1024 * 1024, 2400

		-- Act
		local clamped = png.scale(width, height, 2, max_rgba, max_dim)
		local est_w = 800 * clamped
		local est_h = (height * (800 / width)) * clamped

		-- Assert
		assert(clamped < 2 and clamped >= 1, "Tall diagram must clamp scale cleanly (got " .. clamped .. ")")
		assert(est_h <= max_dim, "Clamped height must stay within max_png_dimension")
		assert(est_w * est_h * 4 <= max_rgba, "Clamped RGBA size must stay within max_png_rgba")
	end)

	bdd.it("when dimensions are missing or non-positive, then it returns the configured scale unchanged", function()
		-- Act & Assert
		assert(png.scale(nil, 200, 3, 1024, 100) == 3)
		assert(png.scale(0, 200, 3, 1024, 100) == 3)
		assert(png.scale(400, -1, nil, 1024, 100) == 2)
	end)

	bdd.it("when clamping would go below 0.5, then it floors at 0.5", function()
		-- Act
		local effective = png.scale(800, 10000, 2, 1000, 100)

		-- Assert
		assert(effective == 0.5, "Clamped scale must never drop below 0.5")
	end)

	bdd.describe("Given target_pixel_width on a narrow SVG", function()
		bdd.it("when target width exceeds natural width, then scale upscales within dimension limits", function()
			-- Arrange
			local width, height = 400, 200

			-- Act
			local effective = png.scale(width, height, 2, 8 * 1024 * 1024, 2400, 1400)

			-- Assert: 1400 / 400 = 3.5 -> 1400x700 fits cleanly inside 2400 and 8 MiB
			assert(effective == 3.5, "Expected upscaled factor 3.5, got " .. tostring(effective))
		end)

		bdd.it("when RGBA cap would be exceeded, then scale clamps to the RGBA limit", function()
			-- Arrange
			local width, height = 600, 600
			local max_rgba = 4 * 1024 * 1024

			-- Act
			local effective = png.scale(width, height, 2, max_rgba, 3600, 2000)

			-- Assert
			assert((width * effective) * (height * effective) * 4 <= max_rgba)
			assert(effective < 2000 / 600)
		end)
	end)
end)
