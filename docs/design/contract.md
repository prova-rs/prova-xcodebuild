# Contract

This document states what `prova-xcodebuild` guarantees to the projects that depend on it. It is
the package's spec.

Each normative statement carries a `<!-- claim: id -->` anchor. A proof in `proofs/` names the claims
it proves with `covers`. `prova attest` fails on a claim that no passing proof covers, and `prova
specs backfill` fails on a proof that no claim backs.

## What is proven where

The decoding claims are proven against JSON recorded from real Xcode runs, in
`fixtures/recorded/`, and need no Xcode. The running claims need `xcodebuild` and `xcodegen`, and
their proofs skip without them.

CI runs on macOS and on Ubuntu. The macOS job runs every proof and attests every claim. The Ubuntu
job runs the decoding proofs, skips the rest, and attests the claims it can prove, one at a time by
address.

## Describing a project

<!-- claim: project-description -->
`xcodebuild.project(opts)` returns a handle for the other calls. It requires `opts.scheme` and one
of `opts.project` or `opts.workspace`, and raises an error without them. The destination defaults to
`platform=macOS`.

## Decoding results

<!-- claim: one-entry-per-case -->
`xcodebuild.decode_results(json)` returns one entry per test case, however deeply the result bundle
nests it. Each entry's `result` is xcresult's own word: `Passed`, `Failed`, `Skipped` or
`Expected Failure`.

<!-- claim: failure-messages -->
A failed case's entry carries the assertion text of each failure in `messages`.

<!-- claim: bundle-qualified -->
Each entry's `identifier` is `Bundle/Suite/case()`, the form `-only-testing:` accepts, and the entry
also carries its `bundle` and `suite`.

<!-- claim: decode-enumeration -->
`xcodebuild.decode_enumeration(json)` returns two lists, the enabled and the disabled tests, each as
identifiers that `-only-testing:` accepts verbatim.

<!-- claim: summarize -->
`xcodebuild.summarize(run)` returns one line per failure, `identifier: message`, and an empty string
when nothing failed.

## Running tests

<!-- claim: available -->
`xcodebuild.available(command)` returns `true` when the tool runs, and `false`, without raising,
when it's missing.

<!-- claim: test-run -->
`xcodebuild.test(ctx, app, opts)` runs the scheme's tests and returns `ok`, `code`, every decoded
case, the failures, and the counts of passed and skipped cases. A failing test suite isn't an error:
the result says so in `ok` and `failures`.

<!-- claim: selection -->
`opts.only` runs only the named cases, and `opts.skip` leaves the named cases out. Each takes one
identifier or a list.

<!-- claim: no-bundle-raises -->
When a run dies before testing, for example on a scheme that doesn't exist, `xcodebuild.test`
raises an error with the build log instead of reporting zero tests. A run counts as dying before
testing when it leaves no result bundle, or when it fails and its bundle reports no test case.

<!-- claim: runs-are-independent -->
Each call to `xcodebuild.test` or `xcodebuild.enumerate` writes its output to a path of its own, so
several runs in one test don't collide and each returns its own results.

<!-- claim: enumerate -->
`xcodebuild.enumerate(ctx, app)` lists the tests a run would execute, without running them.

<!-- claim: build-for-testing -->
`xcodebuild.build_for_testing(ctx, app)` compiles the scheme and its test bundles, and
`xcodebuild.test` with `opts.without_building` then runs them without compiling again.
