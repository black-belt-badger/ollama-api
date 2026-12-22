# Archive admission verification

This record covers [Arkalos #18](https://github.com/black-belt-badger/Arkalos/issues/18),
[#19](https://github.com/black-belt-badger/Arkalos/issues/19) and
[#20](https://github.com/black-belt-badger/Arkalos/issues/20). See
[the contributor workflow](../../CONTRIBUTING.md#archive-admission-limits)
for the admission contract.

## Baseline measurements

Ollama API `afd089123b859d18ada3c22a51ff3021124eb52f` and Ollama Client
`b15d9cd60dbd42afc56619e0c212a71c0a0906a7` were used to generate fresh
inputs before the combined replay. Cabal 3.16.1.0, Stack 3.11.1, and GHC
and Haddock 9.10.3 ran on Linux with umask `0002`. Counts exclude TAR end
markers and zero padding. Sizes are bytes. The docs rows measure input
before repair and repacking.

| Archive | Regular files | Explicit dirs | TAR headers | Compressed | Expanded | Largest member | File modes | Dir modes |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | --- | --- |
| API Cabal | 81 | 13 | 94 | 201038 | 915968 | 64787 | 0644 | 0755 |
| API Stack | 81 | 15 | 96 | 202338 | 916992 | 64787 | 0644 | 0755 |
| API Haddock | 125 | 13 | 138 | 611886 | 6467584 | 837765 | 0644 | 0755 |
| Client Cabal | 59 | 16 | 75 | 110108 | 509440 | 66456 | 0644 | 0755 |
| Client Stack | 59 | 19 | 78 | 110838 | 510976 | 66456 | 0644 | 0755 |
| Client Haddock | 57 | 13 | 70 | 214210 | 1966080 | 629072 | 0644 (42), 0664 (15) | 0775 |

Stack records extra parent directories. The two source formats use the same
portable modes. Client's raw Haddock tar preserves local group-write mode
on some generated files and its explicit directories. Staging normalizes
the file modes and creates new directories using the local creation mask.
The ordinary examples and quickstarts are compiled or run with the
documented Haskell tooling. The fixture suite also runs an owner-executable
staged script and checks file and directory modes with a `0077` creation mask.

## Local patch sequence

Both repositories use the Development-linked branches below. Each successive
branch includes the previous commit.

| Issue branch | Ollama API | Ollama Client |
| --- | --- | --- |
| `issue-18-archive-budgets` | `70263c5bea3df221318b6b196eeb30038b43fd5e` | `0c65bede3f1258e7f80927f9220492c6a9240d78` |
| `issue-19-archive-permissions` | `40717f13f6be9963d98f6a2dca23bb34d3f64173` | `76110b78f56d97a404584bc350911481d6ba744e` |
| `issue-20-archive-input` | `87f5eed696dbe46e3c55a80aee5b6277e58cfe64` | `f79858fc28d960e5b33b21e455dc5818d7c34d74` |

Both repositories passed `./tools/verify-release --archive-fixtures` with
the #18 and #19 changes. The first #19 replay caught a fixture checksum
that included payload bytes. The corrected fixture recomputes only the
512-byte header checksum, leaving the payload and path untouched.

## Synchronization handoff

The reference EDGAR sources were read from `ci/` at SEC EDGAR API
`5bfa0dcfb7d632060b50ccdeece24f6764910cf2` and SEC EDGAR Client
`fd3f5da0de6fd3bfcd80a43026cad2a4e0f9469f`. At these revisions the EDGAR
fixtures match the original Ollama fixtures. The EDGAR parser applies a
single 128-header limit and has no documentation admission entry point.
After the independent EDGAR API #21 and Demo #1 work is integrated,
reconcile the resulting immutable parser revisions, retaining any
entry-point and policy differences. Replay the appropriate fixtures and
real verifier entry points before synchronizing.
[EDGAR API #21](https://github.com/black-belt-badger/sec-edgar-api/issues/21) ·
[EDGAR Demo #1](https://github.com/black-belt-badger/sec-edgar-demo/issues/1)

Rebuild the coordinated release artifacts under
[Arkalos #17](https://github.com/black-belt-badger/Arkalos/issues/17).
The local verification archives are rehearsal inputs for this tooling change.

## API replay at the combined implementation revision

From a clean snapshot of `87f5eed696dbe46e3c55a80aee5b6277e58cfe64`:

```sh
export PATH="/home/marek/.ghcup/ghc/9.10.3/bin:/home/marek/.ghcup/bin:/home/marek/.local/bin:$PATH"
export STACK_ROOT=/home/marek/.stack
export TMPDIR=/var/tmp/9rove-marek/ollama-archive-18-20
export EXPECTED_SHA=87f5eed696dbe46e3c55a80aee5b6277e58cfe64
out="$TMPDIR/api-final"
./tools/verify-release --archive-fixtures
cabal sdist --output-directory="$out/cabal"
stack --system-ghc --no-install-ghc --lock-file error-on-write sdist --tar-dir "$out/stack"
OLLAMA_VERIFY_ARTIFACTS="$out/artifacts" \
  OLLAMA_VERIFY_SDIST="$out/cabal/ollama-api-0.1.3.0.tar.gz" ./tools/verify-release
OLLAMA_VERIFY_ARTIFACTS="$out/stack-artifacts" \
  OLLAMA_VERIFY_SDIST="$out/stack/ollama-api-0.1.3.0.tar.gz" ./tools/verify-release
```

The compiler resolved to `/home/marek/.ghcup/ghc/9.10.3/bin/ghc-9.10.3`.
Both full runs passed. Each ran the checkout and extracted native
(185 examples) and legacy (29 examples) suites with zero failures,
checked all 81 packaged regular files, ran the independent installed
consumer and reader example, and verified module visibility and
dependency registration. The archive fixture launcher passed separately.

From the fresh Cabal extraction in `$out/docs-source/ollama-api-0.1.3.0`,
generate Hackage-format docs with:

```sh
cabal haddock lib:ollama-api --offline --haddock-for-hackage \
  --disable-documentation --builddir="$out/haddock"
```

From the verification checkout, the docs preparation and link audit
passed, including file and fragment checks over 70 HTML pages:

```sh
./tools/verify-release --hackage-docs "$out/haddock/ollama-api-0.1.3.0-docs.tar.gz" "$out/docs"
tar -xzf "$out/docs/ollama-api-0.1.3.0-docs.tar.gz" -C "$out/docs-extracted"
./tools/verify-release --check-hackage-docs "$out/docs-extracted/ollama-api-0.1.3.0-docs"
```

On both source formats and the raw Haddock input, an ordinary concatenated
gzip archive at 8,388,608 bytes passed, and the same release inputs with an
8,388,609-byte gzip stream returned the compressed resource diagnostic.
Source README and Haddock public module page mutations to mode `0000`
returned the permissions diagnostic after recomputing the TAR header and
gzip checksums. All refusals left the staging destinations empty or absent.
The first docs probe assumed an `index.html` entry. It passed the gzip
checks, then stopped at fixture selection. The replay used the actual
`Ollama-Account.html` page. The source and raw docs also passed at 33,554,432
expanded TAR bytes and refused the next complete 512-byte block. The same
expanded-boundary probes passed against the Client source and docs entry
points. API staged source directories and README were `0775` and `0644`
under umask `0002`. The repaired docs archive used those modes.

The preliminary combined replay was superseded after the inflater buffer
review identified that short output slices could retain large backing
allocations. The final implementation copies the produced bytes before
retaining each chunk. Both final fixture suites also accept thousands of
one-byte gzip members in one valid TAR stream.

| Replay archive | Regular files | Explicit dirs | TAR headers | Compressed bytes | Expanded bytes | Largest member (bytes) |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Cabal | 81 | 13 | 94 | 202364 | 919552 | 64787 |
| Stack | 81 | 15 | 96 | 203308 | 920576 | 64787 |
| Raw Haddock | 125 | 13 | 138 | 613666 | 6471168 | 837765 |
| Checked Haddock | 125 | 13 | 138 | 623960 | 6543360 | 837765 |

| Replay archive | SHA-256 |
| --- | --- |
| Cabal | `f4689d6765060b6a02540935d7347342ee83269fc480f23255cb2f30cc02c744` |
| Stack | `dcfa40c37aac87c3df875d6e2572c61fc40d0b065437b86a7de5f62e0659527c` |
| Raw Haddock | `e2e2be2186e86c93f59bde7abeb58bd5205b58b7454d5410c9778d6e39c2371e` |
| Checked Haddock | `b3829ec0ef159858cd1f75ed355756f42b9ee441936267134292501bdd59ca0e` |

Local receipts are under `/var/tmp/9rove-marek/ollama-archive-18-20`.
See `api-final.log`, `api-source-{cabal,stack}-probes.log`,
`api-docs-probes.log`, and `api-{source,docs}-expanded-probes.log`.
The docs probes used the separately generated raw archive under
`api-docs-early/haddock/`. The full runs retained the source archives,
installed consumer and reader builds under
`api-final/artifacts/ollama-api.verify.agNW03/` (Cabal) and
`api-final/stack-artifacts/ollama-api.verify.rLuTI5/` (Stack).

## Supplied candidate snapshot

Both full release drivers read a supplied source candidate through the
same 8 MiB compressed-input budget as the archive parser. The checker
copies bounded chunks into a private temporary directory. It reads at most
one byte beyond the budget and refuses that byte before writing it. A
complete copy is renamed into place only after EOF. Refusal removes the
temporary copy, and later checks read the retained snapshot. This also
keeps verification independent of changes to the caller's archive path
after the snapshot is complete.

Run the shared snapshot fixture with `./tools/verify-release --archive-fixtures`.
The full-driver boundary replay uses the ordinary supplied-candidate
commands with valid concatenated gzip files of 8,388,608 and 8,388,609
bytes. On success it compares the retained snapshot with the input. On
refusal it checks the compressed resource diagnostic and the absence of
a candidate file, partial copy, and staged source tree.

## Local issue evidence pointers

The per-issue handoff files list the final local revisions in both
checkouts and the receipts for the relevant acceptance checks. They are
under `/var/tmp/9rove-marek/ollama-archive-18-20/repair/`.

| Arkalos issue | Local handoff | Evidence |
| --- | --- | --- |
| [#18](https://github.com/black-belt-badger/Arkalos/issues/18) | `arkalos-18.md` | File and header limits, member and expanded-byte boundaries, and measured release archives |
| [#19](https://github.com/black-belt-badger/Arkalos/issues/19) | `arkalos-19.md` | Mode-only mutations, staging permissions, and installed commands |
| [#20](https://github.com/black-belt-badger/Arkalos/issues/20) | `arkalos-20.md` | Parser and full-driver compressed limits, cleanup, and retained release artifacts |

### API snapshot replay receipt

The snapshot implementation is
`9ef7347a75a445304c1692debfa6481db5bd43b4`. Using the compiler and Stack
root above, the supplied-input boundary replay runs:

```sh
./tools/verify-release --archive-fixtures
OLLAMA_VERIFY_ARTIFACTS="$repair/api-over-artifacts" \
  OLLAMA_VERIFY_SDIST="$repair/api-inputs/compressed-over.tar.gz" ./tools/verify-release
OLLAMA_VERIFY_ARTIFACTS="$repair/api-exact-artifacts" \
  OLLAMA_VERIFY_SDIST="$repair/api-inputs/compressed-exact.tar.gz" ./tools/verify-release
```

The implementation revision passed the fixture suite. The 8,388,609-byte
candidate returned exit status 1 and the compressed resource diagnostic
before source preparation. The retained work directory contained no copy,
partial snapshot, or staged tree. The 8,388,608-byte candidate has SHA-256
`2b5b7e8d39ae75e654e18a460e43c135c665454ee2ed118abd1359ed4d0f8254`.

The direct Stack and raw Haddock checks also passed at the exact
compressed and expanded limits, rejected excess bytes, and rejected the
mode-only changes before staging. See `api-source-direct.log` and
`api-docs-direct.log`. Use the `final-head/` logs in the repair evidence
directory for the complete full-driver replay, byte comparison, and
Hackage-format docs audit. The original replay wrapper was edited while
running, so its exact-limit log was replaced by a shell error. The
verification drivers were unchanged for the fresh replay.

Run `bash "$repair/replay-candidate-snapshot.sh" api` to repeat the checks.
`REPLAY_RECEIPTS` can select a fresh output directory for another run.

## Compressed input read boundary

The snapshot copier and parser share a POSIX descriptor reader. Each
read requests at most the smaller of 32 KiB and the remaining compressed
budget plus one byte. Exact-limit EOF succeeds. If the probe returns one
byte beyond the limit, the reader refuses it before forwarding the chunk to
the snapshot or inflater. The output handle for the private snapshot can
buffer writes because the input budget has already been checked.

The fixture supplies a valid gzip stream with 4,096 bytes beyond the
compressed limit through a named pipe. It measures the unread tail after
each of the snapshot and parser calls. Both must leave 4,095 bytes in the
stream and the rejected input must leave no snapshot or staged files. This
covers actual input consumption in addition to the one-byte-over
diagnostic.

### Descriptor read verification receipt

The descriptor implementation was checked at `277212cef632826892a333394adb9397dbbd470a`
with GHC 9.10.3 and `STACK_ROOT=/home/marek/.stack`. The fixture suite
passed. For the input with 4,096 excess bytes, the traced parser and
snapshot reads consumed exactly 8,388,609 bytes in 257 reads. The
last request and its return were both one byte. A FIFO comparison left
4,095 unread bytes with the descriptor reader and zero with the prior
buffered reader. The refusals retained neither a snapshot nor a staged
tree.

The local evidence root is
`/var/tmp/9rove-marek/ollama-archive-18-20/repair`. See
`descriptor-head/api-reads.log` and
`descriptor-head/fifo-comparison.log`. The first build caught a
shadowed fixture binding under `-Werror`. The corrected run and final
revision receipts are retained separately from `descriptor-first-build/`.

From the evidence root, the checked commands are:

```sh
bash trace-descriptor-reads.sh api
REPLAY_RECEIPTS="$PWD/descriptor-head" bash replay-candidate-snapshot.sh api
REPLAY_RECEIPTS="$PWD/descriptor-final-head" bash replay-candidate-snapshot.sh api
```

The replay runs the shared fixtures, the 8,388,609-byte refusal, the
8,388,608-byte full supplied-candidate verifier with byte comparison, and
the Hackage-format documentation audit. Each replay log records the
revision, compiler, Stack root and artifact paths.
