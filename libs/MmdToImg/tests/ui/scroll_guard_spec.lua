local bdd = require("tests.bdd")
local ScrollGuard = require("mmdtoimg.ui.scroll_guard")

bdd.describe("Given ScrollGuard UI component on a buffer with concealed and virtual rows", function()
	-- fixtures ------------------------------------------------------------------

	local original_buf
	local original_height
	local saved
	local buf
	local guard
	local ns = vim.api.nvim_create_namespace("mmdtoimg.scroll.test")

	bdd.before_each(function()
		original_buf = vim.api.nvim_get_current_buf()
		original_height = vim.api.nvim_win_get_height(0)
		saved = {
			conceallevel = vim.wo.conceallevel,
			concealcursor = vim.wo.concealcursor,
			smoothscroll = vim.wo.smoothscroll,
			scrolloff = vim.wo.scrolloff,
		}
		vim.cmd.enew()
		buf = vim.api.nvim_get_current_buf()
		guard = ScrollGuard.new()
	end)

	bdd.after_each(function()
		guard:unmount_all()
		if buf and vim.api.nvim_buf_is_valid(buf) then
			vim.api.nvim_buf_delete(buf, { force = true })
		end
		if original_buf and vim.api.nvim_buf_is_valid(original_buf) then
			vim.api.nvim_set_current_buf(original_buf)
		end
		vim.api.nvim_win_set_height(0, original_height)
		for name, value in pairs(saved) do
			vim.wo[name] = value
		end
	end)

	-- tests ---------------------------------------------------------------------

	bdd.it("when mounted and unmounted, then existing user mappings stay intact and added mappings clean up", function()
		-- Arrange
		vim.keymap.set("n", "<C-y>", "k", { buffer = buf })
		vim.b[buf].snacks_scroll = true

		-- Act & Assert: preserve user mapping, pause snacks_scroll
		guard:mount(buf)
		assert(vim.fn.maparg("<C-y>", "n") == "k", "User scrolling mappings must be preserved")
		if vim.fn.has("nvim-0.11.4") == 1 then
			assert(guard:is_mounted(buf))
			assert(vim.b[buf].snacks_scroll == false, "Animated native scrolling must not bypass the guard")
		end
		guard:unmount(buf)
		assert(not guard:is_mounted(buf))
		assert(vim.b[buf].snacks_scroll == true)
		assert(vim.fn.maparg("<C-y>", "n") == "k")

		-- Act & Assert: mount without user mapping installs both guarded mappings with native counts
		vim.keymap.del("n", "<C-y>", { buffer = buf })
		guard:mount(buf)
		if vim.fn.has("nvim-0.11.4") == 1 then
			assert(type(vim.fn.maparg("<C-y>", "n", false, true).callback) == "function")
			assert(type(vim.fn.maparg("<ScrollWheelUp>", "n", false, true).callback) == "function")
			local native = guard.scroll_up
			local counts = {}
			guard.scroll_up = function(_, _, count)
				counts[#counts + 1] = count
			end
			vim.fn.maparg("<C-y>", "n", false, true).callback()
			vim.fn.maparg("<ScrollWheelUp>", "n", false, true).callback()
			guard.scroll_up = native
			assert(
				counts[1] == 1 and counts[2] == (tonumber(vim.o.mousescroll:match("ver:(%d+)")) or 3),
				"Key and mouse mappings must retain their native scroll amounts"
			)
		end
		guard:unmount(buf)
		assert(vim.fn.maparg("<C-y>", "n") == "" and vim.fn.maparg("<ScrollWheelUp>", "n") == "")
	end)

	bdd.it("when scrolling up with smoothscroll on or off, then viewport reaches line 1 without stalling", function()
		if vim.fn.has("nvim-0.11.4") == 0 then
			return
		end
		-- Arrange
		vim.cmd("resize 12")
		vim.wo.conceallevel, vim.wo.concealcursor, vim.wo.scrolloff = 3, "n", 0

		-- Act & Assert
		for _, above in ipairs({ false, true }) do
			for _, smooth in ipairs({ false, true }) do
				vim.wo.smoothscroll = smooth
				vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
				local lines = {}
				for i = 1, 40 do
					lines[#lines + 1] = ""
					lines[#lines + 1] = "paragraph " .. i
				end
				vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
				for row = 1, #lines - 2, 2 do
					vim.api.nvim_buf_set_extmark(buf, ns, row, 0, { end_row = row, conceal_lines = "" })
					local virtual = {}
					for i = 1, row % 3 + 1 do
						virtual[i] = { { "image row " .. i } }
					end
					vim.api.nvim_buf_set_extmark(
						buf,
						ns,
						above and row + 1 or row - 1,
						0,
						{ virt_lines = virtual, virt_lines_above = above }
					)
				end
				vim.cmd("normal! G")
				vim.cmd.redraw()
				for _ = 1, 300 do
					if vim.fn.line("w0") == 1 then
						break
					end
					local before = vim.fn.winsaveview()
					ScrollGuard.up(vim.api.nvim_get_current_win(), 1)
					-- Full redraw reproduces the worst form of the upstream bug.
					vim.cmd("redraw!")
					local after = vim.fn.winsaveview()
					assert(
						after.topline < before.topline
							or (after.topline == before.topline and after.topfill > before.topfill),
						"Scrolling stalled or moved down: " .. vim.inspect({ before = before, after = after })
					)
				end
				assert(vim.fn.line("w0") == 1, "Guarded scrolling must get past concealed and virtual rows to the top")
			end
		end
	end)
end)
