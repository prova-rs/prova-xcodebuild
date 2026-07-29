---@meta xcodebuild
--- prova-xcodebuild — run Xcode test bundles and decode what they did.
---
--- Editor-only type stub for `require("xcodebuild")`: it gives consumers completion and
--- signatures and ships nothing at runtime. Keep it in sync with init.lua's public API.

---@class xcodebuild.Project
---@field project string|nil path to an .xcodeproj (relative to `cwd` when given)
---@field workspace string|nil path to an .xcworkspace
---@field scheme string
---@field destination string
---@field cwd string|nil
---@field configuration string|nil
---@field derived_data string|nil
---@field args string[] extra arguments appended to every invocation

---@class xcodebuild.ProjectOpts
---@field scheme string REQUIRED
---@field project string|nil one of `project` or `workspace` is REQUIRED
---@field workspace string|nil
---@field destination string|nil defaults to "platform=macOS"
---@field cwd string|nil directory every command runs from
---@field configuration string|nil e.g. "Debug"
---@field derived_data string|nil pin -derivedDataPath; nil lets Xcode share its cache
---@field args string[]|nil extra arguments appended to every invocation

---@class xcodebuild.Case
---@field identifier string bundle-qualified, usable as `-only-testing:<identifier>`
---@field name string the case's own name, e.g. "testNoControlIsAnonymous()"
---@field suite string|nil
---@field bundle string|nil
---@field result string xcresult's vocabulary: "Passed" | "Failed" | "Skipped" | "Expected Failure"
---@field duration number|nil seconds
---@field messages string[] failure text, empty when the case passed

---@class xcodebuild.Run
---@field ok boolean whether xcodebuild exited zero
---@field code integer
---@field cases xcodebuild.Case[] every case the run reported
---@field failures xcodebuild.Case[] the subset that failed
---@field passed integer
---@field skipped integer
---@field xcresult string path to the result bundle (removed with the scope)
---@field output string combined stdout/stderr of the xcodebuild invocation

---@class xcodebuild.TestOpts
---@field only string|string[]|nil identifiers to run, everything else excluded
---@field skip string|string[]|nil identifiers to exclude
---@field without_building boolean|nil use `test-without-building` (pair with build_for_testing)
---@field timeout string|nil defaults to "1200s"

local xcodebuild = {}

--- Describe what to drive. Returns a handle the other calls accept.
---@param opts xcodebuild.ProjectOpts
---@return xcodebuild.Project
function xcodebuild.project(opts) end

--- Whether xcodebuild can be used here. A plain boolean, as `runtime.capability` requires —
--- false rather than an error when the tool is absent.
---@param command string|nil binary to probe; defaults to "xcodebuild"
---@return boolean
function xcodebuild.available(command) end

--- List the tests a run would execute, without executing them. Builds first.
---@param ctx prova.Context
---@param app xcodebuild.Project
---@param opts table|nil
---@return string[] enabled, string[] disabled
function xcodebuild.enumerate(ctx, app, opts) end

--- Compile the scheme and its test bundles without running anything.
---@param ctx prova.Context
---@param app xcodebuild.Project
---@param opts table|nil
---@return xcodebuild.Project
function xcodebuild.build_for_testing(ctx, app, opts) end

--- Run the scheme's tests and decode the result bundle. A failing suite is a returned value,
--- not an error.
---@param ctx prova.Context
---@param app xcodebuild.Project
---@param opts xcodebuild.TestOpts|nil
---@return xcodebuild.Run
function xcodebuild.test(ctx, app, opts) end

--- Flatten `xcresulttool get test-results tests --format json` into one entry per case. Pure.
---@param document string|table
---@return xcodebuild.Case[]
function xcodebuild.decode_results(document) end

--- Decode `-enumerate-tests -test-enumeration-format json` into identifiers. Pure.
---@param document string|table
---@return string[] enabled, string[] disabled
function xcodebuild.decode_enumeration(document) end

--- One line per failure — `identifier: message` — for use as an assertion label.
---@param run xcodebuild.Run
---@return string
function xcodebuild.summarize(run) end

return xcodebuild
