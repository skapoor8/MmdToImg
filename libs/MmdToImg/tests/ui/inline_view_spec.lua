local bdd = require("tests.bdd")
local helpers = require("tests.helpers")
local inline_view = require("mmdtoimg.ui.inline_view")

bdd.describe("Given inline_view rendering primitives on a Markdown buffer", function()
	-- fixtures ------------------------------------------------------------------

	local buf
	local saved_level
	local saved_cursor
	local lines

	bdd.before_each(function()
		saved_level, saved_cursor = vim.wo.conceallevel, vim.wo.concealcursor
		vim.wo.conceallevel, vim.wo.concealcursor = 0, ""
		vim.cmd.enew()
		buf = vim.api.nvim_get_current_buf()
		vim.bo[buf].filetype = "markdown"
		lines = { "# Title", "", "```mermaid", "flowchart LR", "A --> B", "```", "after" }
		vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
	end)

	bdd.after_each(function()
		if buf and vim.api.nvim_buf_is_valid(buf) then
			vim.api.nvim_buf_delete(buf, { force = true })
		end
		vim.wo.conceallevel, vim.wo.concealcursor = saved_level, saved_cursor
	end)

	-- tests ---------------------------------------------------------------------

	bdd.it("when show_image runs, then it applies conceal, conceals fences, and places image within bounds", function()
		-- Arrange
		local backend, backend_state = helpers.fake_snacks_backend()
		local state = { placements = {}, windows = {} }
		local block = { first = 3, last = 6, content = "flowchart LR\nA --> B" }

		-- Act
		local placement = inline_view.show_image(buf, state, block, lines, "/tmp/diagram.dark.png", backend)
		local width, height = inline_view.bounds(buf)
		local wininfo = vim.fn.getwininfo(vim.api.nvim_get_current_win())[1]

		-- Assert
		assert(placement == backend_state.placements[1])
		assert(placement.opts.pos[1] == 4, "Image must anchor below the concealed opening fence")
		assert(placement.opts.range[1] == 4 and placement.opts.range[3] == 5, "Image range must exclude both fences")
		assert(placement.opts.max_width == width and placement.opts.max_height == height)
		assert(width <= wininfo.width - wininfo.textoff - 2)
		assert(vim.wo.conceallevel == 2 and vim.wo.concealcursor == "n")
		assert(helpers.fence_mark_count(buf) == 2)
	end)

	bdd.it("when show_error runs, then MmdToImgError virt_lines appear without concealing source", function()
		-- Arrange
		local block = { first = 3, last = 6, content = "broken" }

		-- Act
		inline_view.show_error(buf, block, { "MmdToImg: Mermaid render failed", "Parse error on line 2" })
		local error_lines = helpers.read_error_lines(buf)

		-- Assert
		assert(helpers.fence_mark_count(buf) == 0)
		assert(#error_lines == 2)
		assert(error_lines[1] == "! MmdToImg: Mermaid render failed")
		assert(error_lines[2] == "  Parse error on line 2")
	end)

	bdd.it(
		"when clear runs, then placements close, img.sent resets, extmarks clear, and window conceal restores",
		function()
			-- Arrange
			local backend, backend_state = helpers.fake_snacks_backend()
			local state = { placements = {}, windows = {} }
			local block = { first = 3, last = 6, content = "flowchart LR\nA --> B" }
			inline_view.show_image(buf, state, block, lines, "/tmp/diagram.dark.png", backend)
			inline_view.show_error(buf, block, { "MmdToImg: Mermaid render failed", "Sample" })
			assert(backend_state.sent_count == 1)

			-- Act
			inline_view.clear(buf, state)

			-- Assert
			assert(backend_state.active == 0)
			assert(backend_state.closed == 1)
			for _, img in pairs(backend_state.images) do
				assert(img.sent == false, "Closing the last placement must reset img.sent to false")
			end
			assert(
				vim.wo.conceallevel == 0 and vim.wo.concealcursor == "",
				"Clear must restore window conceal settings"
			)
			assert(helpers.fence_mark_count(buf) == 0)
			assert(#helpers.read_error_lines(buf) == 0)
		end
	)
end)
