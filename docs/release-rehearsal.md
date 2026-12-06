# ollama-api — first Hackage release rehearsal

**Status: rehearsal only, 5 December 2026. No Hackage upload (including a candidate), release tag, version bump or Hackage credentials authorized.** The owner intends to release both the pure `ollama-api` and a separately designed `ollama-client` as a coordinated pair **after the client has been implemented and validated**. This document evaluates what would be required to ship the pure package on its own today, to learn from the exercise before client design.

Source of authority: [BBB issue #23](https://github.com/black-belt-badger/ollama-api/issues/23). The present development package is `0.1.2.0`. The existing immutable GitHub `v0.1.2.0` tag points to pre-compatibility commit `7ae3f696`; it must never be reassigned to the future release head.

## Hypothetical release metadata

| Item | Proposed / checked value |
| --- | --- |
| Canonical repository | https://github.com/black-belt-badger/ollama-api |
| Package name | `ollama-api`; absence from Hackage checked on 5 December, **not reserved** |
| First Hackage version | **Provisional: `0.1.3.0`**, greater than existing GitHub `v0.1.2.0`; decide at final release |
| Package license | MIT, attribution Marek Dudek; no ownership reassignment implied |
| Hackage uploader | Individual authorized maintainer account; maintainer group independent of GitHub organization |
| Package category | Web, AI, Network; source-verified pure typed native Ollama API contracts |
| Supported GHCs (tested) | 9.2.8, 9.4.8, 9.6.7, 9.8.4, 9.10.3, 9.12.4 on Linux x86-64; 9.14.2 optional local trial only |
| Delivery | Source distribution, checked Cabal/Haddock and external consumer; **not** a runtime, executable HTTP client, or agent framework |

## Review and rehearsed gates

- [x] Public origin moved to Black Belt Badger. Source Git remote, Hpack `github` and generated Cabal homepage, bug report and source-repository URLs match.
- [x] Verified historical tag is preserved (published GitHub `v0.1.2.0`, pre-compiler-compatibility).
- [x] MIT license and individual maintainer are explicit, without 9rove proprietary code or credential configuration.
- [x] Source regression gate freezes 20 legacy files (19 modules and original test suite) byte-for-byte; introductory docs are supplied outside these files rather than weakening that gate.
- [x] Strict GHC 9.10.3 verification passed after setting the patched Aeson minimum: generated Cabal/Hpack agreement, 39-file archive, 79 native and 28 legacy examples with zero failures, standalone installed consumer, negative compilation boundaries, protocol fixtures, Haddock cross-links and no Cabal errors/warnings. The public guide quickstart is independently compiled against the installed package to keep external onboarding accurate.
- [x] Source distribution includes public API guide, contribution instructions, security report instructions, original prepared contracts guide and offline example. Both Stack and independent Cabal source archives passed the exact 39-file source inventory check.
- [x] Prepared-operation Haddock coverage after the first strict local rehearsal: Native.Operations 100% (70/70), Native.Framing 100% (9/9), Native.Contracts 50% (78/156). Frozen legacy modules remain at 0% per-declaration Haddock; the shipped authored API guide is a deliberate compatibility-preserving workaround and remaining publication tradeoff.
- [ ] **Exact rehearsal head green on every hosted compiler**; record actual PR and post-merge receipts when available, never infer from old green builds.
- [ ] **Fresh-version release candidate checks**: update the eventual version in `package.yaml`, generated `ollama-api.cabal`, `ci/CheckPackage.hs` (`packageVersion`) and `ci/Verify.hs` (archive name), update changelog. Do not silently change the original legacy-hash filename or protected bytes. Review every hardcoded `0.1.2.0` reference by meaning: history vs current version.
- [x] **Patched Aeson minimum:** the former library and both test-suite bounds allowed Aeson versions before 2.2.5.1, affected by HSEC-2026-0007 (large-negative-exponent denial of service). Tighten all three declarations to >=2.2.5.1 && <3; this is the version already used in the verified six-compiler matrix. Confirm source archive and solver before publication. Source: https://haskell.github.io/security-advisories/advisory/HSEC-2026-0007.html and https://hdiff.luite.com/file/aeson/2.2.5.1/changelog.md. Review transitive text-iso8601 separately.
- [ ] **Transitive time parser review:** Aeson 2.2.5.1 Cabal metadata still allows text-iso8601 0.1.1 through its ^>=0.1.1 constraint. The tested locked plan uses patched 0.1.1.2, but a different Hackage consumer solver might choose 0.1.1.1. HSEC-2026-0007 lists older versions in its affected range; the upstream discussion has also revisited the time-parser impact. Before any release, confirm current advisories and secure the resulting dependency plan without adding a speculative dependency to the pure library.
- [ ] **Other dependency bounds:** QuickCheck ==2.15.0.1 is only in the test suite but its exact pin may limit independent source builds; validate a broader tested range rather than simply removing the pin. Other package minimums are not a claim that every solver combination was tested.
- [ ] **Publication layout and documentation presentation**: inspect local Haddock output, package synopsis, category, links, README and source archive as an outsider would. Do not imply `ollama-client` already exists.
- [ ] **Independent final audit** of the exact *future* release version and sdist: security/credential boundary, API maturity and frozen legacy compatibility, historical source attribution and off-by-one/failure checks.
- [ ] **Owner visual/API acceptance** of two-package user path: fresh Haskell project installs and compiles `ollama-api` plus the completed `ollama-client`, performs a local offline/synthetic end-to-end single and streaming exercise, and can reproduce the tests without proprietary 9rove repos.
- [ ] **Owner authorization for an external Hackage candidate**, then separately for publication; only after those approvals choose new tag/release and upload.

## Reproducible *offline* release rehearsal

These commands are nonpublishing. They expect pinned Stack 3.11.1,
GHC/Haddock 9.10.3, cabal-install 3.16.1.0, GNU gzip, system zlib
development headers, ICU's `uconv` (`icu-devtools` on Debian and Ubuntu),
and public dependency caches or
access to fetch allowed packages. The strict script creates and deletes
its own isolated scratch directory. Keep large temporary paths on disk.

```sh
# From the cloned release-candidate checkout, not from the owner's Hackage account.
stack --system-ghc --no-install-ghc --lock-file error-on-write sdist
stack --system-ghc --no-install-ghc --lock-file error-on-write \
  exec --package zlib -- runghc -ici -package=Cabal -package=zlib \
  -Wall -Wcompat -Werror ci/CheckPackage.hs source .
TMPDIR=/var/tmp runghc ci/Verify.hs 9.10.3
# The verifier performs cabal check, Haddock, both suites and external consumer.
cabal sdist
TMPDIR=/var/tmp OLLAMA_VERIFY_SDIST="$PWD/dist-newstyle/sdist/ollama-api-0.1.2.0.tar.gz" \
  runghc ci/Verify.hs 9.10.3
```

For the optional multi-compiler exercise, use each checked `ci/stack/<ghc>.yaml` and supply its compiler and Haddock, keeping the import-policy GHC 9.10.3 on `PATH` through `OLLAMA_VERIFY_POLICY_GHC_BIN`. In CI, confirm the exact Git tree being reviewed. No command in this document contacts an Ollama server, Hackage upload endpoint, market-data service or trading account.

The Haskell driver `ci/Verify.hs` coordinates compiler, Stack, Cabal and archive checks. It builds `ci/CheckPackage.hs` with the pinned policy compiler.
Continue to verify GHC 9.10.3 policy checks on every locked compiler profile.

## Release-manifest invariants

- `ci/CheckPackage.hs` defines the exact public/hidden library modules and checked source archive contents. Every shipped source or Markdown file needs explicit manifest/packaging verification; adding a helpful README link alone does not ship a guide.
- `ci/Verify.hs` reconstructs the source archive from a whitelist of package inputs. Before staging an archive, the verifier validates every gzip member through end of input, checks TAR headers and end blocks, and compares the member inventory and file bytes to the checkout. It writes the checked bytes into the staging directory and checks the resulting tree. Keep the staging copy in sync with `package.yaml` and `ci/CheckPackage.hs`.
- Freeze checksums represent the original public protocol baseline, not a disposable formatting preference. Do not rewrite those files just to raise Haddock percentages; the pure prepared-operation facade and the shipped public API guide are the preferred documented entry points.
- The already-published **GitHub** release is not a Hackage release. Avoid moving it to later compatibility commits or reusing its version for different source bytes.
- `Haddock` counts declarations documented in the source; a Markdown guide alone cannot raise frozen modules' percentages. The tradeoff requires explicit acceptance if the initial Hackage release retains it.

## Concrete design feedback for ollama-client

The rehearsal exposed obligations that the eventual effectful package must make easy for third-party users:

1. **One obvious three-step quickstart:** configure a client with explicit destination and credentials, call a typed operation, handle typed result/errors. Avoid forcing newcomers to reimplement transport from a `PreparedSingle` example.
2. **Preserve the protocol's two-stage errors:** `UnexpectedStatus` comes before `ProtocolError`; add separate transport, timeout, cancellation and authorization errors, with deliberately bounded/redacted diagnostics.
3. **Callback streaming is an actual public contract:** strict per-record bounds, natural backpressure, terminal delta once, premature EOF, early stop, unprocessed trailing bytes and callback exceptions. Prove with an independently installed consumer using a local synthetic server.
4. **Connection trust and credential routing:** `RequestHead` carries destination/identity, not base URL, proxy policy, trusted origins or credentials. Redirects and retries can breach that boundary if convenience API hides decisions.
5. **Upload is not a normal JSON request:** `PreparedUpload` includes digest and response rules but no body source; retain explicit resource ownership and file/blob verification. Decide whether M1 should support it before advertising feature parity.
6. **Cross-package API/namespace:** prefer prepared contracts and avoid confusing public imports with the unrelated `ollama-haskell` API. Scope structured-output schema tooling as optional so it does not inflate the ordinary pure-client install.
7. **Haddock and source-distribution tests from day one:** don't freeze all client implementation bytes as an invariant; publish high-quality module docs and compile full examples in a clean external project, including GHC compatibility gates that reflect real dependency constraints.
8. **Versioned package choreography:** implement both libraries against explicit Git or Hackage versions, ensure dependency bounds and documentation links agree, and only then choose final Hackage tags/versions.

## Public ecosystem comparison (dated)

As of the December 2026 review, [ollama-haskell 0.4.3.0](https://hackage-content.haskell.org/package/ollama-haskell-0.4.3.0) already advertises managed HTTP clients, Conduit streaming, JSON Schema derivation, typed structured outputs, automatic tool loops, MCP integration and a conversation store. Its API has modules under Ollama.Client. These capabilities are competitors' own feature claims, not independently verified implementation guarantees. The new ollama-client must distinguish itself through *reliable prepared contract reuse*, honest effects and errors, and a smaller callback-first interface, not by claiming that other libraries lack features.

This confirms the advantage of documenting the pure library separately: it offers a verified protocol contract that can be used without adopting any particular HTTP adapter, conversation abstraction, schema DSL or tool runtime. The two packages should show a simple joint onboarding path after client M1–M3 are complete.

## Stop conditions

This rehearsal must end with a verifiable public PR and source-distribution evidence, not a tag, external package candidate, Hackage package, token request or autonomous follow-on run. Keep BBB issue #23 open until the approved dependency on `ollama-client` is satisfied. Historical 9rove code, the old private Ollama predecessor and application credentials are not release inputs.
