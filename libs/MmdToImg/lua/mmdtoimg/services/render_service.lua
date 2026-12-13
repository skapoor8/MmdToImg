-- Stateful Mermaid render queue and asynchronous mmdc pipeline service.
local config = require("mmdtoimg.config")
local mmdc = require("mmdtoimg.utils.mmdc")
local outputs = require("mmdtoimg.utils.outputs")
local svg = require("mmdtoimg.utils.svg")
local Service = require("mmdtoimg.services.service")

local uv = vim.uv

local function read_text(path)
	return table.concat(vim.fn.readfile(path), "\n")
end

local function execute_job(self, job, finish)
	local temp = vim.fn.tempname()
	local settings = job.settings
	local base = job.path:gsub("%.mmd$", "")
	local system = self.deps.system or vim.system

	local function done(err)
		vim.fn.delete(temp, "rf")
		if err then
			self:emit("error", err)
		else
			self:emit("rendered", job.path)
		end
		finish(err)
	end

	local commands = {}
	local png_added = false
	local prepared, prepare_err = pcall(function()
		vim.fn.mkdir(temp, "p")
		assert(uv.fs_copyfile(job.path, temp .. "/source.mmd"))
		if settings.puppeteer then
			vim.fn.writefile(vim.split(settings.puppeteer, "\n"), temp .. "/puppeteer.json")
		end
		for _, theme in ipairs({ "light", "dark" }) do
			local cfg = temp .. "/" .. theme .. ".json"
			vim.fn.writefile({ vim.json.encode(settings.themes[theme].config) }, cfg)
			commands[#commands + 1] = mmdc.build_args(settings, temp, theme, "svg")
		end
	end)
	if not prepared then
		done(tostring(prepare_err))
		return
	end

	local function step(index)
		if index > #commands and not png_added then
			png_added = true
			local ok, err = pcall(function()
				local scale = mmdc.scale_from_svg(read_text(temp .. "/light.svg"), settings)
				for _, theme in ipairs({ "light", "dark" }) do
					commands[#commands + 1] = mmdc.build_args(settings, temp, theme, "png", scale)
				end
			end)
			if not ok then
				done(tostring(err))
				return
			end
		end
		if index > #commands then
			local ok, err = pcall(function()
				vim.fn.writefile(
					vim.split(svg.combine(read_text(temp .. "/light.svg"), read_text(temp .. "/dark.svg")), "\n"),
					temp .. "/combined.svg"
				)
				outputs.publish(temp, base)
			end)
			done(not ok and tostring(err) or nil)
			return
		end
		local ok, err = pcall(function()
			return system(commands[index], { text = true, timeout = settings.timeout }, function(result)
				vim.schedule(function()
					if result.code ~= 0 then
						done(
							(result.stderr ~= "" and result.stderr or result.stdout or "Mermaid failed")
								.. " (exit "
								.. result.code
								.. ")"
						)
					else
						step(index + 1)
					end
				end)
			end)
		end)
		if not ok then
			done(tostring(err))
		end
	end
	step(1)
end

local function run_next(self)
	if self.state.active or #self.state.queue == 0 then
		return
	end
	self.state.active = true
	local job = table.remove(self.state.queue, 1)
	self.state.pending[job.path] = nil
	execute_job(self, job, function(err)
		self.state.active = false
		for _, callback in ipairs(job.callbacks) do
			local ok, callback_err = pcall(callback, err)
			if not ok then
				self:emit("error", tostring(callback_err))
			end
		end
		run_next(self)
	end)
end

return Service.define({
	name = "RenderService",
	initial_state = function()
		return {
			active = false,
			queue = {},
			pending = {},
		}
	end,
	methods = {
		render = function(self, path, callback, settings)
			path = vim.fs.normalize(vim.fn.fnamemodify(path or vim.api.nvim_buf_get_name(0), ":p"))
			if not path:match("%.mmd$") or vim.fn.filereadable(path) ~= 1 then
				error("MmdToImg requires an existing .mmd file: " .. path)
			end
			settings = settings or assert(self.deps.get_settings, "get_settings dependency is required")()
			local job = self.state.pending[path]
			if not job then
				job = { path = path, callbacks = {} }
				self.state.pending[path] = job
				self.state.queue[#self.state.queue + 1] = job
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
