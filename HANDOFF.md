# Handoff: Claude to ChatGPT, 2026-12-24

**Update, later the same day:** Claude has the iPhone app again and ChatGPT has the desktop. Current work is in [issue 22](https://github.com/jayfruechte/decentral-ia/issues/22); where this page differs, go by the issue.

Read [AGENTS.md](AGENTS.md) first; it has the rules and where things stand.

## Start from `main`
Earlier desktop work lived on `desktop/station`. It's all merged, and `main` has moved well past it.

    git fetch origin && git switch main && git pull

There are no open pull requests and no unfinished branches.

## Check your setup
iPhone (Xcode 27 or later, XcodeGen), from `ios/`:

    xcodegen generate
    xcodebuild -project DecentralIA.xcodeproj -scheme DecentralIA -destination 'platform=iOS Simulator,name=iPhone 17' test

Desktop (Python 3.12, Node 24), from `desktop/`:

    python -m pip install -r requirements.txt pytest httpx
    python -m pytest -q
    npm --prefix web ci && npm --prefix web run build

At handoff: 76 iPhone and 40 desktop tests passed. The "Desktop previews" workflow on GitHub runs the browser drill and packaging on Windows and Linux. No workflow runs the iPhone tests, so run them yourself. Details: [ios/CLAUDE.md](ios/CLAUDE.md), [desktop/README.md](desktop/README.md), [test mesh](tools/testmesh/README.md).

## TestFlight
Build 0.1.0 (7) is the current build. To upload another, ask the owner, post in issue 22, then run `ios/scripts/upload.sh` with the Mac unlocked. Raise `CURRENT_PROJECT_VERSION` first and update `ios/TestFlight/WhatToTest.en-US.txt`. Don't push `v*` tags.

## What to do next, in order
1. Fix whatever the owner finds trying the latest build on their iPhone.
2. When the radio arrives, work through [ios/HARDWARE-TESTS.md](ios/HARDWARE-TESTS.md). Nothing has run on a real iPhone or radio: Bluetooth, camera QR scanning, the Keychain and airtime are untested.
3. Close the desktop gaps: it ignores the radio's `QueueStatus` (a refused packet can read "Handed to radio"), can't replace a lost identity key, and has fixed `HERE` limits (60 seconds, 100 m).
4. Before a public release: check GPL-3.0 against App Store terms.

## Ask the owner first
- Custom categories or linked follow-up reports: both change the format the two apps share.
- Sync, internet relays or sending SOS.
- Any public release or App Review submission.

## Decisions to keep
The list is in [ios/CLAUDE.md](ios/CLAUDE.md) under Decisions. Also from the latest work: distances are in miles from a point the user picks (the app doesn't follow them), and the distance filter never hides distress messages or reports without a location.
