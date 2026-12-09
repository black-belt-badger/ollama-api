# Present

Reviewed baseline: main at `4733e4d`, 9 December 2026.

## What callers can rely on

The API prepares native Ollama requests and interprets supplied responses in pure Haskell. Each prepared operation pairs the method, destination and exact body bytes with the status and decoding rules for that request. Callers can exercise buffered JSON and bounded, incremental NDJSON processing with offline fixtures. The companion Client owns managed HTTP execution. Transport, credential lookup, file access, cancellation and resource lifetimes belong to the executor. [Architecture](../docs/developer/architecture/README.md) · [User guide](../docs/user/public-api-guide.md)

Preserve existing imports, exact legacy wire behavior and error precedence. Add richer projections through opt-in operations when existing callers depend on a narrower result. The configured-server profile is pinned to Ollama v0.40.19. Direct-cloud endpoints have their own contracts, and individual features can depend on the target model. The compatibility inventory records the routes, fields and qualifications established from upstream source and offline fixtures. [Server compatibility](../docs/developer/architecture/ollama-server-compatibility.md)

[PR #124](https://github.com/black-belt-badger/ollama-api/pull/124) delivered the native contract review for issues #97–#123.
It adds optional configured-server inference validation and tighter checks
on prepared replies and Create inputs. Existing inference builders retain
their request bytes. [Native options](../docs/user/public-api-guide.md#match-native-options-to-the-destination)

## What contributors must verify

Support six locked Linux x86-64 GHC plans from 9.2.8 through 9.12.4. The default development and verification-tools compiler is 9.10.3. Keep the public examples runnable offline from the shipped archive. Maintain the manual in Markdown and keep the rendered Haddock links usable through to the matching example source. [Compiler matrix](../README.md#verified-compiler-compatibility) · [Cookbook](../docs/user/cookbook.md)

Use the shared release verifier for local and CI checks. Build and test both the checkout and a fresh extraction of the exact Cabal source archive intended for upload. Check package contents, installed module visibility, dependencies, and downstream compilation and execution. Keep the small independent consumer until the paired release verifies the actual Client against the exact API candidate. [Contributor workflow](../CONTRIBUTING.md#local-verification) · [Why one archive](past.md#december-8--one-archive-for-the-paired-release)

## Release decisions still open

The development manifest declares 0.1.3.0. The GitHub release v0.1.2.0 points to the earlier `7ae3f69` tree. Main includes later verification and documentation work. On 8 December 2026 the public Hackage package URLs for both libraries returned HTTP 404. Check the publication channel again before reporting availability. [GitHub release](https://github.com/black-belt-badger/ollama-api/releases/tag/v0.1.2.0) · [API on Hackage](https://hackage.haskell.org/package/ollama-api) · [Client on Hackage](https://hackage.haskell.org/package/ollama-client)

The paired release is accepted work awaiting delivery. The reviewed Client and its installed examples have passed their earlier checks. The remaining gates include final public API and Haddock review, dependency and solver review, version selection, and verification of both exact candidates together. Candidate upload and final publication each require owner approval. API version 0.1.3.0 remains provisional. The project sequence puts the Ollama API, Client and Demo work and paired release before the return to SEC EDGAR. [Release issue](https://github.com/black-belt-badger/ollama-api/issues/25) · [Project sequence](https://github.com/black-belt-badger/agora/issues/16)
