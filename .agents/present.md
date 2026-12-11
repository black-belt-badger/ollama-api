# Present

Baseline for integrated behavior is `main` at
`bacb58e6f70cd93af4ee83f0c387b2d59c7a6347`, checked on 10 December 2026.

## What callers can rely on

The API prepares native Ollama requests and interprets supplied responses in pure Haskell. Each prepared operation pairs the method, destination and exact body bytes with the status and decoding rules for that request. Callers can exercise buffered JSON and bounded, incremental NDJSON processing with offline fixtures. The companion Client owns managed HTTP execution. Transport, credential lookup, file access, cancellation and resource lifetimes belong to the executor. [Architecture](../docs/developer/architecture/README.md) · [User guide](../docs/user/public-api-guide.md)

Use the first Hackage release as the baseline for published imports, wire behavior and error precedence. Add richer projections through opt-in operations when existing callers depend on a narrower result. The configured-server profile is pinned to Ollama v0.40.19. Direct-cloud endpoints have their own contracts, and individual features can depend on the target model. The compatibility inventory records the routes, fields and qualifications established from upstream source and offline fixtures. [Server compatibility](../docs/developer/architecture/ollama-server-compatibility.md)

The native contract review for issues #97–#123 landed in PR #124. The
integrated code adds optional configured-server inference validation and
tighter checks on prepared replies and Create inputs. Existing inference
builders retain their request bytes. [Merged PR](https://github.com/black-belt-badger/ollama-api/pull/124) ·
[Native options](../docs/user/public-api-guide.md#match-native-options-to-the-destination)

Main at `f4e81a7` requires a message in prepared buffered Chat replies to
a nonempty message list. Empty-input probes and stream terminators still
accept omission. The follow-up documents empty Chat content and adds a
pending requirement for string response text in buffered Generate replies
to a nonempty prompt from the configured server's local and manifest-backed
branches. Direct and explicitly proxied Cloud replies retain their
omitted-text fallback pending stronger upstream evidence.
[#128](https://github.com/black-belt-badger/ollama-api/issues/128) ·
[#129](https://github.com/black-belt-badger/ollama-api/issues/129)

## What contributors must verify

Support six locked Linux x86-64 GHC plans from 9.2.8 through 9.12.4.
All six main-branch jobs passed at the native contract revision `4733e4d`.
The default development
and verification-tools compiler is 9.10.3. Keep the public examples runnable
offline from the shipped archive. Maintain the manual in Markdown and keep
the rendered Haddock links usable through to the matching example source.
[Integrated CI](https://github.com/black-belt-badger/ollama-api/actions/runs/48393844550) ·
[Compiler matrix](../README.md#verified-compiler-compatibility) · [Cookbook](../docs/user/cookbook.md)

Use the shared release verifier for local and CI checks. Build and test both the checkout and a fresh extraction of the exact Cabal source archive intended for upload. Check package contents, installed module visibility, dependencies, and downstream compilation and execution. Keep the small independent consumer until the paired release verifies the actual Client against the exact API candidate. [Contributor workflow](../CONTRIBUTING.md#local-verification) · [Why one archive](past.md#december-8--one-archive-for-the-paired-release)

## Release decisions still open

The confirmed first Hackage version is 0.1.3.0. The GitHub release v0.1.2.0 points
to the earlier `7ae3f69` tree. On 10 December 2026 the public Hackage package
URLs for both libraries returned HTTP 404. Check the publication channel
again before reporting availability. [GitHub release](https://github.com/black-belt-badger/ollama-api/releases/tag/v0.1.2.0) ·
[API on Hackage](https://hackage.haskell.org/package/ollama-api) · [Client on Hackage](https://hackage.haskell.org/package/ollama-client)

The coordinated first release is awaiting delivery. The reviewed Client
and its installed examples passed earlier checks. The Demo maintainer
reported 17 local and 11 cloud workflows and a successful cloud decision
probe. Cloud embeddings remain unverified. The remaining gates include final
public API and Haddock review, dependency and solver review, and end-to-end
verification with the exact API, Client and Demo
candidates. Candidate upload and final publication each require owner
approval. The first published archive establishes the compatibility baseline. [Release coordination](https://github.com/black-belt-badger/ollama-api/issues/25) ·
[API upload gate](https://github.com/black-belt-badger/ollama-api/issues/91) ·
[Project sequence](https://github.com/black-belt-badger/agora/issues/16)
