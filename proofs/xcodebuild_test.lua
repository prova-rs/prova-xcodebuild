-- Self-test for prova-xcodebuild. `require("xcodebuild")` resolves to THIS package — prova.toml
-- declares it as a path package at "." — so the suite proves the package exactly the way a
-- consumer uses it.
--
-- Two tiers, deliberately:
--
--   * The DECODING proofs are pure and hermetic. They read JSON recorded from real Xcode runs
--     (fixtures/recorded/) and never invoke a tool, so they run everywhere — including Linux CI
--     — and they are the reason this package exists at all. If xcresulttool's shape changes, this
--     is where it surfaces, with a diff instead of a mystery.
--   * The RUNNING proofs drive a real scheme and are gated on Xcode being present. They skip
--     cleanly where it is not.

local workspace = require("prova.workspace")
local xcodebuild = require("xcodebuild")

local RECORDED = prova.root .. "/fixtures/recorded"

-- Each proof names the claims in docs/design/contract.md it proves with `covers`.
local C = "docs/design/contract.md#"

-- ── Decoding: pure, hermetic, runs anywhere ────────────────────────────────

local function by_name(cases, name)
	for _, case in ipairs(cases) do
		if case.name == name then
			return case
		end
	end
	return nil
end

prova.test("decodes one entry per test case, whatever the tree depth", {
	covers = { C .. "one-entry-per-case" },
	proves = "xcresult nests cases under plan → bundle → suite, and the nesting has changed "
		.. "between Xcode releases. Consumers want a flat list; walking for it is exactly the "
		.. "work nobody should repeat per suite.",
}, function(t)
	local cases = xcodebuild.decode_results(fs.read(RECORDED .. "/test-results.json"))

	t:expect(cases, "every case, flattened"):has_length(3)
	t:expect(by_name(cases, "testPasses()").result):equals("Passed")
	t:expect(by_name(cases, "testFails()").result):equals("Failed")
	t:expect(by_name(cases, "testSkips()").result):equals("Skipped")
end)

prova.test("carries the failure message out of the result bundle", {
	covers = { C .. "failure-messages" },
	proves = "this is the whole point. Grepping a build log for TEST SUCCEEDED tells you "
		.. "something broke; the assertion text tells you what. A decoder that dropped it "
		.. "would leave consumers no better off than shell.run.",
}, function(t)
	local cases = xcodebuild.decode_results(fs.read(RECORDED .. "/test-results.json"))
	local failed = by_name(cases, "testFails()")

	t:expect(failed.messages, "one message"):has_length(1)
	t:expect(failed.messages[1], "the assertion text survives"):contains("failing on purpose")
end)

prova.test("qualifies identifiers with the bundle so they can be fed back to -only-testing:", {
	covers = { C .. "bundle-qualified" },
	proves = "xcresult reports `nodeIdentifier` as Suite/case(), but -only-testing: wants "
		.. "Bundle/Suite/case(). Without the bundle recovered from nodeIdentifierURL, re-running "
		.. "one failed case — the reason to decode at all — silently matches nothing.",
}, function(t)
	local cases = xcodebuild.decode_results(fs.read(RECORDED .. "/test-results.json"))
	local failed = by_name(cases, "testFails()")

	t:expect(failed.identifier):equals("SampleTests/SampleTests/testFails()")
	t:expect(failed.bundle):equals("SampleTests")
	t:expect(failed.suite):equals("SampleTests")
end)

prova.test("decodes an enumeration into identifiers usable verbatim", {
	covers = { C .. "decode-enumeration" },
	proves = "enumeration is what lets a suite emit one prova node per Xcode case. The "
		.. "identifiers must come out in the exact form -only-testing: accepts, or the mapping "
		.. "from prova selection to Xcode selection breaks.",
}, function(t)
	local enabled, disabled = xcodebuild.decode_enumeration(fs.read(RECORDED .. "/enumeration.json"))

	t:expect(enabled, "three enabled"):has_length(3)
	t:expect(enabled, "fully qualified"):contains("SampleTests/SampleTests/testPasses()")
	t:expect(disabled, "none disabled"):is_empty()
end)

prova.test("summarizes failures as identifier and message", {
	covers = { C .. "summarize" },
	proves = "a consumer's assertion label should name the case and say why. Building that "
		.. "string per suite is boilerplate; getting it wrong makes a red run unreadable.",
}, function(t)
	local cases = xcodebuild.decode_results(fs.read(RECORDED .. "/test-results.json"))
	local summary = xcodebuild.summarize({ failures = { by_name(cases, "testFails()") } })

	t:expect(summary):contains("SampleTests/SampleTests/testFails()")
	t:expect(summary):contains("failing on purpose")
	t:expect(xcodebuild.summarize({ failures = {} }), "empty when nothing failed"):equals("")
end)

prova.test("rejects a project description that cannot be run", {
	covers = { C .. "project-description" },
	proves = "a missing scheme is a typo, and it should fail where it was written rather than "
		.. "600 seconds later as an inscrutable xcodebuild usage error.",
}, function(t)
	t:expect(pcall(xcodebuild.project, { project = "App.xcodeproj" }), "no scheme"):is_falsy()
	t:expect(pcall(xcodebuild.project, { scheme = "App" }), "neither project nor workspace")
		:is_falsy()

	local app = xcodebuild.project({ workspace = "App.xcworkspace", scheme = "App" })
	t:expect(app.scheme):equals("App")
	t:expect(app.workspace):equals("App.xcworkspace")
	t:expect(app.destination, "the default destination"):equals("platform=macOS")
end)

-- ── Running: gated on Xcode ────────────────────────────────────────────────

local function xcode(...)
	return { requires = { "xcodebuild", "xcodegen" }, covers = { ... } }
end

-- Generated into a scratch copy so no .xcodeproj is ever written into this repo.
local sample = prova.fixture("sample-scheme", Scope.File, function(ctx)
	local ws = workspace.create(ctx)
	shell.run({ "cp", "-R", prova.root .. "/fixtures/sample/.", ws.path }, { check = true })
	shell.run({ "xcodegen", "generate" }, { cwd = ws.path, check = true, timeout = "300s" })
	return xcodebuild.project({ project = "Sample.xcodeproj", scheme = "Sample", cwd = ws.path })
end)

prova.test("runs a real scheme and reports every case", xcode(C .. "test-run"), function(t)
	local run = xcodebuild.test(t, t:use(sample))

	t:expect(run.ok, "the fixture has a failing test, so the run is red"):is_falsy()
	t:expect(run.cases, "all three reported"):has_length(3)
	t:expect(run.passed):equals(1)
	t:expect(run.skipped):equals(1)
	t:expect(run.failures, "one failure"):has_length(1)
	t:expect(run.failures[1].messages[1]):contains("failing on purpose")
end)

prova.test("selection narrows the run to named cases", xcode(C .. "selection", C .. "runs-are-independent"), function(t)
	local run = xcodebuild.test(t, t:use(sample), {
		only = "SampleTests/SampleTests/testPasses()",
	})

	t:expect(run.ok, "only the passing case ran"):is_true()
	t:expect(run.cases, "and it was the only one"):has_length(1)
	t:expect(run.cases[1].name):equals("testPasses()")

	local without = xcodebuild.test(t, t:use(sample), {
		skip = { "SampleTests/SampleTests/testFails()", "SampleTests/SampleTests/testSkips()" },
	})
	t:expect(without.ok, "the failing case was left out"):is_true()
	t:expect(without.cases, "skip removed the two named cases"):has_length(1)
	t:expect(without.cases[1].name):equals("testPasses()")
end)

prova.test("a run that dies before testing raises with the log", xcode(C .. "no-bundle-raises"), function(t)
	local app = t:use(sample)
	local broken = xcodebuild.project({ project = app.project, scheme = "NoSuchScheme", cwd = app.cwd })
	local ok, err = pcall(xcodebuild.test, t, broken)
	t:expect(ok, "no result bundle is an error, not zero tests"):is_false()
	t:expect(tostring(err)):contains("before")
	t:expect(tostring(err), "the build log comes with it"):contains("NoSuchScheme")
end)

prova.test("enumerates without running", xcode(C .. "enumerate"), function(t)
	local enabled = xcodebuild.enumerate(t, t:use(sample))

	t:expect(enabled, "found the fixture's cases"):has_length(3)
	t:expect(enabled):contains("SampleTests/SampleTests/testFails()")
end)

prova.test("build_for_testing lets many runs share one compile", xcode(C .. "build-for-testing"), function(t)
	local app = xcodebuild.build_for_testing(t, t:use(sample))
	local run = xcodebuild.test(t, app, {
		without_building = true,
		only = "SampleTests/SampleTests/testPasses()",
	})

	t:expect(run.ok):is_true()
	t:expect(run.cases):has_length(1)
end)

prova.test("available() answers false for a missing tool instead of raising", {
	covers = { C .. "available" },
	proves = "the predicate exists to be called where Xcode may be ABSENT, and that is exactly "
		.. "where `shell.run` raises: `check = false` suppresses a non-zero exit, not a failure "
		.. "to spawn. runtime.capability reads a raised error as a hard config failure rather "
		.. "than a skip, so throwing here breaks every consumer on a machine without Xcode. "
		.. "This shipped broken and the Linux CI job caught it within a minute of the first "
		.. "push — hence the probe seam, so the false branch is reachable from any platform.",
}, function(t)
	t:expect(xcodebuild.available("prova-xcodebuild-no-such-binary")):equals(false)
	t:expect(type(xcodebuild.available()), "and a boolean either way"):equals("boolean")
end)
