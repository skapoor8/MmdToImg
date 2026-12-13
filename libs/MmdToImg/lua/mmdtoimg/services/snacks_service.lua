-- Stateful optional Snacks.nvim image integration and targeted refresh service.
local Service = require("mmdtoimg.services.service")

return Service.define({
	name = "SnacksService",
	initial_state = function()
		return {
			resolver = nil,
			image = nil,
		}
	end,
	methods = {
		image = function(self)
			return self.state.image
		end,

		refresh = function()
			for _, buf in ipairs(vim.api.nvim_list_bufs()) do
				if
					vim.api.nvim_buf_is_loaded(buf)
					and vim.bo[buf].filetype == "markdown"
					and vim.b[buf].snacks_image_attached
				then
					-- Refresh only Snacks' image observer, never scroll animations or other plugins.
					local group = "snacks.image.inline." .. buf
					if vim.fn.exists("#" .. group .. "#WinScrolled") == 1 then
						vim.api.nvim_exec_autocmds("WinScrolled", { group = group, buffer = buf, modeline = false })
					end
				end
			end
		end,

		-- Attach after Snacks loads without requiring it for users who do not install it.
		attach = function(self)
			local options = self.deps.get_options()
			local snacks = self.deps.get_snacks and self.deps.get_snacks() or nil
			if not self.deps.get_snacks then
				snacks = package.loaded["snacks"]
			end
			if not options.snacks or not snacks or not snacks.did_setup then
				return
			end
			snacks.config.image.enabled = true
			local image = snacks.image
			self.state.image = image
			image.config.enabled = true
			image.config.doc.enabled = true
			self:emit("attached", image)
			if image.config.resolve ~= self.state.resolver or not self.state.resolver then
				local previous = image.config.resolve
				self.state.resolver = function(file, src)
					local resolved = previous and previous(file, src) or nil
					return self.deps.resolve(file, resolved or src) or resolved
				end
				image.config.resolve = self.state.resolver
				snacks.config.image.resolve = self.state.resolver
			end
			image.setup()
			for _, buf in ipairs(vim.api.nvim_list_bufs()) do
				if vim.api.nvim_buf_is_loaded(buf) and vim.bo[buf].filetype == "markdown" then
					image.doc.attach(buf)
				end
			end
		end,
	},
})
