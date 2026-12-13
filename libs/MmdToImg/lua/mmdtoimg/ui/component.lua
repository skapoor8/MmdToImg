-- Standard buffer-scoped Neovim UI component base with uniform mount/render/unmount lifecycle.
local M = {}

function M.define(spec)
	assert(type(spec) == "table", "Component spec must be a table")
	assert(type(spec.name) == "string" and spec.name ~= "", "Component spec requires a non-empty name")
	assert(type(spec.mount) == "function" or type(spec.render) == "function", "Component spec requires mount or render")

	local Component = { name = spec.name }
	Component.__index = Component

	function Component.new(deps)
		local self = setmetatable({}, Component)
		self.name = spec.name
		self.deps = deps or {}
		self.buffers = {}
		self.state = type(spec.initial_state) == "function" and spec.initial_state(self.deps) or {}
		return self
	end

	function Component:is_mounted(buf)
		return self.buffers[buf] ~= nil
	end

	function Component:get_state(buf)
		return self.buffers[buf]
	end

	function Component:mount(buf, props)
		if self.buffers[buf] then
			return self.buffers[buf]
		end
		local buf_state = type(spec.initial_buffer_state) == "function" and spec.initial_buffer_state(buf, props, self)
			or {}
		self.buffers[buf] = buf_state
		if type(spec.mount) == "function" then
			local result = spec.mount(self, buf, buf_state, props)
			if result == false then
				self.buffers[buf] = nil
				return nil
			end
		end
		if type(spec.render) == "function" and props ~= nil then
			spec.render(self, buf, buf_state, props)
		end
		return buf_state
	end

	function Component:render(buf, props)
		local buf_state = self.buffers[buf] or self:mount(buf)
		if not buf_state then
			return nil
		end
		if type(spec.render) == "function" then
			return spec.render(self, buf, buf_state, props)
		end
		return buf_state
	end

	function Component:unmount(buf)
		local buf_state = self.buffers[buf]
		if not buf_state then
			return
		end
		self.buffers[buf] = nil
		if type(spec.unmount) == "function" then
			spec.unmount(self, buf, buf_state)
		end
	end

	function Component:unmount_all()
		local bufs = {}
		for buf in pairs(self.buffers) do
			bufs[#bufs + 1] = buf
		end
		for _, buf in ipairs(bufs) do
			self:unmount(buf)
		end
	end

	if type(spec.methods) == "table" then
		for name, fn in pairs(spec.methods) do
			assert(type(fn) == "function", "Component method " .. tostring(name) .. " must be a function")
			Component[name] = fn
		end
	end

	return Component
end

return M
