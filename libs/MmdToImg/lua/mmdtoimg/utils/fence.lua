-- Pure Markdown Mermaid fence parser and render error formatter.
local M = {}

-- Extract concise error lines and strip noisy Puppeteer/JS stack frames.
function M.format_error(err)
	local details = {}
	for _, raw in ipairs(vim.split(tostring(err or ""), "\n", { plain = true })) do
		local trimmed = vim.trim(raw)
		if
			trimmed ~= ""
			and trimmed ~= "Generating single mermaid chart"
			and not raw:match("^%s+at%s")
			and not trimmed:match("^Parser%.parseError%s*%(")
			and not trimmed:match("^Parser%.parse%s*%(")
		then
			details[#details + 1] = raw:gsub("%s+$", "")
			if #details == 6 then
				break
			end
		end
	end
	local lines = { "MmdToImg: Mermaid render failed" }
	if #details == 0 then
		lines[2] = "Unknown render error"
	else
		vim.list_extend(lines, details)
	end
	return lines
end

-- Parse top-level Mermaid fences without requiring Treesitter, ignoring nested examples.
function M.blocks(lines)
	local blocks, fence, list_indent = {}, nil, nil
	for row, line in ipairs(lines) do
		-- A fence indented as list content belongs to Snacks, not this replacement.
		if not fence then
			local spaces = #(line:match("^ *") or "")
			if list_indent and line:find("%S") and spaces < list_indent then
				list_indent = nil
			end
			local leading, marker = line:match("^( *)([-+*]%s+)")
			if not marker then
				leading, marker = line:match("^( *)(%d+[.)]%s+)")
			end
			if marker then
				list_indent = list_indent or (#leading + #marker)
			end
		end
		local indent, marker, info = line:match("^( *)([`~]+)(.*)$")
		if
			marker
			and not list_indent
			and #indent <= 3
			and #marker >= 3
			and not marker:find("[^" .. marker:sub(1, 1) .. "]")
		then
			if not fence then
				fence = { first = row, marker = marker, mermaid = vim.trim(info) == "mermaid", indent = #indent }
			elseif marker:sub(1, 1) == fence.marker:sub(1, 1) and #marker >= #fence.marker and vim.trim(info) == "" then
				if fence.mermaid then
					local content = {}
					for i = fence.first + 1, row - 1 do
						content[#content + 1] = lines[i]:gsub("^" .. string.rep(" ", fence.indent), "", 1)
					end
					blocks[#blocks + 1] = { first = fence.first, last = row, content = table.concat(content, "\n") }
				end
				fence = nil
			end
		end
	end
	return blocks
end

return M
