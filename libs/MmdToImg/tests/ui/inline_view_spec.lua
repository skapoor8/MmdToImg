local bdd = require("tests.bdd")
local helpers = require("tests.helpers")
local InlineView = require("mmdtoimg.ui.inline_view")

bdd.describe("Given InlineView UI component on a Markdown buffer", function()
	-- fixtures ------------------------------------------------------------------

	local buf
	local saved_level
	local saved_cursor
	local lines
	local view

	bdd.before_each(function()
		saved_level, saved_cursor = vim.wo.conceallevel, vim.wo.concealcursor
		vim.wo.conceallevel, vim.wo.concealcursor = 0, ""
		vim.cmd.enew()
		buf = vim.api.nvim_get_current_buf()
		vim.bo[buf].filetype = "markdown"
		lines = { "# Title", "", "```mermaid", "flowchart LR", "A --> B", "```", "after" }
		vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
		view = InlineView.new()
	end)

	bdd.after_each(function()
		view:unmount_all()
		if buf and vim.api.nvim_buf_is_valid(buf) then
			vim.api.nvim_buf_delete(buf, { force = true })
		end
		vim.wo.conceallevel, vim.wo.concealcursor = saved_level, saved_cursor
	end)

	-- tests ---------------------------------------------------------------------

	bdd.it(
		"when rendering an image, then it applies conceal, conceals fences, and places image within bounds",
		function()
			-- Arrange
			local backend, backend_state = helpers.fake_snacks_backend()
			local block = { first = 3, last = 6, content = "flowchart LR\nA --> B" }

			-- Act
			local placement = view:render(buf, {
				kind = "image",
				block = block,
				lines = lines,
				png_path = "/tmp/diagram.dark.png",
				backend = backend,
			})
			local width, height = view:bounds(buf)
			local wininfo = vim.fn.getwininfo(vim.api.nvim_get_current_win())[1]

			-- Assert
			assert(view:is_mounted(buf))
			assert(placement == backend_state.placements[1])
			assert(placement.opts.pos[1] == 4, "Image must anchor below the concealed opening fence")
			assert(
				placement.opts.range[1] == 4 and placement.opts.range[3] == 5,
				"Image range must exclude both fences"
			)
			assert(placement.opts.max_width == width and placement.opts.max_height == height)
			assert(width <= wininfo.width - wininfo.textoff - 2)
			assert(vim.wo.conceallevel == 2 and vim.wo.concealcursor == "n")
			assert(helpers.fence_mark_count(buf) == 2)
		end
	)

	bdd.it("when rendering an error, then MmdToImgError virt_lines appear without concealing source", function()
		-- Arrange
		local block = { first = 3, last = 6, content = "broken" }

		-- Act
		view:render(buf, {
			kind = "error",
			block = block,
			error_lines = { "MmdToImg: Mermaid render failed", "Parse error on line 2" },
		})
		local error_lines = helpers.read_error_lines(buf)

		-- Assert
		assert(helpers.fence_mark_count(buf) == 0)
		assert(#error_lines == 2)
		assert(error_lines[1] == "! MmdToImg: Mermaid render failed")
		assert(error_lines[2] == "  Parse error on line 2")
	end)

	bdd.it(
		"when unmounting, then placements close, img.sent resets, extmarks clear, and window conceal restores",
		function()
			-- Arrange
			local backend, backend_state = helpers.fake_snacks_backend()
			local multi_lines = {
				"# Title",
				"",
				"```mermaid",
				"flowchart LR",
				"A --> B",
				"```",
				"",
				"```mermaid",
				"broken",
				"```",
			}
			vim.api.nvim_buf_set_lines(buf, 0, -1, false, multi_lines)
			local block1 = { first = 3, last = 6, content = "flowchart LR\nA --> B" }
			local block2 = { first = 8, last = 10, content = "broken" }
			view:render(buf, {
				kind = "image",
				id = "3:6",
				block = block1,
				lines = multi_lines,
				png_path = "/tmp/diagram.dark.png",
				backend = backend,
			})
			view:render(buf, {
				kind = "error",
				id = "8:10",
				block = block2,
				error_lines = { "MmdToImg: Mermaid render failed", "Sample" },
			})
			assert(backend_state.sent_count == 1)
			assert(backend_state.active == 1)

			-- Act
			view:unmount(buf)

			-- Assert
			assert(not view:is_mounted(buf))
			assert(backend_state.active == 0)
			assert(backend_state.closed == 1)
			for _, img in pairs(backend_state.images) do
				assert(img.sent == false, "Closing the last placement must reset img.sent to false")
			end
			assert(
				vim.wo.conceallevel == 0 and vim.wo.concealcursor == "",
				"Unmount must restore window conceal settings"
			)
			assert(helpers.fence_mark_count(buf) == 0)
			assert(#helpers.read_error_lines(buf) == 0)
		end
	)

	bdd.it(
		"when syncing blocks, then unchanged siblings reuse placements while removed blocks close and reset img.sent",
		function()
			-- Arrange
			local backend, backend_state = helpers.fake_snacks_backend()
			local multi_lines = {
				"```mermaid",
				"A --> B",
				"```",
				"",
				"```mermaid",
				"C --> D",
				"```",
			}
			vim.api.nvim_buf_set_lines(buf, 0, -1, false, multi_lines)
			local block1 = { first = 1, last = 3, content = "A --> B" }
			local block2 = { first = 5, last = 7, content = "C --> D" }
			local p1 = view:render(buf, {
				kind = "image",
				id = "1:3",
				block = block1,
				lines = multi_lines,
				png_path = "/tmp/diagram-1.dark.png",
				backend = backend,
			})
			local p2 = view:render(buf, {
				kind = "image",
				id = "5:7",
				block = block2,
				lines = multi_lines,
				png_path = "/tmp/diagram-2.dark.png",
				backend = backend,
			})
			assert(backend_state.active == 2 and backend_state.sent_count == 2)

			-- Act: remove block 1 while keeping block 2, then re-render block 2 unchanged
			view:sync_blocks(buf, { ["5:7"] = true })
			local p2_again = view:render(buf, {
				kind = "image",
				id = "5:7",
				block = block2,
				lines = multi_lines,
				png_path = "/tmp/diagram-2.dark.png",
				backend = backend,
			})

			-- Assert
			assert(p2_again == p2, "Unchanged sibling block must reuse its existing placement")
			assert(p1 ~= p2)
			assert(backend_state.active == 1 and backend_state.closed == 1)
			assert(backend_state.sent_count == 2, "Sibling block must not re-transmit")
			assert(backend_state.images["/tmp/diagram-1.dark.png"].sent == false)
			assert(backend_state.images["/tmp/diagram-2.dark.png"].sent == true)
			assert(vim.wo.conceallevel == 2, "Conceal must stay active while another image block remains")
			assert(helpers.fence_mark_count(buf) == 2, "Only remaining block fence marks must persist")

			-- Act: remove final block
			view:sync_blocks(buf, {})

			-- Assert
			assert(backend_state.active == 0 and not view:has_images(buf))
			assert(
				vim.wo.conceallevel == 0 and vim.wo.concealcursor == "",
				"Conceal must restore when last image leaves"
			)
		end
	)

	bdd.describe("Given InlineView composed over image_viewer.inline_canvas", function()
		bdd.it("when rendering an image, then it delegates bounds and placement to inline_canvas", function()
			-- Arrange
			local delegated = {}
			local stub_canvas = {
				bounds = function(_, target_buf, ratio)
					delegated[#delegated + 1] = { fn = "bounds", buf = target_buf, ratio = ratio }
					return 140, 32
				end,
				mount_block = function(_, target_buf, spec)
					delegated[#delegated + 1] = { fn = "mount_block", buf = target_buf, spec = spec }
					return "delegated-placement"
				end,
				remove_block = function() end,
				sync_blocks = function() end,
				has_images = function()
					return true
				end,
				unmount = function() end,
			}
			local composed = InlineView.new({ inline_canvas = stub_canvas })
			local block = { first = 3, last = 6, content = "flowchart LR\nA --> B" }

			-- Act
			local w, h = composed:bounds(buf, 0.75)
			local placement = composed:render(buf, {
				kind = "image",
				id = "3:6",
				block = block,
				lines = lines,
				png_path = "/tmp/delegated.dark.png",
				max_height_ratio = 0.75,
			})
			composed:unmount_all()

			-- Assert
			assert(w == 140 and h == 32)
			assert(placement == "delegated-placement")
			assert(#delegated == 2 and delegated[1].fn == "bounds" and delegated[2].fn == "mount_block")
		end)

		bdd.describe("When rendering an error", function()
			bdd.before_each(function()
				view:render(buf, {
					kind = "error",
					block = { first = 3, last = 6, content = "broken" },
					error_lines = { "MmdToImg: Mermaid render failed", "Parse error" },
				})
			end)

			bdd.it("then MmdToImgError virt_lines appear below the block", function()
				local error_lines = helpers.read_error_lines(buf)
				assert(#error_lines == 2 and error_lines[1] == "! MmdToImg: Mermaid render failed")
			end)

			bdd.it("then the Mermaid source remains unconcealed", function()
				assert(helpers.fence_mark_count(buf) == 0)
			end)
		end)
	end)
end)
