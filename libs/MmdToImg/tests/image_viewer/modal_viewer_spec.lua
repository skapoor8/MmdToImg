local bdd = require("tests.bdd")
local helpers = require("tests.helpers")
local ModalViewer = require("image_viewer.modal_viewer")

local function last_put_request(requests)
	for i = #requests, 1, -1 do
		if requests[i].a == "p" then
			return requests[i]
		end
	end
	return nil
end

bdd.describe("Given ModalViewer interactive float subcomponent", function()
	local temp_dir
	local initial_png
	local hires_png
	local modal

	bdd.before_each(function()
		temp_dir = vim.fn.tempname()
		vim.fn.mkdir(temp_dir, "p")
		initial_png = temp_dir .. "/initial.png"
		hires_png = temp_dir .. "/hires.png"
		helpers.write_bytes(initial_png, helpers.make_png(1600, 900))
		helpers.write_bytes(hires_png, helpers.make_png(3200, 1800))
	end)

	bdd.after_each(function()
		if modal then
			modal:close()
		end
		vim.fn.delete(temp_dir, "rf")
	end)

	bdd.describe("Given an open modal viewer with a fake Kitty backend", function()
		local backend
		local backend_state
		local handle
		local hires_callback

		bdd.before_each(function()
			backend, backend_state = helpers.fake_snacks_backend({ placeholders = true })
			modal = ModalViewer.new({
				get_backend = function()
					return backend
				end,
				get_options = function()
					return { max_zoom = 8, crop_backend = "auto", cache_dir = temp_dir }
				end,
			})
			handle = modal:open({
				label = "Architecture",
				png_path = initial_png,
				load_hires = function(cb)
					hires_callback = cb
				end,
			})
		end)

		bdd.describe("When zooming in", function()
			local before_req
			local after_req

			bdd.before_each(function()
				before_req = last_put_request(backend_state.requests)
				handle:zoom_in()
				handle:zoom_in()
				after_req = last_put_request(backend_state.requests)
			end)

			bdd.it("then terminal.request receives a smaller source w and h", function()
				assert(before_req ~= nil and after_req ~= nil)
				assert(after_req.w < before_req.w)
				assert(after_req.h <= before_req.h)
			end)

			bdd.it("then the HUD title shows the increased zoom percentage", function()
				assert(handle.state.title:find("156%%", 1) ~= nil, "Unexpected title: " .. tostring(handle.state.title))
			end)
		end)

		bdd.it("when panning right and down, then terminal.request shifts x and y within bounds", function()
			-- Arrange
			handle:zoom_in()
			handle:zoom_in()
			handle:zoom_in()
			local centered = last_put_request(backend_state.requests)

			-- Act
			handle:pan(0.25, 0.25)
			local panned = last_put_request(backend_state.requests)

			-- Assert
			assert(panned.x > centered.x)
			assert(panned.y >= centered.y)
			assert(panned.x + panned.w <= 1600 and panned.y + panned.h <= 900)
		end)

		bdd.it("when resizing the window with unchanged dimensions, then no redundant Kitty request fires", function()
			-- Arrange
			local before_count = #backend_state.requests

			-- Act
			handle:resize()

			-- Assert
			assert(#backend_state.requests == before_count)
		end)

		bdd.it("when resizing the window, then terminal.request recomputes c, r, and crop coordinates", function()
			-- Arrange
			local saved_cols, saved_lines = vim.o.columns, vim.o.lines
			vim.o.columns, vim.o.lines = 140, 44

			-- Act
			handle:resize()
			local req = last_put_request(backend_state.requests)

			-- Assert
			vim.o.columns, vim.o.lines = saved_cols, saved_lines
			assert(req ~= nil and req.c > 0 and req.r > 0)
			assert(req.x >= 0 and req.y >= 0 and req.w > 0 and req.h > 0)
		end)

		bdd.it("when pressing 0, then terminal.request resets to the full source image", function()
			-- Arrange
			handle:zoom_in()
			handle:zoom_in()
			handle:pan(0.3, 0.3)

			-- Act
			handle:reset()
			local req = last_put_request(backend_state.requests)

			-- Assert
			assert(req.x == 0 and req.y == 0 and req.w == 1600 and req.h == 900)
		end)

		bdd.describe("When load_hires completes", function()
			local zoom_before
			local cx_before
			local cy_before

			bdd.before_each(function()
				handle:zoom_in()
				handle:zoom_in()
				handle:pan(0.2, 0.1)
				zoom_before = handle.state.vp.zoom
				cx_before = handle.state.vp.cx
				cy_before = handle.state.vp.cy
				hires_callback(nil, hires_png)
			end)

			bdd.it("then the higher-resolution PNG replaces the initial image", function()
				assert(handle.state.png_path == hires_png)
				assert(handle.state.vp.img_w == 3200 and handle.state.vp.img_h == 1800)
				assert(handle.state.loading_hires == false)
			end)

			bdd.it("then zoom and focal center stay intact", function()
				assert(handle.state.vp.zoom == zoom_before)
				assert(math.abs(handle.state.vp.cx - cx_before) < 0.02)
				assert(math.abs(handle.state.vp.cy - cy_before) < 0.02)
			end)
		end)

		bdd.describe("When closing via q or Esc", function()
			local img_ref
			local modal_buf

			bdd.before_each(function()
				img_ref = handle.state.kitty_img
				modal_buf = handle.buf
				handle:close()
			end)

			bdd.it("then the terminal placement closes", function()
				local deleted = false
				for _, req in ipairs(backend_state.requests) do
					if req.a == "d" and req.i == img_ref.id then
						deleted = true
						break
					end
				end
				assert(deleted, "Expected Kitty delete request on close")
			end)

			bdd.it("then img.sent resets to false", function()
				assert(img_ref.sent == false)
			end)

			bdd.it("then the scratch buffer is wiped", function()
				assert(not vim.api.nvim_buf_is_valid(modal_buf))
			end)
		end)
	end)

	bdd.describe('Given an open modal viewer with crop_backend = "magick"', function()
		local backend
		local backend_state
		local system_calls
		local pending_callbacks
		local handle

		bdd.before_each(function()
			backend, backend_state = helpers.fake_snacks_backend({ placeholders = false })
			system_calls = {}
			pending_callbacks = {}
			modal = ModalViewer.new({
				get_backend = function()
					return backend
				end,
				get_options = function()
					return { max_zoom = 8, crop_backend = "magick", cache_dir = temp_dir }
				end,
				system = function(args, _, cb)
					system_calls[#system_calls + 1] = args
					pending_callbacks[#pending_callbacks + 1] = function()
						helpers.write_bytes(args[#args], helpers.make_png(800, 450))
						cb({ code = 0, stdout = "", stderr = "" })
					end
				end,
			})
			handle = modal:open({
				label = "Fallback",
				png_path = initial_png,
			})
		end)

		bdd.describe("When panning rapidly", function()
			bdd.before_each(function()
				-- Initial open spawns call #1; rapid zoom+pan while call #1 is running must coalesce to one follow-up call.
				handle:zoom_in()
				handle:pan(0.15, 0)
				handle:pan(0.15, 0)
				handle:pan(0.15, 0.15)
				pending_callbacks[1]()
				vim.wait(100, function()
					return #system_calls == 2
				end)
				if pending_callbacks[2] then
					pending_callbacks[2]()
					vim.wait(100, function()
						return #backend_state.placements >= 2
					end)
				end
			end)

			bdd.it("then queued magick invocations coalesce to the latest viewport state", function()
				assert(
					#system_calls == 2,
					"Expected 2 coalesced magick calls (initial + latest), got " .. #system_calls
				)
			end)

			bdd.it(
				"then the modal displays a versioned viewport PNG and cleans up prior temp files on update and close",
				function()
					assert(backend_state.active == 1)
					local first_out = system_calls[1][#system_calls[1]]
					local second_out = system_calls[2][#system_calls[2]]
					assert(first_out ~= second_out, "Each magick render must use a distinct versioned temp path")
					assert(vim.fn.filereadable(first_out) == 0, "Previous temp crop file must be deleted on update")
					assert(backend_state.placements[#backend_state.placements].src == second_out)
					handle:close()
					assert(vim.fn.filereadable(second_out) == 0, "Active temp crop file must be deleted on close")
				end
			)
		end)
	end)
end)
