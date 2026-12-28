# Past

## November 30 — A protocol library that runs offline

The first public commit already contained a working library at development version 0.1.2.0. Its changelog traces the design back to exact wire codecs in 0.1.0.0 and prepared operations in 0.1.1.0. A caller could prepare a Chat request, inspect its bytes, then feed a recorded response to the matching decoder. That gave application and Client authors a way to exercise the protocol without a server or credentials. Git history in this repository begins with that combined baseline. [Initial tree](https://github.com/black-belt-badger/ollama-api/tree/5965f65) · [Development changelog](../CHANGELOG.md)

Generate exposed an early design question. A deterministic encoding helps callers reproduce a request, but JSON object order has no protocol meaning. The project compared upstream documentation, handlers and SDK behavior to decide what to accept, what to reject, and which details were local conventions. The resulting fixtures covered ambiguous cases such as an explicitly empty terminal response. [Generate decision](https://github.com/black-belt-badger/ollama-api/issues/1) · [Integrated change](https://github.com/black-belt-badger/ollama-api/pull/2)

## December 1–2 — Compatibility meant more than listing endpoints

Applications browsing a model catalogue needed to distinguish a missing capability from a known value. Opt-in Tags and Show projections let those callers recover partial information while existing callers kept their original result types. The next round covered readiness probes, local account and experimental operations, legacy embeddings and optional native fields. The team audited 29 routes against Ollama server v0.40.19 and recorded destination and model restrictions alongside them. [Discovery](https://github.com/black-belt-badger/ollama-api/issues/3) · [Native parity](https://github.com/black-belt-badger/ollama-api/issues/5) · [Compatibility inventory](../docs/developer/architecture/ollama-server-compatibility.md)

A subsequent review found behavior the route count missed. For example, decision probabilities came back alphabetically even when the caller supplied a different order. The corrections preserved submitted order and tightened validation of usage and inference replies. Follow-up work consolidated prepared contracts and exposed their public facade while protecting existing imports and wire behavior. The GitHub release v0.1.2.0 identifies this stage at `7ae3f69`. [Behavior corrections](https://github.com/black-belt-badger/ollama-api/issues/14) · [Facade](https://github.com/black-belt-badger/ollama-api/pull/17) · [GitHub release](https://github.com/black-belt-badger/ollama-api/releases/tag/v0.1.2.0)

## Verification records

On December 5 the project widened support from its original GHC 9.10.3 toolchain to six Linux compiler plans, reaching back to 9.2.8. A Hackage rehearsal exercised packaging, documentation and dependency solving, including the patched Aeson floor. Maintainers deferred upload so the real Client and its installed examples could be checked against the paired packages. The rehearsal established that the release process worked for the tested inputs. Choosing versions and authorizing publication remained owner decisions. [Compiler support](https://github.com/black-belt-badger/ollama-api/issues/20) · [Rehearsal](https://github.com/black-belt-badger/ollama-api/pull/24) · [Release decisions](https://github.com/black-belt-badger/ollama-api/issues/25)

Over December 5–7 the release checks moved into Haskell. A successful checkout build could conceal a missing guide, an unshipped module or a consumer importing something the installed package hid. Building fresh source distributions, inspecting installed registrations and running an independent consumer made those failures visible before upload. All six compiler jobs passed on integrated revision `ba82808`. [Verifier findings](https://github.com/black-belt-badger/ollama-api/issues/28) · [Integrated CI](https://github.com/black-belt-badger/ollama-api/actions/runs/47734518315)

## December 6–8 — A reader could follow the same example the library tests

The cookbook and Chat walkthrough grew out of the need to teach request preparation, typed replies and streaming before a downstream author committed to an executor. Compiled examples used synthetic responses, so readers could reproduce the results offline. After trying a generated HTML manual, maintainers kept Markdown as the reading copy, linked Haddock directly to the guides and kept the runnable sources in top-level examples. Architecture and server compatibility moved into developer documentation. [Cookbook review](https://github.com/black-belt-badger/ollama-api/issues/52) · [Manual decision](https://github.com/black-belt-badger/ollama-api/issues/74) · [Example placement](https://github.com/black-belt-badger/ollama-api/issues/77)

## 2026-12-08 — Repository standardization integrated

The Areion contributor setup gave humans and agents common instructions. Repository tools and packaging acquired explicit homes, and native tests were split by behavior. Six CI jobs passed at `7b72eaa`. Independent acceptance still identified corrections to the Copilot walkthrough and its evidence. Those landed in PR #70 and the standardization issue closed. [Acceptance at the earlier revision](https://github.com/black-belt-badger/ollama-api/issues/64#issuecomment-7509301339) · [Corrections](https://github.com/black-belt-badger/ollama-api/pull/70)

## December 8 — One archive for the paired release

Hackage accepts one source archive per package version. Maintainers wanted to rehearse the file they would actually upload. Cabal became the canonical producer, while Stack retained its role building and testing under each locked compiler plan. Both generating the archive and supplying it to the verifier succeeded. The change landed at `c951c22`. The real Client must still pass against the exact API candidate before it takes over the duplicated consumer coverage. [Release verification](https://github.com/black-belt-badger/ollama-api/pull/85) · [Integrated CI](https://github.com/black-belt-badger/ollama-api/actions/runs/48088112699)

The cleanup also exposed two competing accounts of current state. Maintainers consolidated them into one present, kept consequential history alongside it and separated shaped future work from exploratory notes. The new layout landed at `2d31a0c` and its main-branch verification passed. [Memory decision](https://github.com/black-belt-badger/ollama-api/issues/84) · [Integrated CI](https://github.com/black-belt-badger/ollama-api/actions/runs/48108900411)

## December 9 — Native behavior review prepared for delivery

The review of issues #97–#123 uses the pinned Go handlers and offline
fixtures to fix request-bound response checks while preserving existing
request preparation signatures and bytes. Configured-server inference
exposes opt-in preflight checks because validation depends on destination
and the existing builders are total. The grouped account check bounds
model-group request counts by the aggregate, which also covers web usage.
The release verifier stages the Cabal source inventory and ignores Hspec
configuration that could accidentally filter the checkout or archive run.
These changes landed in PR #124 at `4733e4d`.
[Contract evidence](../docs/developer/architecture/ollama-server-compatibility.md)

## December 10 — Native contract review integrated

PR #124 landed at `4733e4d47d3b259fe4c00942835c35a8dae3b724` on
9 December 2026. All six locked compiler jobs passed on that main revision.
The tracker audit on 10 December confirmed all 27 issues #97–#123 were
closed as completed and that PR #124 linked the corresponding changes.
[Merged evidence](https://github.com/black-belt-badger/ollama-api/pull/124) ·
[Integrated CI](https://github.com/black-belt-badger/ollama-api/actions/runs/48393844550)

PR #126 then updated the architecture component families, delivery status,
and Hpack issue tracker metadata at `bacb58e`. [Merged PR](https://github.com/black-belt-badger/ollama-api/pull/126)

The other open issues were #25, #91, #94 and this audit (#125).
The release and upload gates in #25 and #91 remain open. PR #95 introduced
the pinned compiler cache and PR #124 reduced repeated staging and checks.
#94 still calls for a comparable before-and-after PR timing, runner-minute
and cache analysis. The audit found zero completed open issues to close.
[Cleanup audit](https://github.com/black-belt-badger/ollama-api/issues/125) ·
[CI timing issue](https://github.com/black-belt-badger/ollama-api/issues/94) ·
[Compiler cache change](https://github.com/black-belt-badger/ollama-api/pull/95)

## December 10 — Empty inference replies

Main at `f4e81a7` distinguished a message-less buffered Chat reply from an
assistant message carrying empty text. The follow-up traced Generate's local
and remote-backed writers to the Go string field, which is serialized even
when empty. The direct-Cloud contract remains ambiguous because the published
schema allows omission and explicit Cloud proxying can pass through provider
bodies. Review caught a forwarded thinking-only reply that the initial
candidate rejected for omitting text. The repaired candidate requires a
string when the server serializes a prompted single Generate reply and
keeps the existing terminal fallbacks for explicit Cloud proxying, direct
Cloud, residency probes and streaming.
[Contract evidence](../docs/developer/architecture/README.md#3-missing-and-empty-terminal-response)

## December 23 — First Hackage release

On [10 December 2026](https://github.com/black-belt-badger/ollama-api/issues/25#issuecomment-7570720825)
the public Hackage pages for the API and Client returned HTTP 404.
The three local archives built together, but a consumer still needed local
packages. On 23 December the [candidate check](https://github.com/black-belt-badger/ollama-api/issues/91#issuecomment-7995374738)
also found an older download at the plain candidate URL. Those observations
predate permanent publication.

The [baseline decision](https://github.com/black-belt-badger/ollama-api/issues/131)
kept GitHub-only `v0.1.2.0` as development history. On 23 December 2026
[#91](https://github.com/black-belt-badger/ollama-api/issues/91#issuecomment-7999290543)
recorded the permanent 0.1.3.0 archive and a consumer built from the public
index with an empty store. Documentation was still pending at that check.
The [later Haddock and Contents check](https://github.com/black-belt-badger/ollama-api/issues/91#issuecomment-7999709384)
completed #91. The [release record in #25](https://github.com/black-belt-badger/ollama-api/issues/25)
confirmed publication of all three packages, superseding the earlier hold.

## December 28 — Checking the published API

On 28 December 2026 [#153](https://github.com/black-belt-badger/ollama-api/issues/153)
asked whether a contributor could find the baseline from `AGENTS.md`.
The [archived guidance](https://github.com/black-belt-badger/ollama-api/blob/fb718dbacd25f9a1ae3507c7bc15da5aafd61962/.agents/present.md#L41-L56)
still said delivery was pending. A fresh Hackage download matched the
[release SHA-256](present.md#release-status) from #91. The tag and `main`
both resolved to `fb718dbacd25f9a1ae3507c7bc15da5aafd61962`.

At that revision the [GHC 9.10.3 push job](https://github.com/black-belt-badger/ollama-api/actions/runs/51340978065/job/158611863325)
ran [`./tools/verify-release`](../CONTRIBUTING.md#local-verification).
The [local replay](../CONTRIBUTING.md#review-a-source-archive) supplied the
downloaded tarball via `OLLAMA_VERIFY_SDIST`. Both runs passed all 186 native
and 29 legacy examples in the checkout and extraction, along with Haddock,
the independent consumer and import probes.

Running the [Chat reader](../CONTRIBUTING.md#check-the-chat-example) with
Cabal against the downloaded source reproduced `Hello!` and both failures.
With the same invalid bytes, 200 gave `MalformedResponse` and 418 gave
`UnexpectedStatus 418` before decoding.

The [API review](agents/haskell-reviewer.md#public-api-review) for #153
found only documentation additions in the package manifest. The 19 exposed
modules, exports, instances, dependency bounds and error precedence stayed
the same. In particular, `ProtocolError` and `UnexpectedStatus` still derive
`Eq` and `Show`. A second comparison of [current guidance](present.md#release-status)
with #91, #25 and the same archive found no further release correction.

The agreed stopping point was a checked draft PR. See the review linked
from #153 for the proposed SHA and results. The maintainer decides whether
to merge. Any resulting `main` revision needs its own push checks.
