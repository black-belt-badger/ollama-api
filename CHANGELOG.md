# Changelog

Versions before 0.1.3.0 record pre-Hackage development history.

## 0.1.3.0

Published on 23 December 2026. This first Hackage release established the
[public API and behavior baseline](https://hackage.haskell.org/package/ollama-api-0.1.3.0).

- Reject misplaced leap seconds in process expiry times and accept hour-only
  offsets consistently across supported time versions.
- Added configured-server preflight checks for Chat and Generate options.
  Prepared inference replies check explicit alternative counts and preserve
  tool argument bytes without re-decoding each tool call.
- Prepared single Chat requires a message for nonempty conversation input.
  Prepared single Generate requires a string response to a nonempty prompt
  from the configured server's local and manifest-backed branches. Explicit
  empty text remains valid and Cloud proxy replies can still omit the field.
- Tightened prepared reply validation for embeddings, lifecycle, account,
  inventory and web search. Create validates file maps, draft quantization
  prerequisites, manifest-list conflicts and case-folded struct keys.
- Tightened legacy Tags and web search envelopes, lifecycle byte counts,
  Create options, wire timestamps and explicit search result limits. The
  contributor guide records the affected public functions and behavior.
- Stage release candidates from Cabal's source list and run both Hspec
  builds independently of inherited Hspec filters.
- Shipped a downstream offline Chat app with examples of rejected status,
  malformed response and EOF before the terminal stream record. The public
  module index and release-matched Haddock lead readers to the examples.
- Documented the Contracts, legacy Chat and legacy Generate declarations.
  The Hackage documentation check repairs generated instance links and
  verifies the extracted archive.
- Added an independent tests-enabled GHC 9.2.8 Cabal job for the supported
  `th-compat` 0.1.3 runtime resolution.
- Require fixed versions of `scientific` (0.3.10.0), `text-iso8601`
  (0.1.1.2), and `unordered-containers` (0.2.21.1) or later in the library
  dependency plan. See [HSEC-2026-0011], [HSEC-2026-0012],
  [HSEC-2026-0007], and [HSEC-2026-0018].
- Updated distribution documentation for the implemented `ollama-client`
  and the coordinated first Hackage release.
- Allowed compatible QuickCheck 2.15 updates in the test suites. The
  checked Stack plans continue to use QuickCheck 2.15.0.1.

## 0.1.2.0

- Audited the 29-route native v0.40.19 profile. Added opt-in runner
  selection, inference controls and metadata, Chat template tool fields,
  deprecated Generate continuation, enriched inventory and decision
  results, and decoding of native error envelopes.
- Added `prepareLegacyEmbeddings` for `POST /api/embeddings`, with one
  required string prompt and a typed double-precision vector.
- Added six prepared local account, session and experimental operations,
  including the legacy signout alias and typed model recommendations.
- Added prepared configured-server readiness and status for `HEAD /`,
  `GET /`, `HEAD /api/version`, `HEAD /api/tags` and `GET /api/status`.
- Added opt-in `prepareTagsDiscovery` and `prepareShowDiscovery` for
  best-effort catalogues, with full unsigned 64-bit sizes and explicit
  field states for remote markers and capabilities.
- Adopted the MIT licence and individual author and maintainer metadata.
- Added prepared discovery and lifecycle operations for catalog, model
  details, running models, version, create, pull, push, copy and delete.
- Added prepared System One, account usage and balance, and web search and
  fetch. Reused the request views and framer from 0.1.1.0.
- Added an offline Chat quickstart and an endpoint cookbook with compiled
  public examples, including prepared Chat request controls and Tags discovery.
- Added Linux builds for GHC 9.2.8 through 9.12.4, Haskell package verification,
  and checks of Haddock, the source distribution and installed consumers.
- Raised the Aeson minimum to 2.2.5.1 for HSEC-2026-0007.

## 0.1.1.0

- Introduced the pure `Ollama.Native.Contracts`, `Ollama.Native.Operations`
  and `Ollama.Native.Framing` modules for prepared Chat and Generate, embedding,
  and blob discovery and upload metadata.

## 0.1.0.0

- Established the standalone wire-contract baseline. The legacy modules
  preserve exact request bytes, response decoding and error precedence.

[HSEC-2026-0007]: https://haskell.github.io/security-advisories/advisory/HSEC-2026-0007.html
[HSEC-2026-0011]: https://haskell.github.io/security-advisories/advisory/HSEC-2026-0011.html
[HSEC-2026-0012]: https://haskell.github.io/security-advisories/advisory/HSEC-2026-0012.html
[HSEC-2026-0018]: https://haskell.github.io/security-advisories/advisory/HSEC-2026-0018.html
