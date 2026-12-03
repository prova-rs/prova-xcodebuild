-- prova-xcodebuild — run Xcode test bundles and decode what they did.
--
-- `xcodebuild test` reports through a build log and an .xcresult bundle. A suite that shells out
-- to it can only grep for "TEST SUCCEEDED", which collapses every case into one opaque pass/fail
-- and throws away the failure messages. This package runs the same commands and decodes the
-- results instead: one entry per test case, with its identifier, outcome, duration and — when it
-- failed — the assertion text.
--
--   local xcodebuild = require("xcodebuild")
--
--   local app = xcodebuild.project{ project = "App.xcodeproj", scheme = "App", cwd = root }
--
--   prova.test("the UI suite passes", { requires = { "xcodebuild" } }, function(t)
--     local run = xcodebuild.test(t, app)
--     t:expect(run.failures, "failures"):is_empty()
--   end)
--
-- The decoding is the part worth packaging: `xcresulttool`'s CLI has changed across Xcode
-- releases, and nobody should re-derive the node walk. `decode_results` and `decode_enumeration`
-- are pure functions over JSON strings, so they are proven hermetically — no Xcode required.

local xcodebuild = {}

-- ── The command surface ─────────────────────────────────────────────────────

local DEFAULT_DESTINATION = "platform=macOS"

-- `ctx:tempdir()` is one directory per test, the same on every call. Two runs in one test must not
-- share a result bundle (xcodebuild refuses to overwrite one, and the next decode would read the
-- previous run's results), so each output gets a name of its own inside it.
local outputs = 0
local function fresh_path(ctx, stem, ext)
	outputs = outputs + 1
	return string.format("%s/%s-%d%s", ctx:tempdir(), stem, outputs, ext)
end

--- Describe what to drive. Returns an opaque handle the other calls accept.
---
--- `project` or `workspace` may be relative when `cwd` is given — every command runs from there.
function xcodebuild.project(opts)
	assert(type(opts) == "table", "xcodebuild.project: expected an options table")
	assert(opts.scheme, "xcodebuild.project: `scheme` is required")
	assert(
		opts.project or opts.workspace,
		"xcodebuild.project: one of `project` or `workspace` is required"
	)

	return {
		project = opts.project,
		workspace = opts.workspace,
		scheme = opts.scheme,
		destination = opts.destination or DEFAULT_DESTINATION,
		cwd = opts.cwd,
		configuration = opts.configuration,
		-- Pinning DerivedData keeps a run from sharing state with Xcode's shared cache; leaving
		-- it nil is faster, because incremental builds survive between runs.
		derived_data = opts.derived_data,
		args = opts.args or {},
	}
end

local function base_argv(app)
	local argv = { "xcodebuild" }
	local function push(...)
		for _, v in ipairs({ ... }) do
			argv[#argv + 1] = v
		end
	end

	if app.workspace then
		push("-workspace", app.workspace)
	else
		push("-project", app.project)
	end
	push("-scheme", app.scheme)
	push("-destination", app.destination)
	if app.configuration then
		push("-configuration", app.configuration)
	end
	if app.derived_data then
		push("-derivedDataPath", app.derived_data)
	end
	for _, arg in ipairs(app.args) do
		push(arg)
	end
	return argv, push
end

local function run_argv(argv, app, opts)
	return shell.run(argv, {
		cwd = app.cwd,
		timeout = (opts and opts.timeout) or "1200s",
		-- Never `check`: a failing test suite is a normal, informative outcome here. The caller
		-- asserts on the decoded results, not on xcodebuild's exit code.
		check = false,
	})
end

-- ── Pure decoding: the part that is worth a package ─────────────────────────

--- Flatten `xcresulttool get test-results tests --format json` into one entry per test case.
---
--- Shape per entry: `{ identifier, name, suite, bundle, result, duration, messages }`.
--- `result` is xcresult's own vocabulary — "Passed", "Failed", "Skipped", "Expected Failure".
---@param document string|table JSON text, or an already-decoded table
function xcodebuild.decode_results(document)
	local root = type(document) == "string" and json.decode(document) or document
	local cases = {}

	-- `nodeIdentifier` on a case is only suite-qualified ("Suite/testCase()"), but
	-- `-only-testing:` wants the bundle too. The bundle is recoverable from nodeIdentifierURL,
	-- whose tail is <scheme>/<bundle>/<suite>/<case>.
	local function bundle_of(node)
		local url = node.nodeIdentifierURL
		if not url then
			return nil
		end
		local segments = {}
		for segment in url:gmatch("[^/]+") do
			segments[#segments + 1] = segment
		end
		-- …/<bundle>/<suite>/<case>
		return segments[#segments - 2]
	end

	local function walk(node)
		if node.nodeType == "Test Case" then
			local messages = {}
			for _, child in ipairs(node.children or {}) do
				if child.nodeType == "Failure Message" then
					messages[#messages + 1] = child.name
				end
			end

			local bundle = bundle_of(node)
			local identifier = node.nodeIdentifier
			cases[#cases + 1] = {
				identifier = bundle and identifier and (bundle .. "/" .. identifier) or identifier,
				name = node.name,
				suite = identifier and identifier:match("^([^/]+)/") or nil,
				bundle = bundle,
				result = node.result,
				duration = node.durationInSeconds,
				messages = messages,
			}
		end
		for _, child in ipairs(node.children or {}) do
			walk(child)
		end
	end

	for _, node in ipairs(root.testNodes or {}) do
		walk(node)
	end
	return cases
end

--- Decode `-enumerate-tests -test-enumeration-format json` into a flat list of identifiers,
--- each usable verbatim as `-only-testing:<identifier>`.
---@param document string|table JSON text, or an already-decoded table
---@return string[] enabled, string[] disabled
function xcodebuild.decode_enumeration(document)
	local root = type(document) == "string" and json.decode(document) or document
	local enabled, disabled = {}, {}
	for _, value in ipairs(root.values or {}) do
		for _, test in ipairs(value.enabledTests or {}) do
			enabled[#enabled + 1] = test.identifier
		end
		for _, test in ipairs(value.disabledTests or {}) do
			disabled[#disabled + 1] = test.identifier
		end
	end
	return enabled, disabled
end

-- ── Actions ────────────────────────────────────────────────────────────────

--- Whether xcodebuild can be used here. Returns a plain boolean, which is what
--- `runtime.capability` requires — returning a string is read as a VERSION, so a helpful
--- explanation turns a clean skip into a hard configuration error.
---
--- The pcall is load-bearing: `shell.run` RAISES when the binary is absent, and `check = false`
--- suppresses a non-zero exit, not a failure to spawn. Without it this predicate throws on
--- exactly the machines it exists to answer for.
---
--- `command` is a seam for proving that: pass a name that cannot exist and the false branch is
--- reachable from any platform, including one where Xcode is installed.
---@param command string|nil defaults to "xcodebuild"
---@return boolean
function xcodebuild.available(command)
	local ok, result = pcall(shell.run, { command or "xcodebuild", "-version" }, { check = false })
	return ok and result:ok()
end

--- List the tests a run would execute, without executing them. Builds first — Xcode cannot
--- enumerate what it has not compiled — so treat this as costing a build.
---@return string[] enabled, string[] disabled
function xcodebuild.enumerate(ctx, app, opts)
	opts = opts or {}
	local output = fresh_path(ctx, "enumeration", ".json")

	local argv, push = base_argv(app)
	push("test", "-enumerate-tests")
	push("-test-enumeration-format", "json")
	push("-test-enumeration-style", "flat")
	-- Write to a file rather than stdout: the enumeration JSON is otherwise appended to the
	-- build log, and finding it again means guessing where the log stopped.
	push("-test-enumeration-output-path", output)

	local result = run_argv(argv, app, opts)
	if not fs.exists(output) then
		error("xcodebuild.enumerate: no enumeration written\n" .. result.stdout .. result.stderr)
	end
	return xcodebuild.decode_enumeration(fs.read(output))
end

--- Compile the scheme and its test bundles without running anything. Pair with
--- `test{ without_building = true }` so many proofs share one build.
function xcodebuild.build_for_testing(ctx, app, opts)
	local argv, push = base_argv(app)
	push("build-for-testing")

	local result = run_argv(argv, app, opts)
	if not result:ok() then
		error("xcodebuild build-for-testing failed\n" .. result.stdout .. result.stderr)
	end
	return app
end

--- Run the scheme's tests and decode the result bundle.
---
--- opts: `only` / `skip` (identifier or list of them), `without_building`, `timeout`.
---
--- Returns `{ ok, code, cases, failures, passed, skipped, xcresult, output }`. A failing suite
--- is NOT an error — that is the outcome the caller is usually asserting about.
function xcodebuild.test(ctx, app, opts)
	opts = opts or {}

	-- xcodebuild refuses to overwrite an existing result bundle, so this has to be a path that
	-- does not exist yet inside a directory the scope will clean up.
	local xcresult = fresh_path(ctx, "run", ".xcresult")

	local argv, push = base_argv(app)
	push(opts.without_building and "test-without-building" or "test")
	push("-resultBundlePath", xcresult)

	local function push_filters(flag, value)
		if not value then
			return
		end
		for _, identifier in ipairs(type(value) == "table" and value or { value }) do
			push(flag .. identifier)
		end
	end
	push_filters("-only-testing:", opts.only)
	push_filters("-skip-testing:", opts.skip)

	local result = run_argv(argv, app, opts)
	local output = result.stdout .. result.stderr

	-- No bundle means the run died before testing — a compile error, a bad scheme, a missing
	-- destination. Surface the log; a decoded "zero tests" would read as an empty pass.
	if not fs.exists(xcresult) then
		error("xcodebuild produced no result bundle — the run failed before testing\n" .. output)
	end

	local dump = shell.run({
		"xcrun", "xcresulttool", "get", "test-results", "tests", "--path", xcresult, "--format", "json",
	}, { check = true, timeout = "300s" })

	local cases = xcodebuild.decode_results(dump.stdout)

	-- xcodebuild writes a bundle even for a run that never reached testing, such as a scheme that
	-- doesn't exist. A failed run that reports no case died before testing: raise with the log, as
	-- for a missing bundle, rather than hand back an empty result that reads as "zero tests".
	if not result:ok() and #cases == 0 then
		error("xcodebuild failed before running any test\n" .. output)
	end
	local failures, passed, skipped = {}, 0, 0
	for _, case in ipairs(cases) do
		if case.result == "Failed" then
			failures[#failures + 1] = case
		elseif case.result == "Passed" then
			passed = passed + 1
		elseif case.result == "Skipped" then
			skipped = skipped + 1
		end
	end

	return {
		ok = result:ok(),
		code = result.code,
		cases = cases,
		failures = failures,
		passed = passed,
		skipped = skipped,
		xcresult = xcresult,
		output = output,
	}
end

--- One line per failure — `identifier: message` — for use as an assertion label. Empty string
--- when nothing failed, so it reads correctly whether or not the expectation held.
---@param run table the value returned by `xcodebuild.test`
---@return string
function xcodebuild.summarize(run)
	local lines = {}
	for _, case in ipairs(run.failures) do
		local message = case.messages[1] or "no message recorded"
		lines[#lines + 1] = case.identifier .. ": " .. message
	end
	return table.concat(lines, "\n")
end

return xcodebuild
