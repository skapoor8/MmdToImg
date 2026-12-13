local bdd = require("tests.bdd")
local helpers = require("tests.helpers")
local outputs = require("mmdtoimg.utils.outputs")

bdd.describe("Given atomic output publication", function()
	-- fixtures ------------------------------------------------------------------

	local uv = vim.uv
	local temp
	local base
	local staging
	local original_copy
	local original_rename

	local function read_outputs()
		local result = {}
		for _, suffix in ipairs({ ".light.png", ".dark.png", ".svg" }) do
			result[#result + 1] = helpers.read_bytes(base .. suffix)
		end
		return result
	end

	bdd.before_each(function()
		temp = vim.fn.tempname()
		vim.fn.mkdir(temp, "p")
		base = temp .. "/diagram"
		helpers.write_bytes(base .. ".light.png", helpers.MINIMAL_PNG .. "PRIOR")
		helpers.write_bytes(base .. ".dark.png", helpers.MINIMAL_PNG .. "PRIOR")
		helpers.write_bytes(base .. ".svg", "<svg/>")
		staging = temp .. "/staging"
		vim.fn.mkdir(staging, "p")
		helpers.write_bytes(staging .. "/light.png", helpers.MINIMAL_PNG .. "REPLACEMENT")
		helpers.write_bytes(staging .. "/dark.png", helpers.MINIMAL_PNG .. "REPLACEMENT")
		helpers.write_bytes(staging .. "/combined.svg", "REPLACEMENT")
		original_copy = uv.fs_copyfile
		original_rename = uv.fs_rename
	end)

	bdd.after_each(function()
		uv.fs_copyfile = original_copy
		uv.fs_rename = original_rename
		vim.fn.delete(temp, "rf")
	end)

	-- tests ---------------------------------------------------------------------

	bdd.it("when a staged PNG is empty or corrupt, then publish rejects and preserves prior outputs", function()
		-- Arrange
		local previous = read_outputs()
		helpers.write_bytes(staging .. "/light.png", "")

		-- Act
		local ok = pcall(outputs.publish, staging, base)

		-- Assert
		assert(not ok, "publish must reject empty or corrupt PNGs")
		assert(vim.deep_equal(previous, read_outputs()), "Failed PNG validation must preserve prior outputs")
	end)

	bdd.it("when staging copy fails, then existing outputs survive and no staging files leak", function()
		-- Arrange
		local previous = read_outputs()
		uv.fs_copyfile = function(from, to)
			if from == staging .. "/dark.png" then
				return nil, "injected staging failure"
			end
			return original_copy(from, to)
		end

		-- Act
		local ok = pcall(outputs.publish, staging, base)
		uv.fs_copyfile = original_copy

		-- Assert
		assert(not ok and vim.deep_equal(previous, read_outputs()), "Staging failure changed existing outputs")
		for name in vim.fs.dir(temp) do
			assert(not name:find("mmdtoimg", 1, true), "Staging or backup file leaked")
		end
	end)

	bdd.it("when rename fails mid-publication, then prior outputs roll back cleanly", function()
		-- Arrange
		local previous = read_outputs()
		uv.fs_rename = function(from, to)
			if to == base .. ".dark.png" and not from:find("backup", 1, true) then
				return nil, "injected rename failure"
			end
			return original_rename(from, to)
		end

		-- Act
		local ok = pcall(outputs.publish, staging, base)
		uv.fs_rename = original_rename

		-- Assert
		assert(not ok and vim.deep_equal(previous, read_outputs()), "Publication failure did not roll back")
		for name in vim.fs.dir(temp) do
			assert(not name:find("mmdtoimg", 1, true), "Staging or backup file leaked")
		end
	end)

	bdd.it("when fresh publication fails mid-rename, then newly created outputs are unlinked", function()
		-- Arrange
		local fresh = temp .. "/fresh"
		uv.fs_rename = function(from, to)
			if to == fresh .. ".dark.png" then
				return nil, "injected rename failure"
			end
			return original_rename(from, to)
		end

		-- Act
		local ok = pcall(outputs.publish, staging, fresh)
		uv.fs_rename = original_rename

		-- Assert
		assert(not ok and not uv.fs_stat(fresh .. ".light.png"), "Rollback left a newly created output")
		for name in vim.fs.dir(temp) do
			assert(not name:find("mmdtoimg", 1, true), "Staging or backup file leaked")
		end
	end)

	bdd.it(
		"when publish_png runs, then valid PNGs publish atomically and invalid PNGs fail without leaking staged files",
		function()
			-- Arrange
			local dest = temp .. "/single.dark.png"

			-- Act & Assert: valid publish
			outputs.publish_png(staging .. "/dark.png", dest)
			assert(helpers.read_bytes(dest) == helpers.MINIMAL_PNG .. "REPLACEMENT")

			-- Act & Assert: invalid PNG rejected
			helpers.write_bytes(staging .. "/bad.png", "not-a-png")
			local ok = pcall(outputs.publish_png, staging .. "/bad.png", dest)
			assert(not ok)
			assert(helpers.read_bytes(dest) == helpers.MINIMAL_PNG .. "REPLACEMENT")
			for name in vim.fs.dir(temp) do
				assert(not name:find("mmdtoimg", 1, true), "Staging file leaked")
			end
		end
	)

	bdd.it("when prune_cache exceeds max_pngs, then oldest PNGs and their stale .mmd files are deleted", function()
		-- Arrange
		local cache = temp .. "/cache"
		vim.fn.mkdir(cache, "p")
		for i = 1, 4 do
			local p = cache .. "/item" .. i .. ".dark.png"
			local m = cache .. "/item" .. i .. ".mmd"
			helpers.write_bytes(p, helpers.MINIMAL_PNG)
			helpers.write_bytes(m, "graph LR; A-->B")
			uv.fs_utime(p, 1000 + i * 10, 1000 + i * 10)
		end

		-- Act
		local removed = outputs.prune_cache(cache, 2)

		-- Assert
		assert(removed == 2)
		assert(uv.fs_stat(cache .. "/item1.dark.png") == nil and uv.fs_stat(cache .. "/item1.mmd") == nil)
		assert(uv.fs_stat(cache .. "/item2.dark.png") == nil and uv.fs_stat(cache .. "/item2.mmd") == nil)
		assert(uv.fs_stat(cache .. "/item3.dark.png") ~= nil and uv.fs_stat(cache .. "/item3.mmd") ~= nil)
		assert(uv.fs_stat(cache .. "/item4.dark.png") ~= nil and uv.fs_stat(cache .. "/item4.mmd") ~= nil)
	end)
end)
