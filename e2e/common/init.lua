-- Minimal embedded Neovim init for MmdToImg E2E tests.
local repo_root = assert(vim.env.MMD_E2E_REPO_ROOT, "MMD_E2E_REPO_ROOT must be set")
vim.opt.runtimepath:prepend(repo_root .. "/libs/MmdToImg")
vim.o.background = "dark"
vim.o.swapfile = false

-- Deterministic Snacks image backend harness that tracks image transmission (t=f) and placements.
local state = {
	placements = {},
	images = {},
	events = {},
	requests = {},
	notices = {},
	doc_img_calls = 0,
	doc_img_events = {},
	render_jobs = {},
	active_renders = 0,
	peak_renders = 0,
	render_seq = 0,
}
_G.__mmd_e2e = state

local function now_ms()
	return math.floor(vim.uv.hrtime() / 1e6)
end

vim.notify = function(msg, level)
	state.notices[#state.notices + 1] = { msg = tostring(msg), level = level }
end

local next_id = 0
local backend = {
	config = { enabled = false, doc = { enabled = false } },
	setup = function() end,
	terminal = {
		size = function()
			return {
				cell_width = 9,
				cell_height = 18,
				columns = vim.o.columns,
				rows = vim.o.lines,
				width = vim.o.columns * 9,
				height = vim.o.lines * 18,
			}
		end,
		env = function()
			return { name = "ghostty", supported = true, placeholders = true }
		end,
		request = function(req)
			local copy = vim.deepcopy(req)
			copy.ts_ms = now_ms()
			state.requests[#state.requests + 1] = copy
			state.events[#state.events + 1] = {
				ts_ms = copy.ts_ms,
				kind = copy.a == "p" and "kitty_put" or (copy.a == "d" and "kitty_del" or "kitty_req"),
				id = copy.i or 0,
				src = copy.src or "",
				req = copy,
			}
		end,
	},
	image = {
		new = function(src)
			local img = state.images[src]
			if not img then
				next_id = next_id + 1
				img = { id = next_id, src = src, sent = false, send_count = 0, placements = {} }
				function img:send()
					if not self.sent then
						self.sent = true
						self.send_count = self.send_count + 1
						state.events[#state.events + 1] = { ts_ms = now_ms(), kind = "send", id = self.id, src = self.src }
					end
				end
				state.images[src] = img
			end
			if not img.sent then
				img:send()
			end
			return img
		end,
	},
	doc = {
		attach = function() end,
		_img = function(ctx)
			state.doc_img_calls = state.doc_img_calls + 1
			state.doc_img_events[#state.doc_img_events + 1] = {
				ts_ms = now_ms(),
				lang = ctx.lang,
				buf = ctx.buf,
				action = "wrote_snacks_cache",
			}
			return { src = "snacks-cache-write", lang = ctx.lang }
		end,
		find = function(_, cb)
			cb({})
		end,
	},
	placement = {
		new = function(buf, src, opts)
			local img = state.images[src]
			if not img then
				next_id = next_id + 1
				img = { id = next_id, src = src, sent = false, send_count = 0, placements = {} }
				state.images[src] = img
			end
			if not img.sent then
				img.sent = true
				img.send_count = img.send_count + 1
				state.events[#state.events + 1] = { ts_ms = now_ms(), kind = "send", id = img.id, src = src }
			end
			local placement = {
				buf = buf,
				src = src,
				opts = opts,
				img = img,
				closed = false,
			}
			img.placements[placement] = true
			state.events[#state.events + 1] = { ts_ms = now_ms(), kind = "place", id = img.id, src = src, pos = opts.pos }
			placement.close = function()
				if placement.closed then
					return
				end
				placement.closed = true
				img.placements[placement] = nil
				state.events[#state.events + 1] = { ts_ms = now_ms(), kind = "close", id = img.id, src = src }
				-- Mirrors snacks.image.image:del(): deletes terminal image on last close without clearing img.sent.
				if next(img.placements) == nil then
					state.events[#state.events + 1] = { ts_ms = now_ms(), kind = "delete_image", id = img.id, src = src }
				end
			end
			state.placements[#state.placements + 1] = placement
			return placement
		end,
	},
}

package.loaded["snacks"] = {
	did_setup = true,
	config = { image = {} },
	image = backend,
}

local mmd = require("mmdtoimg")
mmd.setup({
	auto_render = false,
	snacks = true,
	inline_mermaid = true,
	theme = "default",
	puppeteer_config = vim.env.MMD_TO_IMG_PUPPETEER_CONFIG,
})

-- Observe real render_service jobs (timing, concurrency, priority, active-variant outputs) without altering behavior.
local original_render = mmd.render
mmd.render = function(path, callback, settings, render_opts)
	state.render_seq = state.render_seq + 1
	state.active_renders = state.active_renders + 1
	if state.active_renders > state.peak_renders then
		state.peak_renders = state.active_renders
	end
	local entry = {
		seq = state.render_seq,
		path = path,
		variant = render_opts and render_opts.variant or "both",
		priority = render_opts and render_opts.priority == true or false,
		start_ms = now_ms(),
		active_at_start = state.active_renders,
		peak_active = state.peak_renders,
		max_png_rgba = settings and settings.max_png_rgba or nil,
		max_png_dimension = settings and settings.max_png_dimension or nil,
	}
	state.render_jobs[#state.render_jobs + 1] = entry
	return original_render(path, function(err)
		entry.end_ms = now_ms()
		entry.duration_ms = entry.end_ms - entry.start_ms
		entry.err = err and tostring(err) or nil
		local base = path:gsub("%.mmd$", "")
		entry.outputs = {
			dark_png = vim.fn.filereadable(base .. ".dark.png") == 1,
			light_png = vim.fn.filereadable(base .. ".light.png") == 1,
			svg = vim.fn.filereadable(base .. ".svg") == 1,
		}
		state.active_renders = math.max(0, state.active_renders - 1)
		if callback then
			callback(err)
		end
	end, settings, render_opts)
end
