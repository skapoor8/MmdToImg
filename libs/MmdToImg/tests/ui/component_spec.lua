local bdd = require("tests.bdd")
local Component = require("mmdtoimg.ui.component")

bdd.describe("Given Component.define buffer-scoped UI lifecycle", function()
	-- tests ---------------------------------------------------------------------

	bdd.it(
		"when mounting, rendering, and unmounting buffers, then per-buffer state stays isolated and cleans up",
		function()
			-- Arrange
			local events = {}
			local Badge = Component.define({
				name = "Badge",
				initial_buffer_state = function()
					return { renders = 0 }
				end,
				mount = function(_, buf)
					events[#events + 1] = "mount:" .. buf
				end,
				render = function(_, buf, state, props)
					state.renders = state.renders + 1
					state.last = props
					events[#events + 1] = "render:" .. buf .. ":" .. tostring(props)
					return state.renders
				end,
				unmount = function(_, buf, state)
					events[#events + 1] = "unmount:" .. buf .. ":" .. state.renders
				end,
			})
			local comp = Badge.new()

			-- Act
			local r1 = comp:render(10, "a")
			local r2 = comp:render(10, "b")
			comp:render(20, "c")
			assert(comp:is_mounted(10) and comp:is_mounted(20))
			assert(comp:get_state(10).last == "b" and comp:get_state(20).last == "c")
			comp:unmount_all()

			-- Assert
			assert(r1 == 1 and r2 == 2)
			assert(not comp:is_mounted(10) and not comp:is_mounted(20))
			assert(#events == 7)
		end
	)

	bdd.it("when mount returns false, then the buffer is not registered as mounted", function()
		-- Arrange
		local Guarded = Component.define({
			name = "Guarded",
			mount = function()
				return false
			end,
		})
		local comp = Guarded.new()

		-- Act
		local state = comp:mount(42)

		-- Assert
		assert(state == nil and not comp:is_mounted(42))
	end)
end)
