local bdd = require("tests.bdd")
local helpers = require("tests.helpers")
local png = require("mmdtoimg.models.png")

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
