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
			local block = { first = 3, last = 6, content = "flowchart LR\nA --> B" }
			view:render(buf, {
				kind = "image",
				block = block,
				lines = lines,
				png_path = "/tmp/diagram.dark.png",
				backend = backend,
			})
			view:render(buf, {
				kind = "error",
				block = block,
				error_lines = { "MmdToImg: Mermaid render failed", "Sample" },
			})
			assert(backend_state.sent_count == 1)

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
end)
