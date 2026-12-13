-- Discover and run all headless Lua BDD specs under tests/{config_spec,utils,services,ui}.
vim.opt.runtimepath:prepend(vim.uv.cwd())
package.path = vim.uv.cwd() .. "/?.lua;" .. package.path

local bdd = require("tests.bdd")
bdd.reset()

local files = {}
if vim.fn.filereadable("tests/config_spec.lua") == 1 then
	files[#files + 1] = "tests/config_spec.lua"
end
local dirs = { "tests/image_viewer", "tests/utils", "tests/services", "tests/ui" }
for _, dir in ipairs(dirs) do
	if vim.fn.isdirectory(dir) == 1 then
		for _, path in
			ipairs(vim.fs.find(function(name)
				return name:match("_spec%.lua$") ~= nil
			end, { path = dir, type = "file", limit = math.huge }))
		do
			files[#files + 1] = path
		end
	end
end
table.sort(files)

for _, path in ipairs(files) do
	dofile(path)
end

local stats = bdd.run()
if stats.failed > 0 then
	for _, failure in ipairs(stats.failures) do
		io.stderr:write("FAIL: " .. failure.name .. "\n" .. tostring(failure.err) .. "\n\n")
	end
	error(
		string.format("Lua BDD suite failed: %d passed, %d failed across %d files", stats.passed, stats.failed, #files)
	)
end

print(string.format("Lua BDD suite passed: %d specs across %d files", stats.passed, #files))
