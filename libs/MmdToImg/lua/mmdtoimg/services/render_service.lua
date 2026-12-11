-- Mermaid render queue, mmdc pipeline execution, and atomic output publication.
local config = require("mmdtoimg.models.config")
local png = require("mmdtoimg.models.png")
local svg = require("mmdtoimg.models.svg")

local uv = vim.uv

local RenderService = {}
RenderService.__index = RenderService

local function read_text(path)
	return table.concat(vim.fn.readfile(path), "\n")
end

-- Stage and back up the complete output set before replacing any destination.
function RenderService.publish(temp, base)
	for _, name in ipairs({ "light.png", "dark.png" }) do
		local valid, reason = png.valid_png(temp .. "/" .. name)
		assert(valid, reason)
	end
	local outputs = {}
	local token = vim.fn.sha256(vim.fn.tempname()):sub(1, 16)
	local ok, err = pcall(function()
		for _, output in ipairs({
			{ "light.png", ".light.png" },
			{ "dark.png", ".dark.png" },
			{ "combined.svg", ".svg" },
		}) do
			local destination = base .. output[2]
			local entry = {
				destination = destination,
				staged = destination .. ".mmdtoimg-" .. token,
				backup = destination .. ".mmdtoimg-backup-" .. token,
			}
			outputs[#outputs + 1] = entry
			assert(uv.fs_copyfile(temp .. "/" .. output[1], entry.staged))
			local stat, stat_err, code = uv.fs_stat(destination)
			assert(stat or code == "ENOENT", stat_err)
			if stat then
				assert(stat.type == "file", "Output is not a file: " .. destination)
				assert(uv.fs_copyfile(destination, entry.backup))
				entry.existed = true
			end
		end
		for _, entry in ipairs(outputs) do
			assert(uv.fs_rename(entry.staged, entry.destination))
			entry.published = true
		end
	end)
	local recovery = {}
	for _, entry in ipairs(outputs) do
		if not ok and entry.published then
			local restored, restore_err
			if entry.existed then
				restored, restore_err = uv.fs_rename(entry.backup, entry.destination)
			else
				restored, restore_err = uv.fs_unlink(entry.destination)
			end
			if not restored then
				recovery[#recovery + 1] = tostring(restore_err) .. "; backup retained at " .. entry.backup
				entry.keep_backup = true
			end
		end
		uv.fs_unlink(entry.staged)
		if not entry.keep_backup then
			uv.fs_unlink(entry.backup)
		end
	end
	if not ok then
		error(tostring(err) .. (#recovery > 0 and "\n" .. table.concat(recovery, "\n") or ""))
	end
end

function RenderService.new(deps)
	local self = setmetatable({}, RenderService)
	self._deps = deps or {}
	self._pending = {}
	self._queue = {}
	self._active = false
	return self
end

function RenderService:_notify(message, level)
	local notify = self._deps.notify or vim.notify
	notify(message, level)
end

function RenderService:_system(cmd, opts, on_exit)
	local system = self._deps.system or vim.system
	return system(cmd, opts, on_exit)
end

function RenderService:_execute(job, finish)
	local temp = vim.fn.tempname()
	local settings = job.settings
	local base = job.path:gsub("%.mmd$", "")
	local function done(err)
		vim.fn.delete(temp, "rf")
		if err then
			self:_notify("MmdToImg: " .. err, vim.log.levels.ERROR)
		elseif self._deps.on_rendered then
			self._deps.on_rendered()
		end
		finish(err)
	end
	local svg_commands = {}
	local png_added = false
	local function make_args(theme, ext, scale)
		local args = {
			settings.command,
			"-i",
			temp .. "/source.mmd",
			"-o",
			temp .. "/" .. theme .. "." .. ext,
			"-c",
			temp .. "/" .. theme .. ".json",
			"-b",
			settings.themes[theme].background,
		}
		if settings.puppeteer then
			vim.list_extend(args, { "-p", temp .. "/puppeteer.json" })
		end
		if ext == "png" then
			vim.list_extend(args, { "-s", tostring(scale) })
		end
		return args
	end
	local prepared, prepare_err = pcall(function()
		vim.fn.mkdir(temp, "p")
		assert(uv.fs_copyfile(job.path, temp .. "/source.mmd"))
		if settings.puppeteer then
			vim.fn.writefile(vim.split(settings.puppeteer, "\n"), temp .. "/puppeteer.json")
		end
		for _, theme in ipairs({ "light", "dark" }) do
			local cfg = temp .. "/" .. theme .. ".json"
			vim.fn.writefile({ vim.json.encode(settings.themes[theme].config) }, cfg)
			svg_commands[#svg_commands + 1] = make_args(theme, "svg")
		end
	end)
	if not prepared then
		done(tostring(prepare_err))
		return
	end
	local commands = svg_commands
	local function step(index)
		if index > #commands and not png_added then
			png_added = true
			local ok, err = pcall(function()
				local light_svg = read_text(temp .. "/light.svg")
				local viewbox = light_svg:match('viewBox="([^"]+)"')
				local dims = viewbox and vim.split(viewbox, "%s+", { trimempty = true }) or {}
				local png_scale = config.png_scale(
					tonumber(dims[3]),
					tonumber(dims[4]),
					settings.scale,
					settings.max_png_rgba,
					settings.max_png_dimension
				)
				for _, theme in ipairs({ "light", "dark" }) do
					commands[#commands + 1] = make_args(theme, "png", png_scale)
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
				RenderService.publish(temp, base)
			end)
			done(not ok and tostring(err) or nil)
			return
		end
		local ok, err = pcall(function()
			return self:_system(commands[index], { text = true, timeout = settings.timeout }, function(result)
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

function RenderService:_run_next()
	if self._active or #self._queue == 0 then
		return
	end
	self._active = true
	local job = table.remove(self._queue, 1)
	self._pending[job.path] = nil
	self:_execute(job, function(err)
		self._active = false
		for _, callback in ipairs(job.callbacks) do
			local ok, callback_err = pcall(callback, err)
			if not ok then
				self:_notify("MmdToImg: " .. tostring(callback_err), vim.log.levels.ERROR)
			end
		end
		self:_run_next()
	end)
end

function RenderService:render(path, callback, settings)
	path = vim.fs.normalize(vim.fn.fnamemodify(path or vim.api.nvim_buf_get_name(0), ":p"))
	if not path:match("%.mmd$") or vim.fn.filereadable(path) ~= 1 then
		error("MmdToImg requires an existing .mmd file: " .. path)
	end
	settings = settings or assert(self._deps.get_settings, "get_settings dependency is required")()
	local job = self._pending[path]
	if not job then
		job = { path = path, callbacks = {} }
		self._pending[path] = job
		self._queue[#self._queue + 1] = job
	end
	job.settings = settings
	if callback then
		job.callbacks[#job.callbacks + 1] = callback
	end
	self:_run_next()
end

function RenderService:render_all(dir, callback)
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
end

return RenderService
