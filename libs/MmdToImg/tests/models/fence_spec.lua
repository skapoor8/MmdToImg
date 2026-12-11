local bdd = require("tests.bdd")
local fence = require("mmdtoimg.models.fence")

bdd.describe("Given Markdown lines with Mermaid and non-Mermaid fences", function()
	-- tests ---------------------------------------------------------------------

	bdd.it(
		"when nested examples and unclosed fences appear, then only closed top-level Mermaid blocks return",
		function()
			-- Arrange
			local lines = {
				"````markdown",
				"```mermaid",
				"A --> B",
				"```",
				"````",
				"~~~mermaid",
				"flowchart LR",
				"A --> B",
				"~~~~",
				"```mermaid",
				"unclosed",
			}

			-- Act
			local blocks = fence.blocks(lines)

			-- Assert
			assert(#blocks == 1 and blocks[1].first == 6 and blocks[1].last == 9)
			assert(blocks[1].content == "flowchart LR\nA --> B")
		end
	)

	bdd.it("when fences are inside lists or blockquotes, then they are skipped for Snacks", function()
		-- Act & Assert
		assert(#fence.blocks({ "- item", "  ```mermaid", "  A --> B", "  ```" }) == 0, "List fences belong to Snacks")
		assert(#fence.blocks({ "> ```mermaid", "> A --> B", "> ```" }) == 0, "Blockquote fences belong to Snacks")
		assert(
			#fence.blocks({ "- item", "  ```mermaid", "  A --> B", "  ```", "", "```mermaid", "A --> B", "```" }) == 1,
			"Top-level fence after a list must still be parsed"
		)
	end)

	bdd.it("when a top-level fence is indented up to 3 spaces, then content is dedented", function()
		-- Arrange
		local lines = { "   ```mermaid", "   A --> B", "   ```" }

		-- Act
		local blocks = fence.blocks(lines)

		-- Assert
		assert(#blocks == 1, "Indented top-level fences must work")
		assert(blocks[1].content == "A --> B", "Fence content must strip matching leading indent")
	end)
end)

bdd.describe("Given raw mmdc error output", function()
	-- tests ---------------------------------------------------------------------

	bdd.it("when Puppeteer and Parser stack frames are present, then only concise error lines remain", function()
		-- Arrange
		local raw = table.concat({
			"Generating single mermaid chart",
			"",
			"Error: Parse error on line 2:",
			"...lowchart TD  A --> [broken {{{",
			"----------------------^",
			"Expecting 'AMP', got 'SQS'",
			"Parser.parseError (https://mermaid-cli-intercept.invalid/mermaid.mjs:409:21)",
			"    at #evaluate (file:///puppeteer-core/ExecutionContext.js:402:19)",
			"    at async renderMermaid (file:///mermaid-cli/src/index.js:689:22)",
		}, "\n")

		-- Act
		local lines = fence.format_error(raw)

		-- Assert
		assert(lines[1] == "MmdToImg: Mermaid render failed")
		assert(lines[2] == "Error: Parse error on line 2:")
		for _, line in ipairs(lines) do
			assert(not line:find("puppeteer-core", 1, true), "Stack frames must be stripped")
			assert(not line:find("Parser.parseError", 1, true), "Parser.parseError frame must be stripped")
		end
	end)

	bdd.it("when error text is empty, then it falls back to Unknown render error", function()
		-- Act
		local lines = fence.format_error("")

		-- Assert
		assert(#lines == 2)
		assert(lines[1] == "MmdToImg: Mermaid render failed")
		assert(lines[2] == "Unknown render error")
	end)
end)
