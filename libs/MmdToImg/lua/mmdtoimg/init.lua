local M = {}
local uv = vim.uv
local plugin_dir = vim.fs.dirname(vim.fs.dirname(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2))))
local options = {
	command = "mmdc",
	auto_render = true,
	snacks = true,
	inline_mermaid = true,
	theme = "default",
	scale = 2,
	max_png_rgba = 12 * 1024 * 1024,
	max_png_dimension = 2400,
	timeout = 120000,
}
local pending, queue, active = {}, {}, false

local function read(path)
	return table.concat(vim.fn.readfile(path), "\n")
end

function M.settings()
	return require("mmdtoimg.theme").snapshot(options, plugin_dir)
end

-- Clamp PNG scale for tall/wide diagrams so decoded RGBA fits terminal image limits.
function M.png_scale(width, height, scale, max_rgba, max_dim)
	local effective = scale or 2
	if not width or not height or width <= 0 or height <= 0 then
		return effective
	end
	local base_w = math.min(width, 800)
	local base_h = height * (base_w / width)
	if max_dim and max_dim > 0 then
		local max_side = math.max(base_w, base_h)
		if max_side * effective > max_dim then
			effective = math.min(effective, max_dim / max_side)
		end
	end
	if max_rgba and max_rgba > 0 then
		local base_rgba = base_w * base_h * 4
		if base_rgba * effective * effective > max_rgba then
			effective = math.min(effective, math.sqrt(max_rgba / base_rgba))
		end
	end
	return math.max(0.5, math.floor(effective * 100) / 100)
end

function M.refresh()
	for _, buf in ipairs(vim.api.nvim_list_bufs()) do
		if
			vim.api.nvim_buf_is_loaded(buf)
			and vim.bo[buf].filetype == "markdown"
			and vim.b[buf].snacks_image_attached
		then
			-- Refresh only Snacks' image observer, never scroll animations or other plugins.
			local group = "snacks.image.inline." .. buf
			if vim.fn.exists("#" .. group .. "#WinScrolled") == 1 then
				vim.api.nvim_exec_autocmds("WinScrolled", { group = group, buffer = buf, modeline = false })
			end
		end
	end
end

-- Resolve SVG links to themed PNGs, and invalidate Snacks' cache after changes.
function M.resolve(file, src)
	if src:match("^%a[%w+.-]*://") or not src:lower():match("%.[ps][nv]g$") then
		return
	end
	local path = vim.fs.normalize(src:sub(1, 1) == "/" and src or vim.fs.dirname(file) .. "/" .. src)
	local stem = path:match("^(.*)%.light%.png$") or path:match("^(.*)%.dark%.png$") or path:match("^(.*)%.svg$")
	if stem then
		local themed = stem .. "." .. vim.o.background .. ".png"
		if uv.fs_stat(themed) then
			path = themed
		end
	end
	local stat = uv.fs_stat(path)
	if not stat or stat.type ~= "file" then
		return
	end
	local cache = vim.fn.stdpath("cache") .. "/mmdtoimg"
	local version = vim.fn.sha256(path .. stat.mtime.sec .. stat.mtime.nsec .. stat.size):sub(1, 12)
	local cached = cache .. "/" .. version .. "-" .. vim.fs.basename(path)
	if not uv.fs_stat(cached) then
		vim.fn.mkdir(cache, "p")
		local ok = uv.fs_symlink(path, cached)
		if not ok then
			return path
		end
	end
	return cached
end

-- Attach after Snacks loads without requiring it for users who do not install it.
local snacks_resolver
function M.attach_snacks()
	local snacks = package.loaded["snacks"]
	if not options.snacks or not snacks or not snacks.did_setup then
		return
	end
	snacks.config.image.enabled = true
	local image = snacks.image
	image.config.enabled = true
	image.config.doc.enabled = true
	require("mmdtoimg.inline").setup(M, options, plugin_dir, image)
	if image.config.resolve ~= snacks_resolver or not snacks_resolver then
		local previous = image.config.resolve
		snacks_resolver = function(file, src)
			local resolved = previous and previous(file, src) or nil
			return M.resolve(file, resolved or src) or resolved
		end
		image.config.resolve = snacks_resolver
		snacks.config.image.resolve = snacks_resolver
	end
	image.setup()
	for _, buf in ipairs(vim.api.nvim_list_bufs()) do
		if vim.api.nvim_buf_is_loaded(buf) and vim.bo[buf].filetype == "markdown" then
			image.doc.attach(buf)
		end
	end
end

local run_next
local function render(job, finish)
	local temp = vim.fn.tempname()
	local settings = job.settings
	local base = job.path:gsub("%.mmd$", "")
	local function done(err)
		vim.fn.delete(temp, "rf")
		if err then
			vim.notify("MmdToImg: " .. err, vim.log.levels.ERROR)
		else
			M.refresh()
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
			local config = temp .. "/" .. theme .. ".json"
			vim.fn.writefile({ vim.json.encode(settings.themes[theme].config) }, config)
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
				local light_svg = read(temp .. "/light.svg")
				local viewbox = light_svg:match('viewBox="([^"]+)"')
				local dims = viewbox and vim.split(viewbox, "%s+", { trimempty = true }) or {}
				local png_scale = M.png_scale(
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
					vim.split(
						require("mmdtoimg.svg").combine(read(temp .. "/light.svg"), read(temp .. "/dark.svg")),
						"\n"
					),
					temp .. "/combined.svg"
				)
				require("mmdtoimg.outputs").publish(temp, base)
			end)
			done(not ok and tostring(err) or nil)
			return
		end
		local ok, err = pcall(vim.system, commands[index], { text = true, timeout = settings.timeout }, function(result)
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
		if not ok then
			done(tostring(err))
		end
	end
	step(1)
end

run_next = function()
	if active or #queue == 0 then
		return
	end
	active = true
	local job = table.remove(queue, 1)
	pending[job.path] = nil
	render(job, function(err)
		active = false
		for _, callback in ipairs(job.callbacks) do
			local ok, callback_err = pcall(callback, err)
			if not ok then
				vim.notify("MmdToImg: " .. tostring(callback_err), vim.log.levels.ERROR)
			end
		end
		run_next()
	end)
end

function M.render(path, callback, settings)
	path = vim.fs.normalize(vim.fn.fnamemodify(path or vim.api.nvim_buf_get_name(0), ":p"))
	if not path:match("%.mmd$") or vim.fn.filereadable(path) ~= 1 then
		error("MmdToImg requires an existing .mmd file: " .. path)
	end
	settings = settings or M.settings()
	local job = pending[path]
	if not job then
		job = { path = path, callbacks = {} }
		pending[path] = job
		queue[#queue + 1] = job
	end
	job.settings = settings
	if callback then
		job.callbacks[#job.callbacks + 1] = callback
	end
	run_next()
end

function M.render_all(dir, callback)
	dir = vim.fn.fnamemodify(dir or vim.fs.root(0, ".git") or uv.cwd(), ":p")
	local files = {}
	local excluded = { [".git"] = true, node_modules = true, target = true, [".cache"] = true }
	local function scan(path)
		for name, kind in vim.fs.dir(path) do
			local child = path .. "/" .. name
			if kind == "directory" and not excluded[name] then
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
		M.render(file, function(err)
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

function M.setup(opts)
	local updated = vim.tbl_extend("force", options, opts or {})
	assert(updated.theme == "default" or updated.theme == "nvim", 'theme must be "default" or "nvim"')
	options = updated
	if not options.snacks then
		local inline = package.loaded["mmdtoimg.inline"]
		if inline then
			inline.stop()
		end
	end
	vim.api.nvim_create_user_command("MmdToImg", function(args)
		M.render(args.args ~= "" and args.args or nil)
	end, { nargs = "?", complete = "file", force = true })
	vim.api.nvim_create_user_command("MmdToImgAll", function(args)
		M.render_all(args.args ~= "" and args.args or nil, function(err, count)
			if not err then
				vim.notify("MmdToImg: rendered " .. count .. " diagrams")
			end
		end)
	end, { nargs = "?", complete = "dir", force = true })
	local group = vim.api.nvim_create_augroup("MmdToImg", { clear = true })
	if options.auto_render then
		vim.api.nvim_create_autocmd("BufWritePost", {
			group = group,
			pattern = "*.mmd",
			callback = function(ev)
				M.render(ev.file)
			end,
		})
	end
	vim.api.nvim_create_autocmd({ "FocusGained", "BufEnter", "ColorScheme", "VimEnter" }, {
		group = group,
		callback = function()
			M.attach_snacks()
			M.refresh()
		end,
	})
	vim.api.nvim_create_autocmd("User", {
		group = group,
		pattern = { "LazyLoad", "VeryLazy" },
		callback = M.attach_snacks,
	})
	M.attach_snacks()
	vim.api.nvim_create_autocmd("OptionSet", {
		group = group,
		pattern = "background",
		callback = function()
			vim.schedule(M.refresh)
		end,
	})
end

return M
