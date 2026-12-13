local bdd = require("tests.bdd")
local helpers = require("tests.helpers")
local target = require("mmdtoimg.utils.target")

bdd.describe("Given cursor context in Markdown and .mmd buffers", function()
	local temp
	local buf
	local saved_bg

	bdd.before_each(function()
		saved_bg = vim.o.background
		vim.o.background = "dark"
		temp = vim.fn.tempname()
		vim.fn.mkdir(temp, "p")
		temp = vim.uv.fs_realpath(temp) or temp
		vim.cmd.enew()
		buf = vim.api.nvim_get_current_buf()
	end)

	bdd.after_each(function()
		vim.o.background = saved_bg
		if buf and vim.api.nvim_buf_is_valid(buf) then
			vim.api.nvim_buf_delete(buf, { force = true })
		end
		vim.fn.delete(temp, "rf")
	end)

	bdd.it("when cursor is inside a mermaid fence, then it returns a fence target", function()
		-- Arrange
		vim.bo[buf].filetype = "markdown"
		vim.api.nvim_buf_set_lines(buf, 0, -1, false, {
			"# Doc",
			"",
			"```mermaid",
			"flowchart LR",
			"A --> B",
			"```",
		})
		local cached = temp .. "/cached.dark.png"
		helpers.write_bytes(cached, helpers.make_png(400, 200))

		-- Act
		local resolved = target.resolve(buf, 4, 0, nil, {
			inline_png_path = function()
				return cached
			end,
		})

		-- Assert
		assert(resolved ~= nil and resolved.kind == "fence")
		assert(resolved.block.first == 3 and resolved.block.last == 6)
		assert(resolved.png_path == cached)
	end)

	bdd.it("when cursor is on a local SVG or PNG link, then it returns a resolved image target", function()
		-- Arrange
		local doc = temp .. "/README.md"
		local mmd = temp .. "/arch.mmd"
		local svg = temp .. "/arch.svg"
		local dark_png = temp .. "/arch.dark.png"
		vim.fn.writefile({ "flowchart LR", "A --> B" }, mmd)
		vim.fn.writefile({ "<svg></svg>" }, svg)
		helpers.write_bytes(dark_png, helpers.make_png(800, 400))
		vim.api.nvim_buf_set_name(buf, doc)
		vim.bo[buf].filetype = "markdown"
		vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "![Architecture](arch.svg)" })

		-- Act
		local resolved = target.resolve(buf, 1, 5, nil)

		-- Assert
		assert(resolved ~= nil and resolved.kind == "image")
		assert(resolved.label == "Architecture")
		assert(resolved.mmd_path == vim.fs.normalize(mmd))
		assert(resolved.png_path ~= nil and vim.fn.filereadable(resolved.png_path) == 1)
	end)

	bdd.it("when buffer is a .mmd file or explicit path is passed, then it returns an mmd target", function()
		-- Arrange
		local mmd = temp .. "/flow.mmd"
		local dark_png = temp .. "/flow.dark.png"
		vim.fn.writefile({ "flowchart TD", "X --> Y" }, mmd)
		helpers.write_bytes(dark_png, helpers.make_png(600, 400))
		vim.api.nvim_buf_set_name(buf, mmd)

		-- Act
		local from_buf = target.resolve(buf, 1, 0, nil)
		local from_arg = target.resolve(buf, 1, 0, mmd)

		-- Assert
		assert(from_buf ~= nil and from_buf.kind == "mmd" and from_buf.mmd_path == vim.fs.normalize(mmd))
		assert(from_buf.png_path == vim.fs.normalize(dark_png))
		assert(from_arg ~= nil and from_arg.kind == "mmd" and from_arg.mmd_path == vim.fs.normalize(mmd))
	end)

	bdd.it("when cursor is on plain text, then it returns nil with a reason", function()
		-- Arrange
		vim.bo[buf].filetype = "markdown"
		vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "Just ordinary prose." })

		-- Act
		local resolved, reason = target.resolve(buf, 1, 0, nil)

		-- Assert
		assert(resolved == nil)
		assert(type(reason) == "string" and reason ~= "")
	end)
end)
