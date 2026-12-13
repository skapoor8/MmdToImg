local bdd = require("tests.bdd")
local helpers = require("tests.helpers")
local config = require("mmdtoimg.config")
local theme = require("mmdtoimg.utils.theme")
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
		local options = config.merge(nil, { snacks = false, auto_render = false, command = "fixture" })
		service = RenderService.new({
			get_settings = function()
				return theme.snapshot(options, root)
			end,
			on_error = function(msg)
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
