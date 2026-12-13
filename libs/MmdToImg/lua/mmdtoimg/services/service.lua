-- Standard service factory: dependency injection, explicit instance state, and event emission.
local M = {}

function M.define(spec)
	assert(type(spec) == "table", "Service spec must be a table")
	assert(type(spec.name) == "string" and spec.name ~= "", "Service spec requires a non-empty name")
	assert(type(spec.initial_state) == "function", "Service spec requires initial_state(deps)")
	assert(type(spec.methods) == "table", "Service spec requires methods table")

	local Service = { name = spec.name }
	Service.__index = Service

	function Service.new(deps)
		local self = setmetatable({}, Service)
		self.name = spec.name
		self.deps = deps or {}
		self.state = spec.initial_state(self.deps)
		assert(type(self.state) == "table", spec.name .. ".initial_state must return a table")
		return self
	end

	function Service:emit(event, ...)
		local handler = self.deps["on_" .. event]
		if type(handler) == "function" then
			return handler(...)
		end
	end

	for name, fn in pairs(spec.methods) do
		assert(type(fn) == "function", "Service method " .. tostring(name) .. " must be a function")
		Service[name] = fn
	end

	return Service
end

return M
