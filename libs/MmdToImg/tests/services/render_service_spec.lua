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
		local options = config.merge(nil, {
			snacks = false,
			auto_render = false,
			command = "fixture",
			max_concurrency = 1,
		})
		service = RenderService.new({
			get_settings = function()
				return theme.snapshot(options, root)
			end,
			get_max_concurrency = function()
				return options.max_concurrency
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

	bdd.it("when variant is specified for inline mode, then only that theme SVG and PNG run and publish", function()
		-- Arrange
		local done = false

		-- Act
		service:render(source, function(failure)
			assert(not failure, failure)
			done = true
		end, nil, { variant = "dark", priority = true })
		assert(vim.wait(2000, function()
			return done
		end))

		-- Assert
		assert(#inputs == 2, "Active-variant inline render must spawn 2 mmdc calls, not 4 (got " .. #inputs .. ")")
		assert(vim.fn.filereadable(temp .. "/diagram.dark.png") == 1)
		assert(vim.fn.filereadable(temp .. "/diagram.light.png") == 0)
		assert(vim.fn.filereadable(temp .. "/diagram.svg") == 0)
	end)

	bdd.it("when priority jobs arrive behind queued background jobs, then priority jobs jump to the front", function()
		-- Arrange
		local a = temp .. "/a.mmd"
		local b = temp .. "/b.mmd"
		local c = temp .. "/c.mmd"
		vim.fn.writefile({ "A" }, a)
		vim.fn.writefile({ "B" }, b)
		vim.fn.writefile({ "C" }, c)
		local started_order = {}
		local deferred = {}
		local opts = config.merge(nil, { command = "fixture", max_concurrency = 1 })
		local prio_service = RenderService.new({
			get_settings = function()
				return theme.snapshot(opts, root)
			end,
			get_max_concurrency = function()
				return 1
			end,
			system = function(args, _, callback)
				local src_text = table.concat(vim.fn.readfile(args[3]), "\n")
				if args[5]:match("%.svg$") then
					started_order[#started_order + 1] = src_text
					vim.fn.writefile({ fixture_svg }, args[5])
				else
					helpers.write_bytes(args[5], helpers.TINY_PNG)
				end
				deferred[#deferred + 1] = function()
					callback({ code = 0, stdout = "", stderr = "" })
				end
			end,
		})
		local finished = 0
		local on_done = function(err)
			assert(not err, err)
			finished = finished + 1
		end

		-- Act: A starts immediately, B queues normally, C queues with priority = true
		prio_service:render(a, on_done, nil, { variant = "dark", priority = false })
		prio_service:render(b, on_done, nil, { variant = "dark", priority = false })
		prio_service:render(c, on_done, nil, { variant = "dark", priority = true })

		-- Drain deferred callbacks step by step
		local safety = 0
		while finished < 3 and safety < 50 do
			safety = safety + 1
			local fn = table.remove(deferred, 1)
			if fn then
				fn()
			end
			vim.wait(20, function()
				return #deferred > 0 or finished == 3
			end)
		end

		-- Assert
		assert(finished == 3)
		assert(vim.deep_equal(started_order, { "A", "C", "B" }), "Priority job C must run before background job B")
	end)

	bdd.it("when max_concurrency is greater than 1, then multiple jobs execute concurrently up to the cap", function()
		-- Arrange
		local files = {}
		for i = 1, 3 do
			files[i] = temp .. "/job" .. i .. ".mmd"
			vim.fn.writefile({ "JOB" .. i }, files[i])
		end
		local max_seen = 0
		local pending_cbs = {}
		local opts = config.merge(nil, { command = "fixture", max_concurrency = 2 })
		local concurrent_service = RenderService.new({
			get_settings = function()
				return theme.snapshot(opts, root)
			end,
			get_max_concurrency = function()
				return 2
			end,
			system = function(args, _, callback)
				if args[5]:match("%.svg$") then
					vim.fn.writefile({ fixture_svg }, args[5])
				else
					helpers.write_bytes(args[5], helpers.TINY_PNG)
				end
				pending_cbs[#pending_cbs + 1] = function()
					callback({ code = 0, stdout = "", stderr = "" })
				end
			end,
		})
		local done_count = 0

		-- Act
		for _, path in ipairs(files) do
			concurrent_service:render(path, function(err)
				assert(not err, err)
				done_count = done_count + 1
			end, nil, { variant = "dark" })
			max_seen = math.max(max_seen, concurrent_service.state.active)
		end

		-- Assert bounded concurrency cap
		assert(max_seen == 2, "Expected 2 concurrent active workers, got " .. tostring(max_seen))
		assert(#concurrent_service.state.queue == 1, "Third job must wait in queue until a worker frees")

		-- Drain remaining work
		local safety = 0
		while done_count < 3 and safety < 50 do
			safety = safety + 1
			local fn = table.remove(pending_cbs, 1)
			if fn then
				fn()
			end
			vim.wait(20, function()
				return #pending_cbs > 0 or done_count == 3
			end)
		end
		assert(done_count == 3 and concurrent_service.state.active == 0)
	end)
end)
