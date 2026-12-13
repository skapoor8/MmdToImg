-- Generic image viewer parent composer combining viewport, cropper, inline_canvas, and modal_viewer.
local Cropper = require("image_viewer.cropper")
local InlineCanvas = require("image_viewer.inline_canvas")
local ModalViewer = require("image_viewer.modal_viewer")
local RgbaBuffer = require("image_viewer.rgba_buffer")
local Viewport = require("image_viewer.viewport")

local M = {}
M.__index = M

M.Viewport = Viewport
M.Cropper = Cropper
M.RgbaBuffer = RgbaBuffer
M.InlineCanvas = InlineCanvas
M.ModalViewer = ModalViewer

function M.new(deps)
	deps = deps or {}
	local self = setmetatable({}, M)
	self.deps = deps
	self.viewport = deps.viewport or Viewport
	self.cropper = deps.cropper or Cropper
	self.inline = deps.inline
		or InlineCanvas.new({
			get_backend = deps.get_backend,
			get_options = deps.get_options,
			cropper = self.cropper,
			delimiter_ns = deps.delimiter_ns,
		})
	self.modal = deps.modal
		or ModalViewer.new({
			get_backend = deps.get_backend,
			get_win = deps.get_win,
			get_options = deps.get_options,
			viewport = self.viewport,
			cropper = self.cropper,
			system = deps.system,
		})
	return self
end

function M:bounds(buf, max_height_ratio)
	return self.inline:bounds(buf, max_height_ratio)
end

function M:target_pixel_width(buf, backend)
	return self.inline:target_pixel_width(buf, backend)
end

function M:mount_inline(buf, spec)
	return self.inline:mount_block(buf, spec)
end

function M:remove_inline(buf, id)
	return self.inline:remove_block(buf, id)
end

function M:sync_inline(buf, keep_ids)
	return self.inline:sync_blocks(buf, keep_ids)
end

function M:has_inline_images(buf)
	return self.inline:has_images(buf)
end

function M:unmount_inline(buf)
	return self.inline:unmount(buf)
end

function M:open_modal(spec)
	return self.modal:open(spec)
end

function M:close_modal()
	return self.modal:close()
end

function M:active_modal()
	return self.modal.active and self.modal.active.handle or nil
end

return M
