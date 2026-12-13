local bdd = require("tests.bdd")
local Viewport = require("image_viewer.viewport")

bdd.describe("Given Viewport math for image_viewer", function()
	bdd.describe("Given a new viewport state at fit zoom", function()
		local state

		bdd.before_each(function()
			state = Viewport.new(2000, 1000, 100, 30, 9, 18, { max_zoom = 8 })
		end)

		bdd.it("when zooming past max_zoom, then zoom clamps to max_zoom", function()
			-- Act
			local zoomed = Viewport.zoom_by(state, 20)

			-- Assert
			assert(zoomed.zoom == 8)
		end)

		bdd.it("when zooming below min_zoom, then zoom clamps to min_zoom (0.25)", function()
			-- Act
			local zoomed = Viewport.zoom_by(state, 0.05)

			-- Assert
			assert(zoomed.zoom == 0.25)
		end)

		bdd.it("when zooming out to 50%, then destination grid shrinks while keeping the full source image", function()
			-- Arrange
			local fit = Viewport.crop_rect(state)

			-- Act
			local shrunk = Viewport.zoom_by(state, 0.5)
			local rect = Viewport.crop_rect(shrunk)

			-- Assert
			assert(shrunk.zoom == 0.5)
			assert(rect.x == 0 and rect.y == 0 and rect.w == 2000 and rect.h == 1000)
			assert(rect.dst_cols < fit.dst_cols and rect.dst_rows < fit.dst_rows)
		end)

		bdd.it("when panning at fit zoom, then crop_rect stays within image bounds", function()
			-- Act
			local panned = Viewport.pan(state, 0.5, 0.5)
			local rect = Viewport.crop_rect(panned)

			-- Assert
			assert(rect.x == 0 and rect.y == 0)
			assert(rect.w == 2000 and rect.h == 1000)
		end)
	end)

	bdd.describe("Given a zoomed viewport state (converged state)", function()
		local zoomed

		bdd.before_each(function()
			local base = Viewport.new(2000, 1000, 100, 30, 9, 18, { max_zoom = 8 })
			zoomed = Viewport.zoom_by(base, 4)
		end)

		bdd.it("when panning past any edge, then x and y clamp to [0, img_dim - crop_dim]", function()
			-- Act
			local top_left = Viewport.pan(zoomed, -10, -10)
			local bottom_right = Viewport.pan(zoomed, 10, 10)
			local r1 = Viewport.crop_rect(top_left)
			local r2 = Viewport.crop_rect(bottom_right)

			-- Assert
			assert(r1.x == 0 and r1.y == 0)
			assert(r2.x == 2000 - r2.w and r2.y == 1000 - r2.h)
			assert(r2.w < 2000 and r2.h < 1000)
		end)

		bdd.it("when jumping to 1:1 scale, then zoom matches terminal pixels to source pixels", function()
			-- Act
			local actual = Viewport.zoom_actual(zoomed)
			local rect = Viewport.crop_rect(actual)

			-- Assert: viewport is 100*9=900px wide, 30*18=540px tall -> 1:1 shows ~900x540 source pixels
			assert(math.abs(rect.w - 900) <= 2, "Expected 1:1 crop width ~900, got " .. tostring(rect.w))
			assert(math.abs(rect.h - 540) <= 2, "Expected 1:1 crop height ~540, got " .. tostring(rect.h))
		end)

		bdd.describe("When resetting zoom", function()
			local reset

			bdd.before_each(function()
				local panned = Viewport.pan(zoomed, 0.5, -0.5)
				reset = Viewport.zoom_reset(panned)
			end)

			bdd.it("then zoom returns to 1.0", function()
				assert(reset.zoom == 1.0)
			end)

			bdd.it("then focal center returns to (0.5, 0.5)", function()
				assert(reset.cx == 0.5 and reset.cy == 0.5)
			end)
		end)

		bdd.describe("When resizing the window", function()
			local panned
			local resized

			bdd.before_each(function()
				panned = Viewport.pan(zoomed, 0.25, 0.25)
				resized = Viewport.resize(panned, 140, 40, 9, 18)
			end)

			bdd.it("then crop_rect adapts to the new window dimensions", function()
				local rect = Viewport.crop_rect(resized)
				assert(rect.dst_cols <= 140 and rect.dst_rows <= 40)
				assert(
					rect.dst_cols > 100,
					"Expected wider destination grid after resize, got " .. tostring(rect.dst_cols)
				)
			end)

			bdd.it("then zoom and focal center remain preserved", function()
				assert(resized.zoom == panned.zoom)
				assert(math.abs(resized.cx - panned.cx) < 0.05)
				assert(math.abs(resized.cy - panned.cy) < 0.05)
			end)
		end)
	end)
end)
