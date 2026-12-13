local bdd = require("tests.bdd")
local Cropper = require("image_viewer.cropper")

bdd.describe("Given terminal capabilities and crop rectangles", function()
	local rect = { x = 120, y = 80, w = 640, h = 480, dst_cols = 80, dst_rows = 30 }

	bdd.describe("When placeholders are supported in auto mode", function()
		local chosen
		local payload

		bdd.before_each(function()
			chosen = Cropper.resolve_backend("auto", { placeholders = true })
			payload = Cropper.kitty_request(42, 9001, rect)
		end)

		bdd.it('then resolve_backend selects "kitty"', function()
			assert(chosen == "kitty")
		end)

		bdd.it("then kitty_request emits valid a=p, U=1, x, y, w, h, c, and r fields", function()
			assert(payload.a == "p" and payload.U == 1 and payload.C == 1)
			assert(payload.i == 42 and payload.p == 9001)
			assert(payload.x == 120 and payload.y == 80 and payload.w == 640 and payload.h == 480)
			assert(payload.c == 80 and payload.r == 30)
		end)
	end)

	bdd.describe("When placeholders are unsupported or magick is forced", function()
		local auto_fallback
		local forced
		local args

		bdd.before_each(function()
			auto_fallback = Cropper.resolve_backend("auto", { placeholders = false })
			forced = Cropper.resolve_backend("magick", { placeholders = true })
			args = Cropper.magick_args("/tmp/src.png", "/tmp/out.png", rect, "#1e1e2e", 720, 540)
		end)

		bdd.it('then resolve_backend selects "magick"', function()
			assert(auto_fallback == "magick")
			assert(forced == "magick")
		end)

		bdd.it("then magick_args builds valid crop, background, and extent flags", function()
			local joined = table.concat(args, " ")
			assert(args[1] == "magick" and args[2] == "/tmp/src.png")
			assert(joined:find("-crop 640x480%+120%+80", 1) ~= nil)
			assert(joined:find("-background #1e1e2e", 1, true) ~= nil)
			assert(joined:find("-extent 720x540", 1, true) ~= nil)
			assert(args[#args] == "/tmp/out.png")
		end)
	end)
end)
