-- Pure viewport sizing, zoom, pan, and crop-rectangle math for image_viewer.
local M = {}

local function clamp(value, low, high)
	if value < low then
		return low
	end
	if value > high then
		return high
	end
	return value
end

local function round(value)
	return math.floor(value + 0.5)
end

local function compute_scales(state)
	local vp_w = state.view_cols * state.cell_w
	local vp_h = state.view_rows * state.cell_h
	local fit_scale = math.min(vp_w / state.img_w, vp_h / state.img_h)
	local px_scale = fit_scale * state.zoom
	local vis_w = math.min(state.img_w, vp_w / px_scale)
	local vis_h = math.min(state.img_h, vp_h / px_scale)
	return vp_w, vp_h, fit_scale, px_scale, vis_w, vis_h
end

local function clamp_state(state)
	local min_zoom = clamp(state.min_zoom or 0.25, 0.1, 1.0)
	local max_zoom = math.max(1, state.max_zoom or 8)
	local next_state = {
		img_w = math.max(1, round(state.img_w)),
		img_h = math.max(1, round(state.img_h)),
		view_cols = math.max(1, round(state.view_cols)),
		view_rows = math.max(1, round(state.view_rows)),
		cell_w = math.max(1, state.cell_w or 9),
		cell_h = math.max(1, state.cell_h or 18),
		min_zoom = min_zoom,
		max_zoom = max_zoom,
		zoom = clamp(state.zoom or 1.0, min_zoom, max_zoom),
		cx = state.cx ~= nil and state.cx or 0.5,
		cy = state.cy ~= nil and state.cy or 0.5,
	}
	local _, _, _, _, vis_w, vis_h = compute_scales(next_state)
	if vis_w >= next_state.img_w then
		next_state.cx = 0.5
	else
		local half_w = (vis_w / next_state.img_w) / 2
		next_state.cx = clamp(next_state.cx, half_w, 1 - half_w)
	end
	if vis_h >= next_state.img_h then
		next_state.cy = 0.5
	else
		local half_h = (vis_h / next_state.img_h) / 2
		next_state.cy = clamp(next_state.cy, half_h, 1 - half_h)
	end
	return next_state
end

-- Fit an image uniformly (scaling up or down) into an inline cell bounding box.
function M.fit_inline(img_w, img_h, max_cols, max_rows, cell_w, cell_h)
	local cw = math.max(1, cell_w or 9)
	local ch = math.max(1, cell_h or 18)
	local mc = math.max(1, math.floor(max_cols or 1))
	local mr = math.max(1, math.floor(max_rows or 1))
	if not img_w or not img_h or img_w <= 0 or img_h <= 0 then
		return { cols = mc, rows = mr }
	end
	local box_w = mc * cw
	local box_h = mr * ch
	local scale = math.min(box_w / img_w, box_h / img_h)
	local cols = clamp(round((img_w * scale) / cw), 1, mc)
	local rows = clamp(round((img_h * scale) / ch), 1, mr)
	return { cols = cols, rows = rows }
end

function M.new(img_w, img_h, view_cols, view_rows, cell_w, cell_h, opts)
	opts = opts or {}
	return clamp_state({
		img_w = img_w,
		img_h = img_h,
		view_cols = view_cols,
		view_rows = view_rows,
		cell_w = cell_w,
		cell_h = cell_h,
		min_zoom = opts.min_zoom or 0.25,
		max_zoom = opts.max_zoom or 8,
		zoom = 1.0,
		cx = 0.5,
		cy = 0.5,
	})
end

function M.zoom_by(state, factor)
	local updated = vim.deepcopy(state)
	updated.zoom = (state.zoom or 1.0) * (factor or 1.0)
	return clamp_state(updated)
end

function M.zoom_reset(state)
	local updated = vim.deepcopy(state)
	updated.zoom = 1.0
	updated.cx = 0.5
	updated.cy = 0.5
	return clamp_state(updated)
end

function M.zoom_actual(state)
	local _, _, fit_scale = compute_scales(state)
	local updated = vim.deepcopy(state)
	updated.zoom = fit_scale > 0 and (1.0 / fit_scale) or 1.0
	return clamp_state(updated)
end

function M.pan(state, dx_frac, dy_frac)
	local _, _, _, _, vis_w, vis_h = compute_scales(state)
	local updated = vim.deepcopy(state)
	updated.cx = state.cx + (dx_frac or 0) * (vis_w / state.img_w)
	updated.cy = state.cy + (dy_frac or 0) * (vis_h / state.img_h)
	return clamp_state(updated)
end

function M.resize(state, view_cols, view_rows, cell_w, cell_h)
	local updated = vim.deepcopy(state)
	updated.view_cols = view_cols
	updated.view_rows = view_rows
	if cell_w then
		updated.cell_w = cell_w
	end
	if cell_h then
		updated.cell_h = cell_h
	end
	return clamp_state(updated)
end

function M.set_image_size(state, img_w, img_h)
	local updated = vim.deepcopy(state)
	updated.img_w = img_w
	updated.img_h = img_h
	return clamp_state(updated)
end

function M.crop_rect(state)
	local clamped = clamp_state(state)
	local _, _, _, px_scale, vis_w, vis_h = compute_scales(clamped)
	local w = clamp(round(vis_w), 1, clamped.img_w)
	local h = clamp(round(vis_h), 1, clamped.img_h)
	local x = clamp(round(clamped.cx * clamped.img_w - w / 2), 0, clamped.img_w - w)
	local y = clamp(round(clamped.cy * clamped.img_h - h / 2), 0, clamped.img_h - h)
	local dst_cols = clamp(round((w * px_scale) / clamped.cell_w), 1, clamped.view_cols)
	local dst_rows = clamp(round((h * px_scale) / clamped.cell_h), 1, clamped.view_rows)
	return {
		x = x,
		y = y,
		w = w,
		h = h,
		dst_cols = dst_cols,
		dst_rows = dst_rows,
	}
end

function M.status(state)
	local clamped = clamp_state(state)
	local _, _, _, _, vis_w, vis_h = compute_scales(clamped)
	return {
		zoom_pct = round(clamped.zoom * 100),
		pan_x_pct = round(clamped.cx * 100),
		pan_y_pct = round(clamped.cy * 100),
		can_pan_x = vis_w < clamped.img_w - 1,
		can_pan_y = vis_h < clamped.img_h - 1,
	}
end

return M
