local bdd = require("tests.bdd")
local Service = require("mmdtoimg.services.service")

bdd.describe("Given Service.define standard service factory", function()
	-- tests ---------------------------------------------------------------------

	bdd.it(
		"when instantiating two services, then each owns isolated state and emits events to injected handlers",
		function()
			-- Arrange
			local CounterService = Service.define({
				name = "CounterService",
				initial_state = function(deps)
					return { count = deps.start or 0 }
				end,
				methods = {
					increment = function(self)
						self.state.count = self.state.count + 1
						self:emit("changed", self.state.count)
					end,
				},
			})
			local observed = {}
			local first = CounterService.new({
				start = 1,
				on_changed = function(val)
					observed[#observed + 1] = val
				end,
			})
			local second = CounterService.new()

			-- Act
			first:increment()
			first:increment()
			second:increment()

			-- Assert
			assert(first.name == "CounterService")
			assert(first.state.count == 3)
			assert(second.state.count == 1)
			assert(vim.deep_equal(observed, { 2, 3 }))
		end
	)
end)
