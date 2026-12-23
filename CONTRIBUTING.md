# Reviewing Decentral IA

This round is for design and documentation changes before implementation. Start with the [specification](Product%20specification.md) and [release tests](Implementation%20plan.md). Keep changes to one decision or related group of requirements per pull request.

## Propose an edit

1. Fork [jayfruechte/decentral-ia](https://github.com/jayfruechte/decentral-ia) and create a branch from `main`. You can also open a Markdown file on GitHub and use the pencil icon to propose an edit.
2. Explain the failure case or ambiguity. Update both documents when a requirement changes how the app should be tested.
3. Include a reproducible pass/fail check. For hardware observations, give the radio model, firmware, iOS version, preset and test conditions. Identify any assumptions that still need testing.
4. Preview the Markdown, check relative links and open a pull request against `jayfruechte/decentral-ia:main`. The maintainer reviews and merges proposals.

For tradeoffs that need discussion first, [open an issue](https://github.com/jayfruechte/decentral-ia/issues/new). Link to the relevant section and describe the outcome you recommend. Keep later-release work separate from first-release requirements.

## Public review safety

Use fictional locations and identities in examples. Never submit real channel keys, private keys, QR credentials, sensitive logs or personal data. Use isolated test channels and clearly identified drills for radio testing. Do not copy GPL implementation material into the planned independent message format specification.
