local bdd = require("tests.bdd")
local helpers = require("tests.helpers")
local config = require("mmdtoimg.models.config")
local theme_service = require("mmdtoimg.services.theme_service")
local RenderService = require("mmdtoimg.services.render_service")

bdd.describe("Given RenderService queued jobs", function()
	-- fixtures ------------------------------------------------------------------

	local root = vim.uv.cwd()
	local temp
	local source
	local inputs
	local notices
	local service
	local fixture_svg =
		[[<svg id="my-svg" viewBox="0 0 10 10"><style>#my-svg #actor0 { fill: #abcdef; }</style><g id="actor0"/></svg>]]

	bdd.before_each(function()
		temp = vim.fn.tempname()
		vim.fn.mkdir(temp, "p")
		source = temp .. "/diagram.mmd"
		vim.fn.writefile({ "OLD" }, source)
		inputs = {}
		notices = {}
		local options = config.merge(config.defaults(), { snacks = false, auto_render = false, command = "fixture" })
		service = RenderService.new({
			get_settings = function()
				return theme_service.snapshot(options, root)
			end,
			notify = function(msg)
				notices[#notices + 1] = msg
			end,
			system = function(args, _, callback)
				inputs[#inputs + 1] = table.concat(vim.fn.readfile(args[3]), "\n")
				local cfg = vim.json.decode(table.concat(vim.fn.readfile(args[7]), "\n"))
				assert(cfg.theme == "base")
				if args[5]:match("%.svg$") then
					vim.fn.writefile({ fixture_svg }, args[5])
				else
					helpers.write_bytes(args[5], helpers.TINY_PNG .. inputs[#inputs])
				end
				if #inputs == 1 then
					vim.fn.writefile({ "NEW" }, source)
				end
				callback({ code = 0, stdout = "", stderr = "" })
			end,
		})
	end)

	bdd.after_each(function()
		vim.fn.delete(temp, "rf")
	end)

	-- tests ---------------------------------------------------------------------

	bdd.it("when the source file changes mid-render, then all four variants read one source snapshot", function()
		-- Arrange
		local done = false

		-- Act
		service:render(source, function(failure)
			assert(not failure, failure)
			done = true
		end)
		assert(vim.wait(2000, function()
			return done
		end))

		-- Assert
		assert(#inputs == 4)
		for _, input in ipairs(inputs) do
			assert(input == "OLD", "All variants must read one source snapshot")
		end
	end)

	bdd.it(
		"when a queued source is deleted before execution, then it reports an error without wedging later jobs",
		function()
			-- Arrange
			local queued = temp .. "/queued.mmd"
			vim.fn.writefile({ "QUEUED" }, queued)
			local completed, failed = 0, false

			-- Act
			service:render(source, function(failure)
				assert(not failure)
				completed = completed + 1
			end)
			service:render(queued, function(failure)
				failed = failure ~= nil
				completed = completed + 1
			end)
			service:render(source, function(failure)
				assert(not failure)
				completed = completed + 1
			end)
			vim.fn.delete(queued)
			assert(vim.wait(2000, function()
				return completed == 3
			end))

			-- Assert
			assert(failed, "Missing queued source must report an error")
			assert(#notices >= 1)
		end
	)
end)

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
		local ok = pcall(RenderService.publish, staging, base)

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
		local ok = pcall(RenderService.publish, staging, base)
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
		local ok = pcall(RenderService.publish, staging, base)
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
		local ok = pcall(RenderService.publish, staging, fresh)
		uv.fs_rename = original_rename

		-- Assert
		assert(not ok and not uv.fs_stat(fresh .. ".light.png"), "Rollback left a newly created output")
		for name in vim.fs.dir(temp) do
			assert(not name:find("mmdtoimg", 1, true), "Staging or backup file leaked")
		end
	end)
end)
