local bdd = require("tests.bdd")
local theme = require("mmdtoimg.services.theme_service")

bdd.describe("Given theme snapshots and cache key derivation", function()
	-- fixtures ------------------------------------------------------------------

	local root = vim.uv.cwd()
	local groups = { "Normal", "Function", "Comment", "String", "Type", "DiagnosticWarn" }
	local saved_background
	local saved_hls
	local temp

	bdd.before_each(function()
		saved_background = vim.o.background
		saved_hls = {}
		for _, name in ipairs(groups) do
			saved_hls[name] = vim.api.nvim_get_hl(0, { name = name })
		end
		temp = vim.fn.tempname()
	end)

	bdd.after_each(function()
		vim.o.background = saved_background
		for _, name in ipairs(groups) do
			vim.api.nvim_set_hl(0, name, saved_hls[name])
		end
		vim.fn.delete(temp)
	end)

	-- tests ---------------------------------------------------------------------

	bdd.it("when theme is nvim and highlights are empty, then it retains the complete bundled palette", function()
		-- Arrange
		vim.o.background = "dark"
		local defaults = theme.snapshot({ theme = "default", command = "mmdc", scale = 2 }, root)
		for _, name in ipairs(groups) do
			vim.api.nvim_set_hl(0, name, {})
		end

		-- Act
		local fallback = theme.snapshot({ theme = "nvim", command = "mmdc", scale = 2 }, root)

		-- Assert
		assert(
			vim.deep_equal(fallback.themes, defaults.themes),
			"Missing highlights must retain the complete bundled palette"
		)
		assert(fallback.themes.dark.background == defaults.themes.dark.background)
		assert(
			fallback.themes.dark.config.themeVariables.primaryTextColor
				== defaults.themes.dark.config.themeVariables.primaryTextColor
		)
	end)

	bdd.it(
		"when theme is nvim with highlights and linked groups, then only the active variant adopts editor colors",
		function()
			-- Arrange
			vim.o.background = "dark"
			local defaults = theme.snapshot({ theme = "default", command = "mmdc", scale = 2 }, root)
			vim.api.nvim_set_hl(0, "Normal", { fg = "#d0d0d0", bg = "#102030" })
			vim.api.nvim_set_hl(0, "Function", { fg = "#abcdef" })
			vim.api.nvim_set_hl(0, "String", { link = "Function" })

			-- Act
			local settings = theme.snapshot({ theme = "nvim", command = "mmdc", scale = 2 }, root)
			local v = settings.themes.dark.config.themeVariables
			local css = settings.themes.dark.config.themeCSS

			-- Assert
			assert(v.background == "#102030" and v.primaryTextColor == "#d0d0d0" and v.primaryBorderColor == "#abcdef")
			assert(settings.themes.dark.background == "#102030", "CLI canvas must match Normal background")
			assert(
				vim.deep_equal(settings.themes.light, defaults.themes.light),
				"Opposite variant must use bundled fallback"
			)
			assert(
				not css:find("#064e3b", 1, true) and css:find("stroke: #abcdef", 1, true),
				"Bundled CSS must not override editor colors"
			)
		end
	)

	bdd.it("when background is light, then only the light variant adopts editor highlights", function()
		-- Arrange
		vim.o.background = "light"
		local defaults = theme.snapshot({ theme = "default", command = "mmdc", scale = 2 }, root)
		vim.api.nvim_set_hl(0, "Normal", { fg = "#102030", bg = "#f0f0f0" })

		-- Act
		local light = theme.snapshot({ theme = "nvim" }, root)

		-- Assert
		assert(light.themes.light.background == "#f0f0f0")
		assert(vim.deep_equal(light.themes.dark, defaults.themes.dark))
	end)

	bdd.it(
		"when highlights are transparent or change, then fallback canvas is opaque and cache key invalidates",
		function()
			-- Arrange
			vim.o.background = "dark"
			vim.api.nvim_set_hl(0, "Normal", { fg = "#d0d0d0", bg = "#102030" })
			local settings = theme.snapshot({ theme = "nvim", command = "mmdc", scale = 2 }, root)
			local key = theme.key("A --> B", settings)

			-- Act
			assert(key == theme.key("A --> B", theme.snapshot({ theme = "nvim", command = "mmdc", scale = 2 }, root)))
			vim.api.nvim_set_hl(0, "Normal", { fg = "#eeeeee" }) -- transparent background
			local changed = theme.snapshot({ theme = "nvim", command = "mmdc", scale = 2 }, root)

			-- Assert
			assert(theme.key("A --> B", changed) ~= key, "Highlight changes must invalidate inline cache")
			assert(changed.themes.dark.background == "#0f172a", "Transparent themes need an opaque fallback")
		end
	)

	bdd.it("when explicit custom config is provided, then it takes precedence over theme = nvim", function()
		-- Arrange
		vim.o.background = "dark"
		vim.fn.writefile({ '{"theme":"forest","themeVariables":{"background":"#334455"}}' }, temp)

		-- Act
		local custom = theme.snapshot({ theme = "nvim", dark_config = temp }, root)

		-- Assert
		assert(
			custom.themes.dark.config.theme == "forest" and custom.themes.dark.background == "#334455",
			"Explicit config must take precedence"
		)
	end)
end)
