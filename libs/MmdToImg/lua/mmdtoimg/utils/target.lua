-- Stateless Mermaid target resolver for cursor context (fence, Markdown image link, .mmd file) or explicit path.
local fence = require("mmdtoimg.utils.fence")
local resolver = require("mmdtoimg.utils.resolver")

local M = {}

local function readable(path)
	return type(path) == "string" and path ~= "" and vim.fn.filereadable(path) == 1
end

local function sibling_themed_png(mmd_path)
	local base = mmd_path:gsub("%.mmd$", "")
	local themed = base .. "." .. vim.o.background .. ".png"
	return readable(themed) and themed or nil
end

local function sibling_mmd_for_image(raw_path)
	local stem = raw_path:match("^(.*)%.light%.png$")
		or raw_path:match("^(.*)%.dark%.png$")
		or raw_path:match("^(.*)%.svg$")
		or raw_path:match("^(.*)%.png$")
	if not stem then
		return nil
	end
	local candidate = stem .. ".mmd"
	return readable(candidate) and candidate or nil
end

local function normalize_arg_path(buf_name, arg)
	if arg:sub(1, 1) == "/" then
		return vim.fs.normalize(arg)
	end
	if buf_name and buf_name ~= "" then
		local relative = vim.fs.normalize(vim.fs.dirname(buf_name) .. "/" .. arg)
		if readable(relative) then
			return relative
		end
	end
	return vim.fs.normalize(vim.fn.fnamemodify(arg, ":p"))
end

local function parse_markdown_image_at(line, col)
	if type(line) ~= "string" or line == "" then
		return nil
	end
	local links = {}
	local search_start = 1
	while true do
		local s, e, alt, raw = line:find("!%[([^%]]*)%]%(([^%)]+)%)", search_start)
		if not s then
			break
		end
		local cleaned = vim.trim(raw)
		if cleaned:sub(1, 1) == "<" then
			cleaned = cleaned:match("^<([^>]+)>") or cleaned
		else
			cleaned = cleaned:match("^(%S+)") or cleaned
		end
		links[#links + 1] = {
			start_col = s - 1,
			end_col = e - 1,
			alt = alt,
			src = cleaned,
		}
		search_start = e + 1
	end
	if #links == 0 then
		return nil
	end
	for _, link in ipairs(links) do
		if col and col >= link.start_col and col <= link.end_col then
			return link
		end
	end
	return links[1]
end

function M.resolve(buf, row, col, arg, deps)
	deps = deps or {}
	local resolve_link = deps.resolve or resolver.resolve
	local buf_name = (buf and vim.api.nvim_buf_is_valid(buf)) and vim.api.nvim_buf_get_name(buf) or ""

	if type(arg) == "string" and vim.trim(arg) ~= "" then
		local trimmed = vim.trim(arg)
		local full = normalize_arg_path(buf_name, trimmed)
		if full:match("%.mmd$") then
			if not readable(full) then
				return nil, "Mermaid file is not readable: " .. trimmed
			end
			return {
				kind = "mmd",
				label = vim.fs.basename(full),
				mmd_path = full,
				png_path = sibling_themed_png(full),
			}
		end
		local resolved_png = resolve_link(buf_name ~= "" and buf_name or (vim.uv.cwd() .. "/_"), trimmed)
		if not resolved_png and readable(full) and full:lower():match("%.png$") then
			resolved_png = full
		end
		if resolved_png then
			return {
				kind = "image",
				label = vim.fs.basename(full),
				mmd_path = sibling_mmd_for_image(full),
				png_path = resolved_png,
			}
		end
		return nil, "Target diagram is not readable: " .. trimmed
	end

	if buf_name:match("%.mmd$") and readable(buf_name) then
		return {
			kind = "mmd",
			label = vim.fs.basename(buf_name),
			mmd_path = buf_name,
			png_path = sibling_themed_png(buf_name),
		}
	end

	if not buf or not vim.api.nvim_buf_is_valid(buf) then
		return nil, "No Mermaid block, diagram link, or .mmd file at cursor"
	end

	local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
	for _, block in ipairs(fence.blocks(lines)) do
		if block.last > block.first + 1 and row >= block.first and row <= block.last then
			local cached_png = type(deps.inline_png_path) == "function" and deps.inline_png_path(block) or nil
			return {
				kind = "fence",
				label = string.format("Mermaid block (L%d-%d)", block.first, block.last),
				block = block,
				png_path = readable(cached_png) and cached_png or nil,
			}
		end
	end

	local line = lines[row]
	local link = parse_markdown_image_at(line, col)
	if link and link.src ~= "" then
		local resolved_png = resolve_link(buf_name ~= "" and buf_name or (vim.uv.cwd() .. "/_"), link.src)
		if resolved_png then
			local raw_full = normalize_arg_path(buf_name, link.src)
			return {
				kind = "image",
				label = link.alt ~= "" and link.alt or vim.fs.basename(link.src),
				mmd_path = sibling_mmd_for_image(raw_full),
				png_path = resolved_png,
			}
		end
	end

	return nil, "No Mermaid block, diagram link, or .mmd file at cursor"
end

return M
