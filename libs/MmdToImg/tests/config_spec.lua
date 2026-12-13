local bdd = require("tests.bdd")
local config = require("mmdtoimg.config")

bdd.describe("Given plugin configuration merging", function()
	-- tests ---------------------------------------------------------------------

	bdd.it("when theme is default or nvim, then merge accepts and preserves other defaults", function()
		-- Act
		local merged = config.merge(nil, { theme = "nvim", scale = 3 })

		-- Assert
		assert(merged.theme == "nvim")
		assert(merged.scale == 3)
		assert(merged.command == "mmdc")
		assert(merged.max_png_rgba == 12 * 1024 * 1024)
		assert(merged.max_png_dimension == 2400)
	end)

	bdd.it("when theme is invalid, then merge raises a validation error", function()
		-- Act
		local ok = pcall(config.merge, nil, { theme = "invalid" })

		-- Assert
		assert(not ok, "Invalid theme must fail validation")
	end)
end)
