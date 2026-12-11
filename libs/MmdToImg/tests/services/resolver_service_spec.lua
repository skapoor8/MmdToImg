local bdd = require("tests.bdd")
local resolver = require("mmdtoimg.services.resolver_service")

bdd.describe("Given local and remote image links", function()
	-- fixtures ------------------------------------------------------------------

	local temp
	local saved_background

	bdd.before_each(function()
		saved_background = vim.o.background
		temp = vim.fn.tempname()
		vim.fn.mkdir(temp, "p")
		vim.fn.writefile({ "light png" }, temp .. "/example.light.png")
		vim.fn.writefile({ "dark png" }, temp .. "/example.dark.png")
		vim.fn.writefile({ "<svg/>" }, temp .. "/example.svg")
	end)

	bdd.after_each(function()
		vim.o.background = saved_background
		vim.fn.delete(temp, "rf")
	end)

	-- tests ---------------------------------------------------------------------

	bdd.it(
		"when a themed PNG exists, then resolve returns a versioned symlink to the active background variant",
		function()
			-- Act & Assert
			for _, bg in ipairs({ "light", "dark" }) do
				vim.o.background = bg
				local cached = assert(resolver.resolve(temp .. "/README.md", "example.svg"))
				assert(vim.uv.fs_realpath(cached) == vim.uv.fs_realpath(temp .. "/example." .. bg .. ".png"))
			end
		end
	)

	bdd.it("when the link is remote or points to a missing file, then resolve returns nil", function()
		-- Act & Assert
		assert(resolver.resolve(temp .. "/README.md", "missing.svg") == nil)
		assert(resolver.resolve(temp .. "/README.md", "https://example.com/image.png") == nil)
		assert(resolver.resolve(temp .. "/README.md", "notes.txt") == nil)
	end)
end)
