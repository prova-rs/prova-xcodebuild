# prova-xcodebuild

A library package for [Prova](https://github.com/prova-rs/prova) — run Xcode test bundles and
decode what they did.

`xcodebuild test` reports through a build log and an `.xcresult` bundle. A suite that shells out
to it can only grep for `TEST SUCCEEDED`, which collapses every case into one opaque pass/fail
and throws away the assertion text. This package runs the same commands and decodes the results
instead: **one entry per test case**, with its identifier, outcome, duration, and — when it
failed — the message.

It drives XCTest, Swift Testing and XCUITest alike, because it works at the scheme level. What
it is *not* is a UI driver: the assertions live in your Swift test bundle, and this package runs
that bundle and reads the results. To drive an app you do **not** own, you want
[prova-macos-ui](https://github.com/anemnez/prova-macos-ui) instead.

## Use it

Declare it in your `prova.toml` (prova 0.30 or later):

```toml
[dependencies]
xcodebuild = "prova-rs/prova-xcodebuild@v1"
```

```lua
local xcodebuild = require("xcodebuild")

local app = xcodebuild.project({
  project = "MyApp.xcodeproj",       -- or workspace = "MyApp.xcworkspace"
  scheme = "MyApp",
  cwd = repo_root,
})

prova.test("the UI suite passes", { requires = { "xcodebuild" } }, function(t)
  local run = xcodebuild.test(t, app)
  t:expect(run.failures, xcodebuild.summarize(run)):is_empty()
end)
```

When that goes red it names the case and quotes the assertion, instead of reporting that a build
log did not contain a string.

### One prova node per Xcode case

`enumerate` lists cases without running them, so a suite can emit a node each — and
`prova -k testNoControlIsAnonymous` then re-runs exactly that one:

```lua
local built = prova.fixture("built", Scope.File, function(ctx)
  return xcodebuild.build_for_testing(ctx, app)
end)

for _, id in ipairs(xcodebuild.enumerate(ctx, app)) do
  prova.test(id, { requires = { "xcodebuild" } }, function(t)
    local run = xcodebuild.test(t, t:use(built), { only = id, without_building = true })
    t:expect(run.failures, xcodebuild.summarize(run)):is_empty()
  end)
end
```

Enumeration compiles the scheme, so this trades a build at collection time for per-case
reporting and selection. Worth it for a large bundle; overkill for four tests.

## API

**`xcodebuild.project(opts)`** → a handle every other call accepts. `scheme` is required, as is
one of `project` / `workspace`. Optional: `destination` (default `platform=macOS`), `cwd`,
`configuration`, `derived_data`, `args`.

**`xcodebuild.test(ctx, app, opts?)`** →
`{ ok, code, cases, failures, passed, skipped, xcresult, output }`.
`opts`: `only` / `skip` (identifier or list), `without_building`, `timeout`.
A failing suite is a returned value, not an error — that is usually the thing you are asserting
about. It *does* raise when no result bundle was produced at all, since a run that died before
testing would otherwise decode as an empty pass.

**`xcodebuild.build_for_testing(ctx, app, opts?)`** — compile once; pair with
`test{ without_building = true }`. In this repo's own self-test that takes a run from 14.5s to
1.4s.

**`xcodebuild.enumerate(ctx, app, opts?)`** → `enabled, disabled` identifier lists, each usable
verbatim as `-only-testing:<identifier>`.

**`xcodebuild.available()`** → boolean, for `runtime.capability`. Plain boolean on purpose: a
predicate returning a *string* is read as a version, which turns a helpful skip message into a
hard configuration error.

**`xcodebuild.decode_results(json)`** / **`xcodebuild.decode_enumeration(json)`** — pure
functions over the JSON text. Exposed because they are the part that is testable without Xcode.

**`xcodebuild.summarize(run)`** → one `identifier: message` line per failure; `""` when none.

### A case

```lua
{
  identifier = "MyAppUITests/AccessibilityTests/testNoControlIsAnonymous()",  -- feeds -only-testing:
  name       = "testNoControlIsAnonymous()",
  suite      = "AccessibilityTests",
  bundle     = "MyAppUITests",
  result     = "Passed",   -- xcresult's vocabulary; also Failed / Skipped / Expected Failure
  duration   = 3.08,       -- seconds
  messages   = {},         -- the assertion text when it failed
}
```

`identifier` is bundle-qualified deliberately. xcresult reports `nodeIdentifier` as
`Suite/case()`, but `-only-testing:` wants the bundle too; it is recovered from
`nodeIdentifierURL`. Without that, re-running one failed case silently matches nothing.

## Requirements

Xcode at test time. Gate with `requires = { "xcodebuild" }` so tests skip cleanly where it is
absent — on Linux CI, for instance.

The decoding half has no such requirement, which is why this package's own decoding proofs run
anywhere: they read JSON recorded from real Xcode runs, under `fixtures/recorded/`.
`xcresulttool`'s CLI has changed across Xcode releases (the legacy API was deprecated in 16), so
when it changes again those recorded fixtures are where it surfaces — as a diff, rather than as
a mystery in somebody's CI.

## Design

The package's contract lives in [`docs/design/contract.md`](docs/design/contract.md), declared as
Prova's spec source in `prova.toml`. Each normative statement there carries a `<!-- claim: id -->`
anchor, and each proof in `proofs/` names the claims it proves with `covers`. CI runs on macOS,
where every proof runs and `prova attest` checks every claim, and on Ubuntu, where only the
decoding proofs run and CI checks those claims by address.

## Develop

```bash
prova                        # decoding proofs run anywhere; the rest need Xcode + xcodegen
prova package lint init.lua  # check the namespacing grammar
prova attest                 # every claim proven; passes only where Xcode ran the suite
prova specs backfill         # every proof backed by a claim
```

When you change the API, update the contract first, then the proof that covers the claim, then the
code.

The running proofs generate a throwaway Xcode project from `fixtures/sample/` — a unit-test
bundle with no host app, so it runs headlessly in under a second. It ships one passing test, one
failing test and one skip on purpose: a fixture where everything passed could not prove that
failures survive the round trip through xcresult, which is the only reason the decoder exists.

The **Test** workflow runs the self-test on every push; the **Release** workflow (dispatched
manually) tags the next version so consumers can pin `prova-rs/prova-xcodebuild@vX.Y.Z`.

MIT licensed.
