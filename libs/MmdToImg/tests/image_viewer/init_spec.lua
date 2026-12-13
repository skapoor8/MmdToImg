local bdd = require("tests.bdd")
local ImageViewer = require("image_viewer")

bdd.describe("Given an ImageViewer parent instance", function()
	bdd.it(
		"when constructed with default deps, then it composes inline, modal, viewport, and cropper subcomponents",
		function()
			-- Arrange & Act
			local viewer = ImageViewer.new()

			-- Assert
			assert(viewer.inline ~= nil, "inline subcomponent must be composed")
			assert(viewer.modal ~= nil, "modal subcomponent must be composed")
			assert(viewer.viewport == ImageViewer.Viewport, "viewport subcomponent must be composed")
			assert(viewer.cropper == ImageViewer.Cropper, "cropper subcomponent must be composed")
		end
	)

	bdd.it("when bounds or mount_inline is called, then it delegates to the composed inline subcomponent", function()
		-- Arrange
		local calls = {}
		local stub_inline = {
			bounds = function(_, buf, ratio)
				calls[#calls + 1] = { fn = "bounds", buf = buf, ratio = ratio }
				return 120, 30
			end,
			mount_block = function(_, buf, spec)
				calls[#calls + 1] = { fn = "mount_block", buf = buf, spec = spec }
				return "placement-handle"
			end,
		}
		local viewer = ImageViewer.new({ inline = stub_inline })

		-- Act
		local w, h = viewer:bounds(7, 0.75)
		local p = viewer:mount_inline(7, { id = "1:4" })

		-- Assert
		assert(w == 120 and h == 30)
		assert(p == "placement-handle")
		assert(#calls == 2 and calls[1].fn == "bounds" and calls[2].fn == "mount_block")
	end)

	bdd.it("when open_modal or close_modal is called, then it delegates to the composed modal subcomponent", function()
		-- Arrange
		local calls = {}
		local stub_modal = {
			open = function(_, spec)
				calls[#calls + 1] = { fn = "open", spec = spec }
				return "modal-handle"
			end,
			close = function()
				calls[#calls + 1] = { fn = "close" }
			end,
		}
		local viewer = ImageViewer.new({ modal = stub_modal })

		-- Act
		local handle = viewer:open_modal({ label = "Arch" })
		viewer:close_modal()

		-- Assert
		assert(handle == "modal-handle")
		assert(#calls == 2 and calls[1].fn == "open" and calls[2].fn == "close")
	end)
end)
