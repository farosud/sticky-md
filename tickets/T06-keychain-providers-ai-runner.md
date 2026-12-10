# T06: Keychain, provider config and the @ai runner

Repo: `farosud/sticky-md (StickyKit part, PR 1) + farosud/sticky-md-app (Keychain wiring, PR 2)`. Depends on T03 (PR 1), T05 (PR 2).

## Goal
`@ai`/`/do` lines run against any OpenAI-compatible endpoint chosen in the folder config, and the answer is written into a result block under the line. API keys live only in the macOS Keychain.

## Acceptance criteria
- [ ] StickyKit: `ProviderConfig` parsed from `sticky.config.yml` (`openai-compatible` only; `api_key_ref: keychain:<name>`).
- [ ] StickyKit: `SecretStore` protocol (no Keychain code in StickyKit); OpenAI-compatible chat client using URLSession; tested against a local stub server, no real network in tests.
- [ ] StickyKit: result block written/replaced by action `id` per the v0.2 marker grammar; `-->` escaped; only the block's lines change.
- [ ] App: Keychain-backed `SecretStore`; settings UI to add a provider key; key never logged, never written to files.
- [ ] Manual check documented: Ollama on localhost and OpenRouter (Emi's key, entered by Emi) both write a result.
- [ ] Test asserts no key string appears in any written note/config.

## Files in scope
StickyKit: `Sources/StickyKit/**`, `Tests/StickyKitTests/**`. App: `Sources/**`, `Tests/**`, settings UI files.

## Test command
`swift format lint --strict --recursive Package.swift Sources Tests && swift build --build-tests && swift test`

## Process
Follow AGENTS.md. Open a PR against `main` with test evidence. Do not merge.
