local bdd = require("tests.bdd")
local mmdc = require("mmdtoimg.utils.mmdc")

bdd.describe("Given Mermaid CLI argument building and SVG scale derivation", function()
	-- fixtures ------------------------------------------------------------------

	local settings = {
		command = "mmdc",
		scale = 2,
		max_png_rgba = 12 * 1024 * 1024,
		max_png_dimension = 2400,
		themes = {
			light = { background = "#ffffff" },
			dark = { background = "#0f172a" },
		},
	}

	-- tests ---------------------------------------------------------------------

	bdd.it(
		"when building SVG and PNG args with optional puppeteer config, then flags match expected CLI contract",
		function()
			-- Act
			local svg_args = mmdc.build_args(settings, "/tmp/job", "light", "svg")
			local with_puppeteer = vim.tbl_extend("force", settings, { puppeteer = "{}" })
			local png_args = mmdc.build_args(with_puppeteer, "/tmp/job", "dark", "png", 1.25)

			-- Assert
			assert(vim.deep_equal(svg_args, {
				"mmdc",
				"-i",
				"/tmp/job/source.mmd",
				"-o",
				"/tmp/job/light.svg",
				"-c",
				"/tmp/job/light.json",
				"-b",
				"#ffffff",
			}))
			assert(vim.deep_equal(png_args, {
				"mmdc",
				"-i",
				"/tmp/job/source.mmd",
				"-o",
				"/tmp/job/dark.png",
				"-c",
				"/tmp/job/dark.json",
				"-b",
				"#0f172a",
				"-p",
				"/tmp/job/puppeteer.json",
				"-s",
				"1.25",
			}))
		end
	)

	bdd.it(
		"when deriving PNG scale from SVG viewBox, then tall diagrams clamp cleanly and missing viewBox falls back",
		function()
			-- Act
			local small = mmdc.scale_from_svg('<svg viewBox="0 0 400 200"></svg>', settings)
			local tall = mmdc.scale_from_svg('<svg viewBox="0 0 861 2077"></svg>', settings)
			local missing = mmdc.scale_from_svg("<svg></svg>", settings)

			-- Assert
			assert(small == 2)
			assert(tall < 2 and tall >= 1)
			assert(missing == 2)
		end
	)
end)
