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
	notices = {},
}
_G.__mmd_e2e = state

vim.notify = function(msg, level)
	state.notices[#state.notices + 1] = { msg = tostring(msg), level = level }
end

local next_id = 0
local backend = {
	config = { enabled = false, doc = { enabled = false } },
	setup = function() end,
	doc = {
		attach = function() end,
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
				state.events[#state.events + 1] = { kind = "send", id = img.id, src = src }
			end
			local placement = {
				buf = buf,
				src = src,
				opts = opts,
				img = img,
				closed = false,
			}
			img.placements[placement] = true
			state.events[#state.events + 1] = { kind = "place", id = img.id, src = src, pos = opts.pos }
			placement.close = function()
				if placement.closed then
					return
				end
				placement.closed = true
				img.placements[placement] = nil
				state.events[#state.events + 1] = { kind = "close", id = img.id, src = src }
				-- Mirrors snacks.image.image:del(): deletes terminal image on last close without clearing img.sent.
				if next(img.placements) == nil then
					state.events[#state.events + 1] = { kind = "delete_image", id = img.id, src = src }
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

require("mmdtoimg").setup({
	auto_render = false,
	snacks = true,
	inline_mermaid = true,
	theme = "default",
	puppeteer_config = vim.env.MMD_TO_IMG_PUPPETEER_CONFIG,
})
