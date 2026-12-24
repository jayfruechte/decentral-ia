# Reviewing Decentral IA

Design, documentation and code changes are welcome. Start with the [specification](Product%20specification.md) and [release tests](Implementation%20plan.md). Keep changes to one decision or related group of requirements per pull request.

## Propose an edit

1. Fork [jayfruechte/decentral-ia](https://github.com/jayfruechte/decentral-ia) and create a branch from `main`. You can also open a Markdown file on GitHub and use the pencil icon to propose an edit.
2. Explain the failure case or ambiguity. Update both documents when a requirement changes how the app should be tested.
3. Include a reproducible pass/fail check. For hardware observations, give the radio model, firmware, iOS version, preset and test conditions. Identify any assumptions that still need testing.
4. Preview the Markdown, check relative links and open a pull request against `jayfruechte/decentral-ia:main`. The maintainer reviews and merges proposals.

For tradeoffs that need discussion first, [open an issue](https://github.com/jayfruechte/decentral-ia/issues/new). Link to the relevant section and describe the outcome you recommend. Keep later-release work separate from first-release requirements.

## Code

- Add tests for changes to `ios/App/Core`, and say which checks you ran.
- The iPhone app makes no web requests. Its only connection is to a radio, or the test mesh, that the person picks.
- Never show a report as verified unless the map's owner verified it, and never imply the app can summon help.
- Fix map errors at [openstreetmap.org](https://www.openstreetmap.org). The next map build picks them up.
- By contributing, you license app code under GPL-3.0 and message format changes under Apache-2.0.

## Public review safety

Use fictional locations and identities in examples. Never submit real channel keys, private keys, QR credentials, sensitive logs or personal data. Use isolated test channels and clearly identified drills for radio testing. Do not copy GPL implementation material into the planned independent message format specification.
