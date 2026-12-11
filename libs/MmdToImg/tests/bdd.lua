-- Lightweight zero-dependency BDD test runner for headless Neovim Lua specs.
local M = {}

local root = {
	title = nil,
	before_each = {},
	after_each = {},
	children = {},
	tests = {},
}
local current = root

function M.reset()
	root = {
		title = nil,
		before_each = {},
		after_each = {},
		children = {},
		tests = {},
	}
	current = root
end

function M.describe(title, fn)
	local suite = {
		title = title,
		before_each = {},
		after_each = {},
		children = {},
		tests = {},
	}
	current.children[#current.children + 1] = suite
	local previous = current
	current = suite
	local ok, err = pcall(fn)
	current = previous
	if not ok then
		error(err, 0)
	end
end

function M.before_each(fn)
	current.before_each[#current.before_each + 1] = fn
end

function M.after_each(fn)
	current.after_each[#current.after_each + 1] = fn
end

function M.it(title, fn)
	current.tests[#current.tests + 1] = { title = title, fn = fn }
end

local function copy_list(list)
	local out = {}
	for i = 1, #list do
		out[i] = list[i]
	end
	return out
end

local function run_suite(suite, titles, befores, afters, stats)
	local next_titles = copy_list(titles)
	if suite.title then
		next_titles[#next_titles + 1] = suite.title
	end
	local next_befores = copy_list(befores)
	for _, fn in ipairs(suite.before_each) do
		next_befores[#next_befores + 1] = fn
	end
	local next_afters = copy_list(afters)
	for _, fn in ipairs(suite.after_each) do
		next_afters[#next_afters + 1] = fn
	end

	for _, test in ipairs(suite.tests) do
		local full_name = table.concat(next_titles, " > ") .. " > " .. test.title
		local test_ok, test_err = true, nil
		for _, hook in ipairs(next_befores) do
			local ok, err = xpcall(hook, debug.traceback)
			if not ok then
				test_ok, test_err = false, err
				break
			end
		end
		if test_ok then
			local ok, err = xpcall(test.fn, debug.traceback)
			if not ok then
				test_ok, test_err = false, err
			end
		end
		for i = #next_afters, 1, -1 do
			local ok, err = xpcall(next_afters[i], debug.traceback)
			if not ok and test_ok then
				test_ok, test_err = false, err
			end
		end
		if test_ok then
			stats.passed = stats.passed + 1
		else
			stats.failed = stats.failed + 1
			stats.failures[#stats.failures + 1] = { name = full_name, err = test_err }
		end
	end

	for _, child in ipairs(suite.children) do
		run_suite(child, next_titles, next_befores, next_afters, stats)
	end
end

function M.run()
	local stats = { passed = 0, failed = 0, failures = {} }
	run_suite(root, {}, {}, {}, stats)
	return stats
end

return M
