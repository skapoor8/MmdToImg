-- Stateful Mermaid render queue with priority scheduling, bounded concurrency, and mmdc execution.
local config = require("mmdtoimg.config")
local mmdc = require("mmdtoimg.utils.mmdc")
local outputs = require("mmdtoimg.utils.outputs")
local svg = require("mmdtoimg.utils.svg")
local Service = require("mmdtoimg.services.service")

local uv = vim.uv

local function read_text(path)
	return table.concat(vim.fn.readfile(path), "\n")
end

local function format_exit_error(result)
	return (result.stderr ~= "" and result.stderr or result.stdout or "Mermaid failed")
		.. " (exit "
		.. result.code
		.. ")"
end

local function run_batch(system, commands, timeout, on_done)
	local remaining = #commands
	if remaining == 0 then
		on_done(nil)
		return
	end
	local failed_err = nil
	local finished = false
	for _, cmd in ipairs(commands) do
		local ok, spawn_err = pcall(function()
			return system(cmd, { text = true, timeout = timeout }, function(result)
				vim.schedule(function()
					if finished then
						return
					end
					if result.code ~= 0 and not failed_err then
						failed_err = format_exit_error(result)
					end
					remaining = remaining - 1
					if remaining == 0 then
						finished = true
						on_done(failed_err)
					end
				end)
			end)
		end)
		if not ok then
			if not failed_err then
				failed_err = tostring(spawn_err)
			end
			remaining = remaining - 1
			if remaining == 0 and not finished then
				finished = true
				on_done(failed_err)
			end
		end
	end
end

local function execute_job(self, job, finish)
	local temp = vim.fn.tempname()
	local settings = job.settings
	local base = job.path:gsub("%.mmd$", "")
	local system = self.deps.system or vim.system
	local variant = job.variant
	local themes = variant and { variant } or { "light", "dark" }

	local function done(err)
		vim.fn.delete(temp, "rf")
		if err then
			self:emit("error", err)
		else
			self:emit("rendered", job.path)
		end
		finish(err)
	end

	local svg_commands = {}
	local prepared, prepare_err = pcall(function()
		vim.fn.mkdir(temp, "p")
		assert(uv.fs_copyfile(job.path, temp .. "/source.mmd"))
		if settings.puppeteer then
			vim.fn.writefile(vim.split(settings.puppeteer, "\n"), temp .. "/puppeteer.json")
		end
		for _, theme in ipairs(themes) do
			local cfg = temp .. "/" .. theme .. ".json"
			vim.fn.writefile({ vim.json.encode(settings.themes[theme].config) }, cfg)
			svg_commands[#svg_commands + 1] = mmdc.build_args(settings, temp, theme, "svg")
		end
	end)
	if not prepared then
		done(tostring(prepare_err))
		return
	end

	run_batch(system, svg_commands, settings.timeout, function(svg_err)
		if svg_err then
			done(svg_err)
			return
		end
		local png_commands = {}
		local scale_ok, scale_err = pcall(function()
			local ref_theme = variant or "light"
			local scale = mmdc.scale_from_svg(read_text(temp .. "/" .. ref_theme .. ".svg"), settings)
			for _, theme in ipairs(themes) do
				png_commands[#png_commands + 1] = mmdc.build_args(settings, temp, theme, "png", scale)
			end
		end)
		if not scale_ok then
			done(tostring(scale_err))
			return
		end

		run_batch(system, png_commands, settings.timeout, function(png_err)
			if png_err then
				done(png_err)
				return
			end
			local pub_ok, pub_err = pcall(function()
				if variant then
					outputs.publish_png(temp .. "/" .. variant .. ".png", base .. "." .. variant .. ".png")
				else
					vim.fn.writefile(
						vim.split(svg.combine(read_text(temp .. "/light.svg"), read_text(temp .. "/dark.svg")), "\n"),
						temp .. "/combined.svg"
					)
					outputs.publish(temp, base)
				end
			end)
			done(not pub_ok and tostring(pub_err) or nil)
		end)
	end)
end

local function max_concurrency(self, settings)
	local configured = (settings and settings.max_concurrency)
		or (self.deps.get_max_concurrency and self.deps.get_max_concurrency())
		or config.defaults.max_concurrency
	return math.max(1, math.floor(tonumber(configured) or 1))
end

local function insert_by_priority(queue, job)
	if job.priority then
		local pos = 1
		while pos <= #queue and queue[pos].priority do
			pos = pos + 1
		end
		table.insert(queue, pos, job)
	else
		queue[#queue + 1] = job
	end
end

local function promote_job(queue, job)
	if job.priority then
		return
	end
	job.priority = true
	for idx, item in ipairs(queue) do
		if item == job then
			table.remove(queue, idx)
			break
		end
	end
	insert_by_priority(queue, job)
end

local function run_next(self)
	while #self.state.queue > 0 do
		local next_job = self.state.queue[1]
		local limit = max_concurrency(self, next_job.settings)
		if self.state.active >= limit then
			return
		end
		local job = table.remove(self.state.queue, 1)
		self.state.pending[job.key] = nil
		self.state.active = self.state.active + 1
		execute_job(self, job, function(err)
			self.state.active = self.state.active - 1
			for _, callback in ipairs(job.callbacks) do
				local ok, callback_err = pcall(callback, err)
				if not ok then
					self:emit("error", tostring(callback_err))
				end
			end
			run_next(self)
		end)
	end
end

return Service.define({
	name = "RenderService",
	initial_state = function()
		return {
			active = 0,
			queue = {},
			pending = {},
		}
	end,
	methods = {
		render = function(self, path, callback, settings, opts)
			opts = opts or {}
			path = vim.fs.normalize(vim.fn.fnamemodify(path or vim.api.nvim_buf_get_name(0), ":p"))
			if not path:match("%.mmd$") or vim.fn.filereadable(path) ~= 1 then
				error("MmdToImg requires an existing .mmd file: " .. path)
			end
			settings = settings or assert(self.deps.get_settings, "get_settings dependency is required")()
			local variant = opts.variant
			local job_key = variant and (path .. "::" .. variant) or path
			local job = self.state.pending[job_key]
			if not job then
				job = {
					key = job_key,
					path = path,
					variant = variant,
					priority = opts.priority == true,
					callbacks = {},
				}
				self.state.pending[job_key] = job
				insert_by_priority(self.state.queue, job)
			elseif opts.priority == true then
				promote_job(self.state.queue, job)
			end
			job.settings = settings
			if callback then
				job.callbacks[#job.callbacks + 1] = callback
			end
			run_next(self)
		end,

		render_all = function(self, dir, callback)
			dir = vim.fn.fnamemodify(dir or vim.fs.root(0, ".git") or uv.cwd(), ":p")
			local files = {}
			local function scan(path)
				for name, kind in vim.fs.dir(path) do
					local child = path .. "/" .. name
					if kind == "directory" and not config.EXCLUDED_DIRS[name] then
						scan(child)
					elseif kind == "file" and name:match("%.mmd$") then
						files[#files + 1] = child
					end
				end
			end
			scan(dir)
			table.sort(files)
			local remaining, failures = #files, {}
			if remaining == 0 then
				if callback then
					callback(nil, 0)
				end
				return
			end
			for _, file in ipairs(files) do
				self:render(file, function(err)
					if err then
						failures[#failures + 1] = file .. ": " .. err
					end
					remaining = remaining - 1
					if remaining == 0 and callback then
						callback(#failures > 0 and table.concat(failures, "\n") or nil, #files)
					end
				end)
			end
		end,
	},
})
