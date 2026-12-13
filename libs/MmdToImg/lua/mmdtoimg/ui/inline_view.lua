-- Buffer UI component composing image_viewer.inline_canvas for images and owning MmdToImgError virtual lines.
local InlineCanvas = require("image_viewer.inline_canvas")
local Component = require("mmdtoimg.ui.component")

local errors_ns = vim.api.nvim_create_namespace("mmdtoimg.errors")

local function ensure_error_hl()
	vim.api.nvim_set_hl(0, "MmdToImgError", { default = true, link = "DiagnosticError" })
end

ensure_error_hl()

local function remove_error_entry(buf, state, id)
	local entry = state.errors[id]
	if not entry then
		return
	end
	state.errors[id] = nil
	if vim.api.nvim_buf_is_valid(buf) and entry.error_mark then
		pcall(vim.api.nvim_buf_del_extmark, buf, errors_ns, entry.error_mark)
	end
end

local InlineView = Component.define({
	name = "InlineView",
	initial_state = function(deps)
		return {
			canvas = deps.inline_canvas or InlineCanvas.new({ delimiter_ns = "mmdtoimg.fences" }),
		}
	end,
	initial_buffer_state = function()
		return {
			errors = {},
		}
	end,
	render = function(self, buf, state, props)
		if type(props) ~= "table" then
			return nil
		end
		local id = props.id or (props.block.first .. ":" .. props.block.last)
		local canvas = self.state.canvas

		if props.kind == "error" then
			local existing = state.errors[id]
			if
				existing
				and existing.last == props.block.last
				and vim.deep_equal(existing.error_lines, props.error_lines)
			then
				return existing.error_mark
			end
			canvas:remove_block(buf, id)
			remove_error_entry(buf, state, id)
			ensure_error_hl()
			local virt_lines = {}
			for idx, text in ipairs(props.error_lines) do
				local prefix = idx == 1 and "! " or "  "
				virt_lines[idx] = { { prefix .. text, "MmdToImgError" } }
			end
			local mark_id = vim.api.nvim_buf_set_extmark(buf, errors_ns, props.block.last - 1, 0, {
				virt_lines = virt_lines,
			})
			state.errors[id] = {
				first = props.block.first,
				last = props.block.last,
				error_lines = vim.deepcopy(props.error_lines),
				error_mark = mark_id,
			}
			return mark_id
		end

		if props.kind == "image" then
			remove_error_entry(buf, state, id)
			return canvas:mount_block(buf, {
				id = id,
				first = props.block.first,
				last = props.block.last,
				lines = props.lines,
				png_path = props.png_path,
				backend = props.backend,
				max_height_ratio = props.max_height_ratio,
				type = "chart",
			})
		end

		error("Unknown InlineView render kind: " .. tostring(props.kind), 0)
	end,
	unmount = function(self, buf, state)
		local ids = {}
		for id in pairs(state.errors) do
			ids[#ids + 1] = id
		end
		for _, id in ipairs(ids) do
			remove_error_entry(buf, state, id)
		end
		self.state.canvas:unmount(buf)
		if vim.api.nvim_buf_is_valid(buf) then
			vim.api.nvim_buf_clear_namespace(buf, errors_ns, 0, -1)
		end
	end,
	methods = {
		bounds = function(self, buf, max_height_ratio)
			return self.state.canvas:bounds(buf, max_height_ratio)
		end,

		target_pixel_width = function(self, buf, backend)
			return self.state.canvas:target_pixel_width(buf, backend)
		end,

		remove_block = function(self, buf, id)
			local state = self:get_state(buf)
			if state then
				remove_error_entry(buf, state, id)
			end
			self.state.canvas:remove_block(buf, id)
		end,

		sync_blocks = function(self, buf, keep_ids)
			local state = self:get_state(buf)
			if state then
				local stale = {}
				for id in pairs(state.errors) do
					if not keep_ids[id] then
						stale[#stale + 1] = id
					end
				end
				for _, id in ipairs(stale) do
					remove_error_entry(buf, state, id)
				end
			end
			self.state.canvas:sync_blocks(buf, keep_ids)
		end,

		has_images = function(self, buf)
			return self.state.canvas:has_images(buf)
		end,
	},
})

return InlineView
