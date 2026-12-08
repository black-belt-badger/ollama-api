# Past

## 2026-12-08 — Release-state audit


[Issue #25](https://github.com/black-belt-badger/ollama-api/issues/25)
owns the coordinated first Hackage release of `ollama-api` and
`ollama-client`. This audit records observations from 8 December 2026 UTC.

| State | Evidence |
| --- | --- |
| Development manifest | The [manifest on observed main](https://github.com/black-belt-badger/ollama-api/blob/ba82808b75ec09bfc8f695c984b7a1fc4e128f71/package.yaml) declares `0.1.2.0`. Use `git show HEAD:package.yaml` for the checkout in front of you. |
| Published GitHub release | [`v0.1.2.0`](https://github.com/black-belt-badger/ollama-api/releases/tag/v0.1.2.0) points to `7ae3f6960228edb0bfdff87c26614ed2937964bf`. Preserve this tag. It predates the compiler matrix and Hackage rehearsal. |
| Integrated API baseline | Remote `main` was `ba82808b75ec09bfc8f695c984b7a1fc4e128f71` ([PR #59](https://github.com/black-belt-badger/ollama-api/pull/59)). See the [CI verification record](#verification-records) for that commit. |
| Integrated Client examples | [Client PR #32](https://github.com/black-belt-badger/ollama-client/pull/32) landed at `b662ee7060b17a5c5fcb85f88b0769b23065b981`. The [reviewed head run](https://github.com/black-belt-badger/ollama-client/actions/runs/47649042707) checked `df8d6d082a558c64cb8f2c2a493cd6701a173463`. The [push run](https://github.com/black-belt-badger/ollama-client/actions/runs/47664596511) checked the integrated revision and its packaged examples and archive consumers against [API pin `5e151d271fd0251f53ce497c2bef23dd9cc4680e`](https://github.com/black-belt-badger/ollama-client/blob/b662ee7060b17a5c5fcb85f88b0769b23065b981/stack.yaml). |
| Historical rehearsal | [PR #24](https://github.com/black-belt-badger/ollama-api/pull/24) integrated at `adf3a7fc140a8897b48bd1134e1281f417841fe9` with manifest `0.1.2.0`. [Six hosted checks](https://github.com/black-belt-badger/ollama-api/actions/runs/47532341934) ran on reviewed head `e5f42cddb18ee0fadd4abbf526137c774e167d64`, whose tree equals the integrated tree. [The rehearsal receipt](https://github.com/black-belt-badger/ollama-api/issues/23#issuecomment-7440021763) records local 39-file Stack and Cabal archives and a separate, disposable `0.1.3.0` trial that passed source and archive checks and a Cabal solver dry run. The trial was local and source-only. |
| Planned first Hackage release | #25 proposes provisional API version `0.1.3.0`. The final API and Client versions, candidate upload, and publication each await the decisions recorded there. |
| Observed Hackage availability | On 8 December 2026 UTC, the public [API package page](https://hackage.haskell.org/package/ollama-api) and [Client package page](https://hackage.haskell.org/package/ollama-client) each returned HTTP 404. Recheck both before reporting availability. |

Recheck the live refs and package pages from a clone of the public
repository:

```sh
git ls-remote origin refs/heads/main refs/tags/v0.1.2.0 'refs/tags/v0.1.2.0^{}'
for package in ollama-api ollama-client; do
  curl -LsS -o /dev/null -w '%{url_effective} %{http_code}\n' \
    "https://hackage.haskell.org/package/$package"
done
```

## Remaining release work

The [rehearsal decision](https://github.com/black-belt-badger/ollama-api/issues/23#issuecomment-7440176878)
deferred publication until the implemented Client could be reviewed and
its installed examples verified. #25 records those gates as complete.
It still requires final public API, legacy Haddock, dependency and solver
review, checks of the exact paired candidates including the Client against
the API candidate, and separate approval for candidate upload and
publication. Once #25 selects versions, reconcile the
development manifest, generated Cabal file, changelog, verifier and examples
against the selected versions.

At the time of this audit, the paired release depended on harmonizing contributor, compiler and
archive-consumer checks across the Ollama and SEC EDGAR API/Client pairs.
The public release issue then listed that work as pending.
[Release issue #25](https://github.com/black-belt-badger/ollama-api/issues/25)

Detailed SEC EDGAR verification records were unavailable publicly on
8 December 2026 UTC. Confirm completion of the four-library checks in #25.
See the [planned requirements](../docs/developer/requirements/future.md)
for feature follow-ups and scheduling questions.

## Verification records

The integrated API baseline at `ba82808b75ec09bfc8f695c984b7a1fc4e128f71`
passed all six locked GHC jobs. Each job checked fresh Stack and Cabal
source distributions and their consumers.
[Integrated push CI run](https://github.com/black-belt-badger/ollama-api/actions/runs/47734518315)

Use the [source archive review](../CONTRIBUTING.md#review-a-source-archive)
from a clean checkout. In the review, record the source revision, compiler,
archive producer and SHA-256 for each artifact checked. The verifier checks
links in each fresh extraction before testing and building Haddock and the
installed consumer. For a future release, attach exact candidate results to
#25. The rehearsal receipt and CI links above cover their recorded inputs.

## Reconciliation preview for issue 25

| Observed discrepancy | Proposed correction |
| --- | --- |
| #25 links to two paths on `main` under the former `docs/` layout. PR #59 moved the public guide, and the rehearsal was a historical check. | Point the guide link at the current manual and the rehearsal link at the [historical record at the integrated rehearsal revision](https://github.com/black-belt-badger/ollama-api/blob/adf3a7fc140a8897b48bd1134e1281f417841fe9/docs/release-rehearsal.md). |
| #25 cites the historical 39-file distribution. The current manifest and verifier define the contents for each new candidate. | Keep 39 as the historical count and record the eventual candidate's own inventory and digest alongside its revision. |
| #25 links Client CI on the reviewed head. The integrated revision has its own push run and a pinned API dependency. | Record the two Client runs with their revisions and API pin before recording results for the eventual paired candidate. |
| The checkout version, historical GitHub release, trial version and proposed Hackage version can be read as a single progression. The Git refs, rehearsal receipt, #25 and live package pages each establish different facts. | Use the dated state table above in contributor guidance. Update it when new integration, candidate or publication evidence is recorded. |

The preview leaves the issue and release decisions with its maintainers.

## 2026-12-08 — Ollama API release documentation integrated

[PR #62](https://github.com/black-belt-badger/ollama-api/pull/62) integrated contributor release guidance at `a6d604d` (see [#60](https://github.com/black-belt-badger/ollama-api/issues/60)). [PR #63](https://github.com/black-belt-badger/ollama-api/pull/63) integrated the public reader journey at `1d6a9f0`. [The push verification](https://github.com/black-belt-badger/ollama-api/actions/runs/47979616640) passed at that revision.

## 2026-12-08 — Ollama release sequence

Deliver the Ollama API, Client and Demo work and the paired Hackage release before returning to SEC EDGAR. [Agora #16](https://github.com/black-belt-badger/agora/issues/16), [release #25](https://github.com/black-belt-badger/ollama-api/issues/25), and [repository standardization #64](https://github.com/black-belt-badger/ollama-api/issues/64) track the sequence.

## 2026-12-08 — Repository standardization integrated

The three parts of [#64](https://github.com/black-belt-badger/ollama-api/issues/64) reached `main` through [PR #65](https://github.com/black-belt-badger/ollama-api/pull/65) for the agent setup and memory (`4f7e269`), [PR #66](https://github.com/black-belt-badger/ollama-api/pull/66) for the documentation and tooling layout (`e0938d6`), and [PR #69](https://github.com/black-belt-badger/ollama-api/pull/69) for the native test split (`7b72eaa`). On 8 December 2026 UTC, remote `main` was `7b72eaaa616b2bf0fdc549107b835c2a6db325e0`. All six jobs of the [push CI run for that SHA](https://github.com/black-belt-badger/ollama-api/actions/runs/48006683061) passed.

[Independent acceptance](https://github.com/black-belt-badger/ollama-api/issues/64#issuecomment-7509301339) recorded a hold on that SHA. Gemini hit account quota, and the substitute Codex review requested corrections to the Copilot walkthrough and verification evidence and a refresh of the current-state baseline. The issue remained open pending an independent recheck. Publication decisions remain with [#25](https://github.com/black-belt-badger/ollama-api/issues/25).

## One archive for the paired release

Maintainers wanted to test the same source archive they intended to upload. The
release rehearsal succeeded with one Cabal archive, both when the verifier
created it and when a maintainer supplied it. This change reached main at
`c951c22` and passed all six compiler jobs there. Choosing the paired API and
Client versions, uploading candidates and publishing them still required owner
decisions. [Release verification change](https://github.com/black-belt-badger/ollama-api/pull/85)
· [Integrated checks](https://github.com/black-belt-badger/ollama-api/actions/runs/48088112699)
