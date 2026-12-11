local bdd = require("tests.bdd")
local svg = require("mmdtoimg.models.svg")

bdd.describe("Given light and dark SVG layers", function()
	-- fixtures ------------------------------------------------------------------

	local fixture =
		[[<svg id="my-svg" viewBox="0 0 10 10" aria-labelledby="title desc"><title id="title">Title</title><desc id="desc">Desc</desc><style>#my-svg #actor0 { fill: #abcdef; }</style><defs><marker id="marker0"/></defs><g id="actor0" marker-end="url(#marker0)"><use href="#actor0"/><use xlink:href="#actor0"/></g></svg>]]

	-- tests ---------------------------------------------------------------------

	bdd.it("when viewBoxes match, then combine scopes all IDs and references without duplicates", function()
		-- Act
		local combined = svg.combine(fixture, fixture)

		-- Assert
		assert(combined:find("prefers%-color%-scheme: dark"))
		local ids = {}
		for id in combined:gmatch(' id="([^"]+)"') do
			assert(not ids[id], "Duplicate SVG ID: " .. id)
			ids[id] = true
		end
		for _, theme in ipairs({ "light", "dark" }) do
			local prefix = "diagram-" .. theme
			assert(combined:find('aria-labelledby="' .. prefix .. "-title " .. prefix .. '-desc"', 1, true))
			assert(combined:find("url(#" .. prefix .. "-marker0)", 1, true))
			assert(combined:find('href="#' .. prefix .. '-actor0"', 1, true))
			assert(combined:find("#" .. prefix .. " #" .. prefix .. "-actor0 { fill: #abcdef;", 1, true))
		end
	end)

	bdd.it("when viewBox is missing or mismatched between themes, then combine raises an error", function()
		-- Arrange
		local other = fixture:gsub('viewBox="0 0 10 10"', 'viewBox="0 0 20 20"')
		local missing = fixture:gsub('viewBox="0 0 10 10"', "")

		-- Act & Assert
		assert(not pcall(svg.combine, fixture, other), "Mismatched viewBoxes must error")
		assert(not pcall(svg.combine, missing, fixture), "Missing viewBox must error")
	end)
end)
