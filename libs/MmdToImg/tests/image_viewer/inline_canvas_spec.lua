local bdd = require("tests.bdd")
local helpers = require("tests.helpers")
local InlineCanvas = require("image_viewer.inline_canvas")

bdd.describe("Given InlineCanvas on a Markdown buffer", function()
	local buf
	local canvas
	local saved_level
	local saved_cursor
	local saved_wrap
	local saved_columns
	local saved_lines

	bdd.before_each(function()
		saved_level, saved_cursor = vim.wo.conceallevel, vim.wo.concealcursor
		saved_wrap = vim.wo.wrap
		saved_columns, saved_lines = vim.o.columns, vim.o.lines
		vim.wo.conceallevel, vim.wo.concealcursor = 0, ""
		vim.cmd.enew()
		buf = vim.api.nvim_get_current_buf()
		canvas = InlineCanvas.new()
	end)

	bdd.after_each(function()
		canvas:unmount_all()
		if buf and vim.api.nvim_buf_is_valid(buf) then
			vim.api.nvim_buf_delete(buf, { force = true })
		end
		vim.wo.conceallevel, vim.wo.concealcursor = saved_level, saved_cursor
		vim.wo.wrap = saved_wrap
		vim.o.columns, vim.o.lines = saved_columns, saved_lines
	end)

	bdd.describe("Given a wide window with wrap enabled", function()
		local backend
		local backend_state
		local lines
		local original_getwininfo

		bdd.before_each(function()
			original_getwininfo = vim.fn.getwininfo
			vim.fn.getwininfo = function(win)
				return {
					{
						winid = win,
						width = 160,
						height = 48,
						textoff = 4,
						topline = 1,
						botline = 48,
					},
				}
			end
			vim.wo.wrap = true
			backend, backend_state = helpers.fake_snacks_backend()
			lines = {
				"# Title",
				"",
				"```mermaid",
				"flowchart LR",
				"A --> B",
				"```",
				"after",
			}
			vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
		end)

		bdd.after_each(function()
			vim.fn.getwininfo = original_getwininfo
		end)

		bdd.describe("When mounting an inline image", function()
			local placement
			local width
			local height
			local wininfo

			bdd.before_each(function()
				placement = canvas:mount_block(buf, {
					id = "3:6",
					first = 3,
					last = 6,
					lines = lines,
					png_path = "/tmp/wide.dark.png",
					backend = backend,
					max_height_ratio = 0.75,
				})
				width, height = canvas:bounds(buf, 0.75)
				wininfo = vim.fn.getwininfo(vim.api.nvim_get_current_win())[1]
			end)

			bdd.it("then bounds use full usable text width", function()
				assert(width > 80, "Expected full width > 80 cols in 160-col window, got " .. tostring(width))
				assert(width == wininfo.width - wininfo.textoff - 2)
				assert(placement.opts.max_width == width)
			end)

			bdd.it("then bounds height stays within 75% of window height", function()
				local expected_max = math.floor(wininfo.height * 0.75)
				assert(height <= expected_max, "Height exceeded 75% cap: " .. tostring(height))
				assert(placement.opts.max_height == height)
			end)

			bdd.it("then placement upscales narrow Retina PNGs to full usable buffer width", function()
				-- Arrange: 1568x294 PNG on Retina 18x36 cells would be only 87 cols under Snacks util.fit()
				local temp_png = vim.fn.tempname() .. ".png"
				helpers.write_bytes(temp_png, helpers.make_png(1568, 294))
				local retina_backend = helpers.fake_snacks_backend({ cell_width = 18, cell_height = 36 })
				local orig_new = retina_backend.placement.new
				retina_backend.placement.new = function(b, src, cfg)
					local p = orig_new(b, src, cfg)
					p.state = function()
						return { hidden = false, loc = { 4, 0, width = 87, height = 8 }, wins = { 1 } }
					end
					return p
				end

				-- Act
				local p = canvas:mount_block(buf, {
					id = "retina-3:6",
					first = 3,
					last = 6,
					lines = lines,
					png_path = temp_png,
					backend = retina_backend,
					max_height_ratio = 0.75,
				})
				local st = p:state()
				vim.fn.delete(temp_png)

				-- Assert: fills full 154 usable columns proportionally instead of staying at 87 cols
				assert(st.loc.width == 154, "Expected full 154-col width on Retina, got " .. tostring(st.loc.width))
				assert(st.loc.height <= math.floor(wininfo.height * 0.75))
			end)
		end)

		bdd.describe("When a source line exceeds window width", function()
			local placement
			local wide_lines

			bdd.before_each(function()
				local very_long = "A[" .. string.rep("x", 220) .. "] --> B[End]"
				wide_lines = {
					"# Wide",
					"",
					"```mermaid",
					"flowchart LR",
					very_long,
					"B --> C",
					"```",
					"after",
				}
				vim.api.nvim_buf_set_lines(buf, 0, -1, false, wide_lines)
				placement = canvas:mount_block(buf, {
					id = "3:7",
					first = 3,
					last = 7,
					lines = wide_lines,
					png_path = "/tmp/wrapped.dark.png",
					backend = backend,
					max_height_ratio = 0.75,
				})
			end)

			bdd.it("then placement anchors on a single line", function()
				assert(placement.opts.pos[1] == 4)
				assert(placement.opts.range[1] == 4 and placement.opts.range[3] == 4)
			end)

			bdd.it("then delimiter and surplus body lines use conceal_lines", function()
				local fence_marks = vim.api.nvim_buf_get_extmarks(buf, canvas.ns, 0, -1, { details = true })
				local body_marks = vim.api.nvim_buf_get_extmarks(buf, canvas.body_ns, 0, -1, { details = true })
				assert(#fence_marks == 2, "Expected 2 fence delimiter marks, got " .. #fence_marks)
				assert(#body_marks == 1, "Expected 1 collapsed body mark, got " .. #body_marks)
				for _, mark in ipairs(fence_marks) do
					assert(mark[4].conceal_lines == "", "Expected conceal_lines extmark on fence delimiters")
				end
				assert(body_marks[1][4].conceal_lines == "", "Expected conceal_lines extmark on surplus body lines")
			end)
		end)
	end)

	bdd.describe("Given a mounted inline canvas (converged state)", function()
		local backend
		local backend_state
		local placement

		bdd.before_each(function()
			backend, backend_state = helpers.fake_snacks_backend()
			local lines = { "```mermaid", "flowchart LR", "A --> B", "```" }
			vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
			placement = canvas:mount_block(buf, {
				id = "1:4",
				first = 1,
				last = 4,
				lines = lines,
				png_path = "/tmp/mounted.dark.png",
				backend = backend,
			})
		end)

		bdd.describe("When unmounting", function()
			bdd.before_each(function()
				canvas:unmount(buf)
			end)

			bdd.it("then placements close", function()
				assert(backend_state.active == 0 and backend_state.closed == 1)
			end)

			bdd.it("then img.sent resets to false", function()
				assert(placement.img.sent == false)
			end)

			bdd.it("then window conceal options restore", function()
				assert(vim.wo.conceallevel == 0 and vim.wo.concealcursor == "")
			end)
		end)
	end)
end)
