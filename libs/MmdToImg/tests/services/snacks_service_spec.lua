local bdd = require("tests.bdd")
local helpers = require("tests.helpers")
local resolver = require("mmdtoimg.services.resolver_service")
local SnacksService = require("mmdtoimg.services.snacks_service")

bdd.describe("Given optional Snacks integration and custom resolvers", function()
	-- fixtures ------------------------------------------------------------------

	local temp
	local original_snacks
	local saved_background
	local options
	local resolver_calls
	local custom_resolver
	local backend
	local backend_state
	local snacks_stub
	local service

	bdd.before_each(function()
		original_snacks = package.loaded.snacks
		saved_background = vim.o.background
		temp = vim.fn.tempname()
		vim.fn.mkdir(temp, "p")
		vim.fn.writefile({ "image fixture" }, temp .. "/diagram.dark.png")
		options = { snacks = true, inline_mermaid = true }
		resolver_calls = 0
		custom_resolver = function(_, src)
			resolver_calls = resolver_calls + 1
			if src == "virtual://diagram" then
				return temp .. "/diagram.svg"
			end
			if src == "https://example.com/image.png" then
				return "https://example.com/custom.png"
			end
		end
		backend, backend_state = helpers.fake_snacks_backend({ resolve = custom_resolver })
		snacks_stub = { did_setup = false, config = { image = {} }, image = backend }
		package.loaded.snacks = snacks_stub
		service = SnacksService.new({
			get_options = function()
				return options
			end,
			resolve = resolver.resolve,
		})
	end)

	bdd.after_each(function()
		package.loaded.snacks = original_snacks
		vim.o.background = saved_background
		vim.fn.delete(temp, "rf")
	end)

	-- tests ---------------------------------------------------------------------

	bdd.it("when Snacks has not finished setup, then attach leaves its resolver untouched", function()
		-- Act
		service:attach()

		-- Assert
		assert(backend.config.resolve == custom_resolver, "Integration must wait until Snacks setup completes")
		assert(backend_state.setups == 0)
	end)

	bdd.it(
		"when attached repeatedly after Snacks setup, then resolver wraps once and preserves custom resolver",
		function()
			-- Arrange
			snacks_stub.did_setup = true
			vim.o.background = "dark"

			-- Act
			service:attach()
			local wrapper = backend.config.resolve
			service:attach()
			local cached = assert(wrapper(temp .. "/README.md", "virtual://diagram"))
			local passthrough = wrapper(temp .. "/README.md", "https://example.com/image.png")

			-- Assert
			assert(backend.config.enabled and backend.config.doc.enabled and backend_state.setups == 2)
			assert(backend.config.resolve == wrapper, "Repeated attachment must not wrap the resolver twice")
			assert(vim.uv.fs_realpath(cached) == vim.uv.fs_realpath(temp .. "/diagram.dark.png"))
			assert(passthrough == "https://example.com/custom.png")
			assert(resolver_calls == 2, "Custom resolver must run exactly once per request")
		end
	)

	bdd.it("when snacks is disabled or absent, then attach does not wrap or load Snacks", function()
		-- Arrange
		snacks_stub.did_setup = true
		options.snacks = false

		-- Act
		service:attach()

		-- Assert
		assert(backend.config.resolve == custom_resolver, "Opt-out must leave resolver untouched")

		-- Arrange: absent Snacks
		package.loaded.snacks = nil
		options.snacks = true

		-- Act
		service:attach()

		-- Assert
		assert(package.loaded.snacks == nil, "Snacks must remain optional")
	end)

	bdd.it(
		"when an injected get_snacks returns nil, then attach does not fall back to package.loaded.snacks",
		function()
			-- Arrange
			snacks_stub.did_setup = true
			local isolated = SnacksService.new({
				get_options = function()
					return options
				end,
				get_snacks = function()
					return nil
				end,
				resolve = resolver.resolve,
			})

			-- Act
			isolated:attach()

			-- Assert
			assert(backend.config.resolve == custom_resolver, "Injected nil get_snacks must not touch global Snacks")
			assert(backend_state.setups == 0)
		end
	)

	bdd.it("when refresh runs, then only targeted snacks.image.inline.<buf> WinScrolled autocmds fire", function()
		-- Arrange
		local refresh_buf = vim.api.nvim_create_buf(false, true)
		vim.bo[refresh_buf].filetype = "markdown"
		vim.b[refresh_buf].snacks_image_attached = true
		local image_refreshes, scroll_refreshes = 0, 0
		local refresh_group = vim.api.nvim_create_augroup("snacks.image.inline." .. refresh_buf, { clear = true })
		local scroll_group = vim.api.nvim_create_augroup("MmdToImgScrollTest", { clear = true })
		vim.api.nvim_create_autocmd("WinScrolled", {
			group = refresh_group,
			buffer = refresh_buf,
			callback = function()
				image_refreshes = image_refreshes + 1
			end,
		})
		vim.api.nvim_create_autocmd("WinScrolled", {
			group = scroll_group,
			callback = function()
				scroll_refreshes = scroll_refreshes + 1
			end,
		})

		-- Act
		service:refresh()

		-- Cleanup
		vim.api.nvim_del_augroup_by_id(refresh_group)
		vim.api.nvim_del_augroup_by_id(scroll_group)
		vim.api.nvim_buf_delete(refresh_buf, { force = true })

		-- Assert
		assert(image_refreshes == 1 and scroll_refreshes == 0, "Image refresh must not trigger scroll animations")
	end)
end)
