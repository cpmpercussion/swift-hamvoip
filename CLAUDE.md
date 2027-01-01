# swift-hamvoip — agent instructions

Swift implementations of amateur radio VoIP protocols (AllStarLink/IAX2,
M17, later EchoLink). Apache-2.0, clean-room.

**Start here:** `docs/DEVELOPMENT-PLAN.md` is the task list. Pick the lowest
unblocked task, read its full entry plus §1 "How to work", and do exactly
that task. Requirements background: `docs/DESIGN-REQUIREMENTS.md`, which is
authoritative for **both** repos' requirement IDs.

**The app's task list is not here.** `APP-*` and `BLE-*` moved to
`currawong/docs/DEVELOPMENT-PLAN.md` on 2026-08-21; §1 and the requirements
still govern them. An app task that needs a library change gets a library task
here, on its own branch and PR, cited from the app's plan by ID.

## Hard rules (violations get the PR closed)

- **Clean-room:** never fetch/read/search source code of DroidStar, SvxLink,
  EchoLib, thebridge, iaxclient, Asterisk, or any other implementation of
  these protocols. Allowed sources: RFC 5456, the M17 spec, ITU-T G.711,
  fixtures already in this repo, and **expired** patents — a lapsed monopoly
  leaves the disclosure behind as a reference (LP-1). A patent still in force
  is not an allowed source; checking its status is not reading it.
- Line 1 of every Swift file: `// SPDX-License-Identifier: Apache-2.0`.
- No sockets in unit tests; network access only behind `DatagramTransport`.
- No third-party dependencies unless the plan task names one.
- One task per branch (`task/<id>`, or the branch a cloud session was given) per
  PR; `swift build && swift test` green before opening it, if you are on a Mac.

## From a cloud session

A cloud session runs on Linux, where this package does not build: `RadioCore`
needs Apple's audio frameworks. CI on GitHub's Macs compiles and tests it instead.

- Open the PR as a draft, mark it ready when every job is green, and say that CI
  ran the tests, not you.
- This replaces "verify before starting" in §1: check that the latest CI run on
  `main` is green.
- For a change the app will use, run Currawong's `CI` workflow with `library_ref`
  set to your branch before asking for a merge. It builds and tests the app
  against the change.
- Nothing CI can run proves audio on a device or a live node. Say what still needs
  trying, and by whom.

## Releasing

The app sees only releases, so a fix is not delivered until it is tagged.

1. Open a release PR titled `Release vX.Y.Z`. Move `[Unreleased]` in
   `CHANGELOG.md` under the version and its date, add the compare link at the
   foot, and mark the tasks done in the plan. While the major version is 0, a
   change that breaks the app's build raises the minor version, and anything else
   the patch.
2. The maintainer merges it. Only rebase merges are allowed here, which rewrite
   commit hashes, so **never tag a branch**: tag `main` after the merge, once its
   CI is green.
3. **Publish only when the maintainer has asked for that release.** A published
   version cannot be taken back from anyone who has resolved it. Create a GitHub
   release named `vX.Y.Z` targeting the merged commit, which also makes the tag.
4. In Currawong, run `scripts/bump-library.py X.Y.Z` and open that PR.
