local bdd = require("tests.bdd")
local config = require("mmdtoimg.models.config")

bdd.describe("Given PNG dimensions and terminal image limits", function()
	-- tests ---------------------------------------------------------------------

	bdd.it("when the diagram fits within limits, then it keeps the full configured scale", function()
		-- Arrange
		local width, height, scale = 400, 200, 2

		-- Act
		local effective = config.png_scale(width, height, scale, 12 * 1024 * 1024, 2400)

		-- Assert
		assert(effective == 2, "Small diagrams must keep full scale")
	end)

	bdd.it("when a tall diagram exceeds max_dim or max_rgba, then it clamps within both limits", function()
		-- Arrange: PLAN.md diagram-1 dimensions (861x2077)
		local width, height = 861, 2077
		local max_rgba, max_dim = 12 * 1024 * 1024, 2400

		-- Act
		local clamped = config.png_scale(width, height, 2, max_rgba, max_dim)
		local est_w = 800 * clamped
		local est_h = (height * (800 / width)) * clamped

		-- Assert
		assert(clamped < 2 and clamped >= 1, "Tall diagram must clamp scale cleanly (got " .. clamped .. ")")
		assert(est_h <= max_dim, "Clamped height must stay within max_png_dimension")
		assert(est_w * est_h * 4 <= max_rgba, "Clamped RGBA size must stay within max_png_rgba")
	end)

	bdd.it("when dimensions are missing or non-positive, then it returns the configured scale unchanged", function()
		-- Act & Assert
		assert(config.png_scale(nil, 200, 3, 1024, 100) == 3)
		assert(config.png_scale(0, 200, 3, 1024, 100) == 3)
		assert(config.png_scale(400, -1, nil, 1024, 100) == 2)
	end)

	bdd.it("when clamping would go below 0.5, then it floors at 0.5", function()
		-- Act
		local effective = config.png_scale(800, 10000, 2, 1000, 100)

		-- Assert
		assert(effective == 0.5, "Clamped scale must never drop below 0.5")
	end)
end)

bdd.describe("Given plugin configuration merging", function()
	-- tests ---------------------------------------------------------------------

	bdd.it("when theme is default or nvim, then merge accepts and preserves other defaults", function()
		-- Act
		local merged = config.merge(config.defaults(), { theme = "nvim", scale = 3 })

		-- Assert
		assert(merged.theme == "nvim")
		assert(merged.scale == 3)
		assert(merged.command == "mmdc")
		assert(merged.max_png_rgba == 12 * 1024 * 1024)
		assert(merged.max_png_dimension == 2400)
	end)

	bdd.it("when theme is invalid, then merge raises a validation error", function()
		-- Act
		local ok = pcall(config.merge, config.defaults(), { theme = "invalid" })

		-- Assert
		assert(not ok, "Invalid theme must fail validation")
	end)
end)
