local bdd = require("tests.bdd")
local Cropper = require("image_viewer.cropper")

bdd.describe("Given terminal capabilities and crop rectangles", function()
	local rect = { x = 120, y = 80, w = 640, h = 480, dst_cols = 80, dst_rows = 30 }

	bdd.describe("When resolving crop backend in auto mode", function()
		bdd.it('then resolve_backend selects "magick" when magick is available', function()
			assert(Cropper.resolve_backend("auto", { placeholders = true }, true) == "magick")
			assert(Cropper.resolve_backend("auto", { placeholders = false }, true) == "magick")
		end)

		bdd.it('then resolve_backend selects "kitty" when magick is absent and placeholders are supported', function()
			assert(Cropper.resolve_backend("auto", { placeholders = true }, false) == "kitty")
		end)

		bdd.it('then explicit "kitty" or "magick" overrides auto detection', function()
			assert(Cropper.resolve_backend("kitty", { placeholders = false }, true) == "kitty")
			assert(Cropper.resolve_backend("magick", { placeholders = true }, false) == "magick")
		end)
	end)

	bdd.describe("When building Kitty and ImageMagick payloads", function()
		local payload
		local put_payload
		local fast_args
		local padded_args

		bdd.before_each(function()
			payload = Cropper.kitty_request(42, 9001, rect)
			put_payload = Cropper.kitty_put_request(42, 9001, 80, 30)
			fast_args = Cropper.magick_args("/tmp/src.png", "/tmp/out.png", rect)
			padded_args = Cropper.magick_args("/tmp/src.png", "/tmp/out.png", rect, "#1e1e2e", 720, 540)
		end)

		bdd.it("then kitty_request emits valid a=p, U=1, x, y, w, h, c, and r fields", function()
			assert(payload.a == "p" and payload.U == 1 and payload.C == 1)
			assert(payload.i == 42 and payload.p == 9001)
			assert(payload.x == 120 and payload.y == 80 and payload.w == 640 and payload.h == 480)
			assert(payload.c == 80 and payload.r == 30)
		end)

		bdd.it("then kitty_put_request emits clean a=p, U=1, c, and r fields without x/y/w/h", function()
			assert(put_payload.a == "p" and put_payload.U == 1 and put_payload.C == 1)
			assert(put_payload.c == 80 and put_payload.r == 30)
			assert(put_payload.x == nil and put_payload.y == nil and put_payload.w == nil and put_payload.h == nil)
		end)

		bdd.it("then magick_args builds fast crop args and optional padded extent args", function()
			local fast_joined = table.concat(fast_args, " ")
			assert(fast_args[1] == "magick" and fast_args[2] == "/tmp/src.png")
			assert(fast_joined:find("-crop 640x480%+120%+80", 1) ~= nil)
			assert(fast_joined:find("png:compression%-level=1", 1) ~= nil)
			assert(fast_args[#fast_args] == "/tmp/out.png")

			local padded_joined = table.concat(padded_args, " ")
			assert(padded_joined:find("-background #1e1e2e", 1, true) ~= nil)
			assert(padded_joined:find("-extent 720x540", 1, true) ~= nil)
		end)
	end)
end)
