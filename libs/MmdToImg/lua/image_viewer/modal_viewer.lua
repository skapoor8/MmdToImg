-- Interactive zoom and pan floating modal subcomponent for image_viewer.
local Cropper = require("image_viewer.cropper")
local Viewport = require("image_viewer.viewport")

local M = {}
M.__index = M

local modal_ns = vim.api.nvim_create_namespace("image_viewer.modal")
local PLACEHOLDER = vim.fn.nr2char(0x10EEEE)

-- stylua: ignore
local DIACRITICS = vim.split(
	"0305,030D,030E,0310,0312,033D,033E,033F,0346,034A,034B,034C,0350,0351,0352,0357,035B,0363,0364,0365,0366,0367,0368,0369,036A,036B,036C,036D,036E,036F,0483,0484,0485,0486,0487,0592,0593,0594,0595,0597,0598,0599,059C,059D,059E,059F,05A0,05A1,05A8,05A9,05AB,05AC,05AF,05C4,0610,0611,0612,0613,0614,0615,0616,0617,0657,0658,0659,065A,065B,065D,065E,06D6,06D7,06D8,06D9,06DA,06DB,06DC,06DF,06E0,06E1,06E2,06E4,06E7,06E8,06EB,06EC,0730,0732,0733,0735,0736,073A,073D,073F,0740,0741,0743,0745,0747,0749,074A,07EB,07EC,07ED,07EE,07EF,07F0,07F1,07F3,0816,0817,0818,0819,081B,081C,081D,081E,081F,0820,0821,0822,0823,0825,0826,0827,0829,082A,082B,082C,082D,0951,0953,0954,0F82,0F83,0F86,0F87,135D,135E,135F,17DD,193A,1A17,1A75,1A76,1A77,1A78,1A79,1A7A,1A7B,1A7C,1B6B,1B6D,1B6E,1B6F,1B70,1B71,1B72,1B73,1CD0,1CD1,1CD2,1CDA,1CDB,1CE0,1DC0,1DC1,1DC3,1DC4,1DC5,1DC6,1DC7,1DC8,1DC9,1DCB,1DCC,1DD1,1DD2,1DD3,1DD4,1DD5,1DD6,1DD7,1DD8,1DD9,1DDA,1DDB,1DDC,1DDD,1DDE,1DDF,1DE0,1DE1,1DE2,1DE3,1DE4,1DE5,1DE6,1DFE,20D0,20D1,20D4,20D5,20D6,20D7,20DB,20DC,20E1,20E7,20E9,20F0,2CEF,2CF0,2CF1,2DE0,2DE1,2DE2,2DE3,2DE4,2DE5,2DE6,2DE7,2DE8,2DE9,2DEA,2DEB,2DEC,2DED,2DEE,2DEF,2DF0,2DF1,2DF2,2DF3,2DF4,2DF5,2DF6,2DF7,2DF8,2DF9,2DFA,2DFB,2DFC,2DFD,2DFE,2DFF,A66F,A67C,A67D,A6F0,A6F1,A8E0,A8E1,A8E2,A8E3,A8E4,A8E5,A8E6,A8E7,A8E8,A8E9,A8EA,A8EB,A8EC,A8ED,A8EE,A8EF,A8F0,A8F1,AAB0,AAB2,AAB3,AAB7,AAB8,AABE,AABF,AAC1,FE20,FE21,FE22,FE23,FE24,FE25,FE26,10A0F,10A38,1D185,1D186,1D187,1D188,1D189,1D1AA,1D1AB,1D1AC,1D1AD,1D242,1D243,1D244",
	","
)

local POSITIONS = setmetatable({}, {
	__index = function(tbl, k)
		local hex = DIACRITICS[k]
		if not hex then
			return ""
		end
		local ch = vim.fn.nr2char(tonumber(hex, 16))
		tbl[k] = ch
		return ch
	end,
})

local FOOTER_HINT = " [+/-] zoom  [hjkl/arrows] pan  [HJKL] fast pan  [0/f] fit  [1] 100%  [q/Esc] close "
local next_modal_id = 0
local next_placement_id = 9000
local next_local_img_id = 50000

local function float_geometry()
	local cols = math.max(20, vim.o.columns or 80)
	local lines = math.max(10, vim.o.lines or 24)
	local width = math.max(20, math.min(cols - 4, math.floor(cols * 0.92)))
	local height = math.max(8, math.min(lines - 4, math.floor(lines * 0.86)))
	local row = math.max(0, math.floor((lines - height - 2) / 2))
	local col = math.max(0, math.floor((cols - width - 2) / 2))
	return width, height, row, col
end

local function close_placement(placement)
	if not placement then
		return
	end
	local img = placement.img
	if type(placement.close) == "function" then
		placement:close()
	end
	if img and img.sent and (not img.placements or next(img.placements) == nil) then
		img.sent = false
	end
end

local function set_blank_lines(buf, count)
	if not vim.api.nvim_buf_is_valid(buf) then
		return
	end
	local lines = {}
	for i = 1, math.max(1, count) do
		lines[i] = ""
	end
	vim.bo[buf].modifiable = true
	vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
	vim.bo[buf].modifiable = false
end

local function set_status_lines(buf, status_lines)
	if not vim.api.nvim_buf_is_valid(buf) then
		return
	end
	vim.api.nvim_buf_clear_namespace(buf, modal_ns, 0, -1)
	vim.bo[buf].modifiable = true
	vim.api.nvim_buf_set_lines(buf, 0, -1, false, status_lines)
	vim.bo[buf].modifiable = false
end

local function render_placeholder_grid(buf, img_id, pid, rect, view_cols, view_rows)
	if not vim.api.nvim_buf_is_valid(buf) then
		return
	end
	local hl = "ImageViewerModal" .. tostring(pid)
	vim.api.nvim_set_hl(0, hl, {
		fg = img_id,
		sp = pid,
		bg = "NONE",
		nocombine = true,
	})
	set_blank_lines(buf, view_rows)
	vim.api.nvim_buf_clear_namespace(buf, modal_ns, 0, -1)

	local grid_h = math.min(#DIACRITICS, rect.dst_rows)
	local grid_w = math.min(#DIACRITICS, rect.dst_cols)
	local pad_top = math.max(0, math.floor((view_rows - grid_h) / 2))
	local pad_left = math.max(0, math.floor((view_cols - grid_w) / 2))

	for r = 1, grid_h do
		local row_chunks = {}
		for c = 1, grid_w do
			row_chunks[#row_chunks + 1] = PLACEHOLDER
			row_chunks[#row_chunks + 1] = POSITIONS[r]
			row_chunks[#row_chunks + 1] = POSITIONS[c]
		end
		local line_idx = math.min(view_rows - 1, pad_top + r - 1)
		vim.api.nvim_buf_set_extmark(buf, modal_ns, line_idx, 0, {
			virt_text = { { table.concat(row_chunks), hl } },
			virt_text_pos = "overlay",
			virt_text_win_col = pad_left,
			undo_restore = false,
			strict = false,
		})
	end
end

local function release_kitty_image(active)
	local terminal = active.backend and active.backend.terminal or nil
	if active.kitty_img and active.kitty_pid then
		local img = active.kitty_img
		local pid = active.kitty_pid
		if terminal and type(terminal.request) == "function" then
			terminal.request({ a = "d", d = "i", i = img.id, p = pid })
		end
		if img.placements then
			img.placements[pid] = nil
		end
		if not img.placements or next(img.placements) == nil then
			if terminal and type(terminal.request) == "function" then
				terminal.request({ a = "d", d = "i", i = img.id })
			end
			img.sent = false
		end
	end
	active.kitty_img = nil
	active.kitty_pid = nil
	active.kitty_grid_key = nil
end

local function acquire_kitty_image(active, png_path)
	local backend = active.backend
	local terminal = backend and backend.terminal or nil
	next_placement_id = next_placement_id + 1
	local pid = next_placement_id

	if backend and backend.image and type(backend.image.new) == "function" then
		local img = backend.image.new(png_path)
		img.placements = img.placements or {}
		local proxy = { id = pid, img = img, update = function() end }
		img.placements[pid] = proxy
		if not img.sent then
			if type(img.send) == "function" then
				img:send()
			elseif terminal and type(terminal.request) == "function" then
				img.sent = true
				terminal.request({ t = "f", i = img.id, f = 100, data = vim.base64.encode(png_path) })
			end
		end
		return img, pid
	end

	next_local_img_id = next_local_img_id + 1
	local img = {
		id = next_local_img_id,
		src = png_path,
		sent = true,
		placements = {},
	}
	img.placements[pid] = true
	if terminal and type(terminal.request) == "function" then
		terminal.request({ t = "f", i = img.id, f = 100, data = vim.base64.encode(png_path) })
	end
	return img, pid
end

function M.new(deps)
	deps = deps or {}
	local self = setmetatable({}, M)
	self.deps = deps
	self.viewport = deps.viewport or Viewport
	self.cropper = deps.cropper or Cropper
	self.active = nil
	return self
end

function M:_options()
	if type(self.deps.get_options) == "function" then
		return self.deps.get_options() or {}
	end
	return {}
end

function M:_backend(spec)
	if spec and spec.backend then
		return spec.backend
	end
	if type(self.deps.get_backend) == "function" then
		return self.deps.get_backend()
	end
	return nil
end

function M:_update_chrome(active)
	if not active or active.closed or not vim.api.nvim_win_is_valid(active.win) then
		return
	end
	local status = active.vp and self.viewport.status(active.vp) or nil
	local suffix
	if status then
		suffix = string.format(" (%d%%)", status.zoom_pct)
		if active.loading_hires then
			suffix = suffix .. " [loading hi-res...]"
		end
	elseif active.loading_hires then
		suffix = " [loading...]"
	else
		suffix = ""
	end
	local title = string.format(" Image Viewer: %s%s ", active.label or "Diagram", suffix)
	local footer = active.footer_error and (" Error: " .. active.footer_error .. " | [q/Esc] close ") or FOOTER_HINT
	active.title = title
	active.footer = footer
	pcall(vim.api.nvim_win_set_config, active.win, {
		title = title,
		title_pos = "center",
		footer = footer,
		footer_pos = "center",
	})
end

function M:_render_magick(active, rect)
	if active.magick_running then
		active.magick_pending = true
		return
	end
	local opts = self:_options()
	local cache_dir = opts.cache_dir or (vim.fn.stdpath("cache") .. "/image_viewer")
	vim.fn.mkdir(cache_dir, "p")
	active.magick_seq = active.magick_seq + 1
	local out_png = cache_dir .. "/crop-" .. tostring(active.id) .. "-" .. tostring(active.magick_seq) .. ".png"
	local target_px_w = math.max(1, math.floor(rect.dst_cols * active.cell_w + 0.5))
	local target_px_h = math.max(1, math.floor(rect.dst_rows * active.cell_h + 0.5))
	local args = self.cropper.magick_args(active.png_path, out_png, rect, active.bg_hex, target_px_w, target_px_h)
	local system = self.deps.system or vim.system
	active.magick_running = true

	local function on_done(result)
		vim.schedule(function()
			active.magick_running = false
			if active.closed then
				pcall(vim.fn.delete, out_png)
				return
			end
			if not result or result.code ~= 0 then
				pcall(vim.fn.delete, out_png)
				local msg = result and (result.stderr ~= "" and result.stderr or result.stdout) or "magick failed"
				active.footer_error = vim.trim(tostring(msg)):gsub("\n.*", "")
				self:_update_chrome(active)
			else
				active.footer_error = nil
				local previous_file = active.magick_file
				close_placement(active.magick_placement)
				active.magick_placement = nil
				if previous_file and previous_file ~= out_png then
					pcall(vim.fn.delete, previous_file)
				end
				active.magick_file = out_png
				if active.backend and active.backend.placement and type(active.backend.placement.new) == "function" then
					set_blank_lines(active.buf, active.view_rows)
					active.magick_placement = active.backend.placement.new(active.buf, out_png, {
						pos = { 1, 0 },
						inline = false,
						max_width = active.view_cols,
						max_height = active.view_rows,
					})
				end
				self:_update_chrome(active)
			end
			if active.magick_pending then
				active.magick_pending = false
				if active.vp then
					self:_render_magick(active, self.viewport.crop_rect(active.vp))
				end
			end
		end)
	end

	local ok, err = pcall(system, args, { text = true, timeout = 15000 }, on_done)
	if not ok then
		on_done({ code = 1, stderr = tostring(err), stdout = "" })
	end
end

function M:_render_active(active)
	if not active or active.closed or not active.vp or not active.png_path then
		return
	end
	local rect = self.viewport.crop_rect(active.vp)
	active.last_rect = rect
	self:_update_chrome(active)

	if active.crop_backend == "kitty" then
		if not active.kitty_img or active.kitty_img.src ~= active.png_path then
			release_kitty_image(active)
			active.kitty_img, active.kitty_pid = acquire_kitty_image(active, active.png_path)
		end
		local terminal = active.backend and active.backend.terminal or nil
		local req = self.cropper.kitty_request(active.kitty_img.id, active.kitty_pid, rect)
		active.last_kitty_request = req
		if terminal and type(terminal.request) == "function" then
			terminal.request(req)
		end
		local grid_key = string.format(
			"%s:%s:%d:%d:%d:%d",
			tostring(active.kitty_img.id),
			tostring(active.kitty_pid),
			rect.dst_cols,
			rect.dst_rows,
			active.view_cols,
			active.view_rows
		)
		if active.kitty_grid_key ~= grid_key then
			active.kitty_grid_key = grid_key
			render_placeholder_grid(
				active.buf,
				active.kitty_img.id,
				active.kitty_pid,
				rect,
				active.view_cols,
				active.view_rows
			)
		end
	else
		self:_render_magick(active, rect)
	end
end

function M:set_image(png_path)
	local active = self.active
	if not active or active.closed then
		return false
	end
	local img_w, img_h = self.cropper.read_png_dimensions(png_path)
	if not img_w or not img_h then
		return false, img_h
	end
	local opts = self:_options()
	active.png_path = png_path
	active.footer_error = nil
	if active.vp then
		active.vp = self.viewport.set_image_size(active.vp, img_w, img_h)
	else
		active.vp = self.viewport.new(img_w, img_h, active.view_cols, active.view_rows, active.cell_w, active.cell_h, {
			max_zoom = opts.max_zoom or 8,
		})
	end
	self:_render_active(active)
	return true
end

function M:_bind_keys(active)
	local buf = active.buf
	local function map(lhs, fn, desc)
		vim.keymap.set("n", lhs, fn, { buffer = buf, silent = true, nowait = true, desc = desc })
	end
	map("+", function()
		active.handle:zoom_in()
	end, "ImageViewer: zoom in")
	map("=", function()
		active.handle:zoom_in()
	end, "ImageViewer: zoom in")
	map("<C-=>", function()
		active.handle:zoom_in()
	end, "ImageViewer: zoom in")
	map("-", function()
		active.handle:zoom_out()
	end, "ImageViewer: zoom out")
	map("_", function()
		active.handle:zoom_out()
	end, "ImageViewer: zoom out")
	map("h", function()
		active.handle:pan(-0.15, 0)
	end, "ImageViewer: pan left")
	map("<Left>", function()
		active.handle:pan(-0.15, 0)
	end, "ImageViewer: pan left")
	map("l", function()
		active.handle:pan(0.15, 0)
	end, "ImageViewer: pan right")
	map("<Right>", function()
		active.handle:pan(0.15, 0)
	end, "ImageViewer: pan right")
	map("k", function()
		active.handle:pan(0, -0.15)
	end, "ImageViewer: pan up")
	map("<Up>", function()
		active.handle:pan(0, -0.15)
	end, "ImageViewer: pan up")
	map("j", function()
		active.handle:pan(0, 0.15)
	end, "ImageViewer: pan down")
	map("<Down>", function()
		active.handle:pan(0, 0.15)
	end, "ImageViewer: pan down")
	map("H", function()
		active.handle:pan(-0.4, 0)
	end, "ImageViewer: fast pan left")
	map("L", function()
		active.handle:pan(0.4, 0)
	end, "ImageViewer: fast pan right")
	map("K", function()
		active.handle:pan(0, -0.4)
	end, "ImageViewer: fast pan up")
	map("J", function()
		active.handle:pan(0, 0.4)
	end, "ImageViewer: fast pan down")
	map("0", function()
		active.handle:reset()
	end, "ImageViewer: fit to window")
	map("f", function()
		active.handle:reset()
	end, "ImageViewer: fit to window")
	map("1", function()
		active.handle:actual()
	end, "ImageViewer: actual 1:1 pixel scale")
	map("q", function()
		active.handle:close()
	end, "ImageViewer: close")
	map("<Esc>", function()
		active.handle:close()
	end, "ImageViewer: close")
end

function M:_resize_active(active)
	if not active or active.closed or not vim.api.nvim_win_is_valid(active.win) then
		return
	end
	local width, height, row, col = float_geometry()
	local terminal = active.backend and active.backend.terminal or nil
	local cell_w, cell_h = self.cropper.terminal_cell_size(terminal)
	if
		width == active.view_cols
		and height == active.view_rows
		and cell_w == active.cell_w
		and cell_h == active.cell_h
	then
		return
	end
	pcall(vim.api.nvim_win_set_config, active.win, {
		relative = "editor",
		width = width,
		height = height,
		row = row,
		col = col,
	})
	active.view_cols = vim.api.nvim_win_get_width(active.win)
	active.view_rows = vim.api.nvim_win_get_height(active.win)
	active.cell_w, active.cell_h = cell_w, cell_h
	if active.vp then
		active.vp = self.viewport.resize(active.vp, active.view_cols, active.view_rows, active.cell_w, active.cell_h)
		self:_render_active(active)
	end
end

function M:close()
	local active = self.active
	if not active or active.closed then
		return
	end
	active.closed = true
	self.active = nil
	pcall(vim.api.nvim_del_augroup_by_id, active.augroup)
	release_kitty_image(active)
	close_placement(active.magick_placement)
	active.magick_placement = nil
	if active.magick_file then
		pcall(vim.fn.delete, active.magick_file)
		active.magick_file = nil
	end
	if active.snacks_win and type(active.snacks_win.close) == "function" then
		pcall(function()
			active.snacks_win:close()
		end)
	elseif active.win and vim.api.nvim_win_is_valid(active.win) then
		pcall(vim.api.nvim_win_close, active.win, true)
	end
	if active.buf and vim.api.nvim_buf_is_valid(active.buf) then
		pcall(vim.api.nvim_buf_delete, active.buf, { force = true })
	end
end

function M:open(spec)
	assert(type(spec) == "table", "ModalViewer.open requires a spec table")
	self:close()

	next_modal_id = next_modal_id + 1
	local id = next_modal_id
	local opts = self:_options()
	local backend = self:_backend(spec)
	local terminal = backend and backend.terminal or nil
	local terminal_env = terminal and type(terminal.env) == "function" and terminal.env() or {}
	local crop_backend = self.cropper.resolve_backend(spec.crop_backend or opts.crop_backend or "auto", terminal_env)
	local cell_w, cell_h = self.cropper.terminal_cell_size(terminal)

	local buf = vim.api.nvim_create_buf(false, true)
	vim.bo[buf].buftype = "nofile"
	vim.bo[buf].bufhidden = "wipe"
	vim.bo[buf].swapfile = false
	vim.bo[buf].modifiable = false

	local width, height, row, col = float_geometry()
	local initial_title = string.format(" Image Viewer: %s ", spec.label or "Diagram")
	local snacks_win_ctor = type(self.deps.get_win) == "function" and self.deps.get_win() or nil
	local snacks_win = nil
	local win = nil

	if snacks_win_ctor then
		local ok, created = pcall(snacks_win_ctor, {
			buf = buf,
			enter = true,
			width = width,
			height = height,
			border = "rounded",
			title = initial_title,
			title_pos = "center",
			footer = FOOTER_HINT,
			footer_pos = "center",
			wo = {
				wrap = false,
				number = false,
				relativenumber = false,
				signcolumn = "no",
				cursorline = false,
				foldcolumn = "0",
			},
		})
		if ok and created and created.win and vim.api.nvim_win_is_valid(created.win) then
			snacks_win = created
			win = created.win
		end
	end

	if not win then
		win = vim.api.nvim_open_win(buf, true, {
			relative = "editor",
			width = width,
			height = height,
			row = row,
			col = col,
			style = "minimal",
			border = "rounded",
			title = initial_title,
			title_pos = "center",
			footer = FOOTER_HINT,
			footer_pos = "center",
		})
		vim.wo[win].wrap = false
		vim.wo[win].number = false
		vim.wo[win].relativenumber = false
		vim.wo[win].signcolumn = "no"
		vim.wo[win].cursorline = false
		vim.wo[win].foldcolumn = "0"
	end

	local augroup = vim.api.nvim_create_augroup("ImageViewerModal" .. tostring(id), { clear = true })
	local active = {
		id = id,
		buf = buf,
		win = win,
		snacks_win = snacks_win,
		augroup = augroup,
		backend = backend,
		crop_backend = crop_backend,
		cell_w = cell_w,
		cell_h = cell_h,
		view_cols = vim.api.nvim_win_get_width(win),
		view_rows = vim.api.nvim_win_get_height(win),
		label = spec.label or "Diagram",
		bg_hex = spec.bg_hex,
		png_path = nil,
		vp = nil,
		closed = false,
		loading_hires = type(spec.load_hires) == "function",
		footer_error = nil,
		title = initial_title,
		footer = FOOTER_HINT,
		magick_running = false,
		magick_pending = false,
		magick_seq = 0,
		magick_placement = nil,
		kitty_img = nil,
		kitty_pid = nil,
		kitty_grid_key = nil,
		last_rect = nil,
		last_kitty_request = nil,
	}

	local modal_ref = self
	local handle = {
		buf = buf,
		win = win,
		state = active,
	}
	function handle:zoom_in()
		if not active.closed and active.vp then
			active.vp = modal_ref.viewport.zoom_by(active.vp, 1.25)
			modal_ref:_render_active(active)
		end
	end
	function handle:zoom_out()
		if not active.closed and active.vp then
			active.vp = modal_ref.viewport.zoom_by(active.vp, 0.8)
			modal_ref:_render_active(active)
		end
	end
	function handle:pan(dx, dy)
		if not active.closed and active.vp then
			active.vp = modal_ref.viewport.pan(active.vp, dx, dy)
			modal_ref:_render_active(active)
		end
	end
	function handle:reset()
		if not active.closed and active.vp then
			active.vp = modal_ref.viewport.zoom_reset(active.vp)
			modal_ref:_render_active(active)
		end
	end
	function handle:actual()
		if not active.closed and active.vp then
			active.vp = modal_ref.viewport.zoom_actual(active.vp)
			modal_ref:_render_active(active)
		end
	end
	function handle:resize()
		modal_ref:_resize_active(active)
	end
	function handle:set_image(path)
		return modal_ref:set_image(path)
	end
	function handle:status()
		return active.vp and modal_ref.viewport.status(active.vp) or nil
	end
	function handle:close()
		modal_ref:close()
	end

	active.handle = handle
	self.active = active
	self:_bind_keys(active)

	vim.api.nvim_create_autocmd("WinResized", {
		group = augroup,
		callback = function()
			self:_resize_active(active)
		end,
	})
	vim.api.nvim_create_autocmd("WinClosed", {
		group = augroup,
		pattern = tostring(win),
		callback = function()
			self:close()
		end,
	})

	if spec.png_path and vim.fn.filereadable(spec.png_path) == 1 then
		self:set_image(spec.png_path)
	else
		set_status_lines(buf, { "", "  Rendering diagram..." })
		self:_update_chrome(active)
	end

	if type(spec.load_hires) == "function" then
		spec.load_hires(function(err, hires_path)
			if active.closed or self.active ~= active then
				return
			end
			active.loading_hires = false
			if err then
				local formatted = type(err) == "table" and table.concat(err, " ") or tostring(err)
				active.footer_error = vim.trim(formatted):gsub("\n.*", "")
				if not active.png_path then
					local err_lines = type(err) == "table" and err or vim.split(tostring(err), "\n")
					set_status_lines(buf, err_lines)
				end
				self:_update_chrome(active)
				return
			end
			if hires_path then
				self:set_image(hires_path)
			else
				self:_update_chrome(active)
			end
		end)
	end

	return handle
end

return M
