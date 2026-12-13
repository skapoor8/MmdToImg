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

	bdd.describe("Given viewer and inline ratio configuration", function()
		bdd.describe("When defaults load", function()
			local merged

			bdd.before_each(function()
				merged = config.merge(nil, nil)
			end)

			bdd.it("then inline_max_height_ratio defaults to 0.75", function()
				assert(merged.inline_max_height_ratio == 0.75)
			end)

			bdd.it("then viewer_max_png_dimension and viewer_max_png_rgba default to 3600 and 24 MiB", function()
				assert(merged.viewer_max_png_dimension == 3600)
				assert(merged.viewer_max_png_rgba == 24 * 1024 * 1024)
			end)

			bdd.it('then viewer_crop_backend defaults to "auto"', function()
				assert(merged.viewer_crop_backend == "auto")
			end)
		end)

		bdd.it("when inline_max_height_ratio is outside (0, 1], then merge raises an error", function()
			local ok_zero = pcall(config.merge, nil, { inline_max_height_ratio = 0 })
			local ok_over = pcall(config.merge, nil, { inline_max_height_ratio = 1.5 })
			assert(not ok_zero and not ok_over)
		end)

		bdd.it("when viewer_max_zoom is below 1, then merge raises an error", function()
			local ok = pcall(config.merge, nil, { viewer_max_zoom = 0.5 })
			assert(not ok)
		end)

		bdd.it("when viewer_crop_backend is unknown, then merge raises an error", function()
			local ok = pcall(config.merge, nil, { viewer_crop_backend = "sixel" })
			assert(not ok)
		end)
	end)
end)
