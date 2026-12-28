# Present

## Release status

[ollama-api 0.1.3.0](https://hackage.haskell.org/package/ollama-api-0.1.3.0)
was published on 23 December 2026. Its public imports, wire behavior and
error precedence form the [compatibility baseline](../CONTRIBUTING.md#compatibility-policy).

- [PR #152](https://github.com/black-belt-badger/ollama-api/pull/152) landed on
  `main` at `fb718dbacd25f9a1ae3507c7bc15da5aafd61962`.
  [Tag v0.1.3.0](https://github.com/black-belt-badger/ollama-api/tree/v0.1.3.0)
  points there. All six locked plans and the independent Cabal job passed
  on that [main push](https://github.com/black-belt-badger/ollama-api/actions/runs/51340978065).
- The [published source archive](https://hackage.haskell.org/package/ollama-api-0.1.3.0/ollama-api-0.1.3.0.tar.gz)
  has SHA-256 `82e4d4c321d8182dc9939a942cbc789d85537b2bc19a8bd97284ede10ac62ac4`.
  [#91 records public-index installation](https://github.com/black-belt-badger/ollama-api/issues/91#issuecomment-7999290543)
  and the [permanent Haddock and Contents check](https://github.com/black-belt-badger/ollama-api/issues/91#issuecomment-7999709384).
- [#25](https://github.com/black-belt-badger/ollama-api/issues/25) confirms
  coordinated publication with ollama-client 0.1.0.0 and ollama-demo 0.1.0.0.
  Local embeddings were verified with `all-minilm`. Direct Ollama Cloud
  embeddings remain unverified.

The [28 December 2026 check](past.md#december-28--checking-the-published-api)
confirmed the archive digest and tag against `main`. Future candidate uploads
require owner approval. Publication and tagging require separate approval.

## What callers can rely on

The API prepares native Ollama requests and interprets supplied responses in pure Haskell. Each prepared operation pairs the method, destination and exact body bytes with the status and decoding rules for that request. Callers can exercise buffered JSON and bounded, incremental NDJSON processing with offline fixtures. The companion Client owns managed HTTP execution. Transport, credential lookup, file access, cancellation and resource lifetimes belong to the executor. [Architecture](../docs/developer/architecture/README.md) · [User guide](../docs/user/public-api-guide.md)

Add richer projections through opt-in operations when existing callers depend on a narrower result. The configured-server profile is pinned to Ollama v0.40.19. Direct-cloud endpoints have their own contracts, and individual features can depend on the target model. The compatibility inventory records the routes, fields and qualifications established from upstream source and offline fixtures. [Server compatibility](../docs/developer/architecture/ollama-server-compatibility.md)

The native contract review for issues #97–#123 landed in PR #124. The
integrated code adds optional configured-server inference validation and
tighter checks on prepared replies and Create inputs. Existing inference
builders retain their request bytes. [Merged PR](https://github.com/black-belt-badger/ollama-api/pull/124) ·
[Native options](../docs/user/public-api-guide.md#match-native-options-to-the-destination)

Main at `f4e81a7` requires a message in prepared buffered Chat replies to
a nonempty message list. Empty-input probes and stream terminators still
accept omission. PR #130 integrated at `b9cd41a` and requires string response
text in buffered Generate replies to a nonempty prompt from the configured
server's local and manifest-backed branches. Explicit empty text is valid.
Direct and explicitly proxied Cloud replies retain their omitted-text
fallback.
[#128](https://github.com/black-belt-badger/ollama-api/issues/128) ·
[#129](https://github.com/black-belt-badger/ollama-api/issues/129)

## What contributors must verify

Support six locked Linux x86-64 GHC plans from 9.2.8 through 9.12.4 and the
[independent Cabal job](../CONTRIBUTING.md#reproduce-a-ci-job) on 9.2.8.
Use 9.10.3 for development and verification tools. Keep the public examples runnable
offline from the shipped archive. Maintain the manual in Markdown and keep
the rendered Haddock links usable through to the matching example source.
[Compiler matrix](../README.md#verified-compiler-compatibility) · [Cookbook](../docs/user/cookbook.md)

Use the [release verifier](../CONTRIBUTING.md#local-verification) locally and in CI.
Build and test both the checkout and a fresh extraction of the
[same Cabal archive](past.md#december-8--one-archive-for-the-paired-release).
Check package contents, installed module visibility, dependencies and the
independent downstream consumer.
