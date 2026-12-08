# Present

The library prepares native Ollama requests and interprets supplied responses using pure Haskell functions. A prepared operation pairs its request with the rules for decoding that response. Callers can inspect the bytes and exercise buffered and streaming operations offline.

Keep HTTP, credential lookup, resource limits and cancellation in the caller or companion Client. Preserve the existing legacy imports and their documented wire behavior when extending the Native API. The [architecture](../docs/developer/architecture/README.md) explains these choices. The [server compatibility inventory](../docs/developer/architecture/ollama-server-compatibility.md) identifies supported routes, fields and upstream qualifications.

## Release verification

Contributors and CI use the same verification entry point for a checkout
and its release candidate. The exact source archive must build from a fresh
extraction and contain the documented examples and guides. A downstream
package must build and run against the library from that archive with the
intended public module visibility and dependency boundary. See the
[contributor verification workflow](../CONTRIBUTING.md#local-verification).

## Accepted work awaiting delivery

The paired Hackage release requires verified API and Client packages and installed examples. Candidate upload and final publication each require owner approval. [Release issue #25](https://github.com/black-belt-badger/ollama-api/issues/25)

## Release state and sequence

The development manifest declares `0.1.2.0`. The GitHub release
`v0.1.2.0` identifies an earlier revision. See the [dated release
audit](past.md#2026-12-08--release-state-audit) and check Hackage directly
before reporting availability.

The [latest integrated rehearsal](past.md#one-archive-for-the-paired-release)
covers the canonical archive workflow at `c951c22`. The [earlier baseline](past.md#2026-12-08--repository-standardization-integrated)
records the shared agent setup, documentation and tooling layout, native test
split and acceptance hold at `7b72eaa`. The [standardization ticket](https://github.com/black-belt-badger/ollama-api/issues/64)
has since closed. SEC EDGAR follows the Ollama API, Client and Demo work and
the paired release.
