# Contributing to ollama-api

Follow the [workflow from issue to main](.agents/workflow-v1.md). Discuss
substantial API changes in an issue. Identify the caller, expected result,
counterexample and agreed stopping point.
Check for existing work and verify the numbered branch in the issue's
Development section before editing. For protocol changes, cite the upstream
source or version and include accepted and rejected offline fixtures.

## Find the relevant material

- Use the [documentation index](docs/README.md) to find the manual,
  requirements, and contributor guidance.
- Start with the issue's acceptance criteria and the
  [present requirements](.agents/present.md) and [architecture](docs/developer/architecture/README.md). Keep proposals
  and unresolved decisions in their owning issues.
- Use the [public API guide](docs/user/public-api-guide.md) and
  [tested cookbook](docs/user/cookbook.md) for downstream usage. Keep runnable
  examples in `examples/` and use public imports and synthetic responses.
  [#61](https://github.com/black-belt-badger/ollama-api/issues/61) records
  the manual, cookbook and Haddock requirements.
- Use [local verification](#local-verification) to build the package and
  test the patch. In the PR, link the issue and report the tested revision,
  commands, results, and remaining gaps. Cite the tested archive's digest
  when describing distribution results.
- Use the [release status](.agents/present.md#release-status) for the published
  baseline. The [Haskell reviewer brief](.agents/agents/haskell-reviewer.md)
  covers public API compatibility and missing regression cases.

## Assistant setup

See [human decisions and agent reviews](.agents/HARNESS.md#human-decisions-and-agent-reviews)
for approval authority, review evidence and future delegation.

The shared entry point is [AGENTS.md](AGENTS.md). Codex reads it directly,
Claude Code and Gemini CLI import it through [CLAUDE.md](CLAUDE.md) and
[GEMINI.md](GEMINI.md), and GitHub Copilot follows its
[repository instructions](.github/copilot-instructions.md) to it. Start
the assistant from the checkout root and check that it loads the
repository guidance. If your client needs an explicit entry point, ask
it to read `AGENTS.md`.

[#60](https://github.com/black-belt-badger/ollama-api/issues/60) adopts the
shared-file and native-forwarder layout from the Areion reference project
at revision `5c47b55ba1b08d2917bcfafefbb29d4fe68cacda`. Keep common
guidance here and in the shared entry point. Use the assistant's native
configuration for any local permissions or tools. The build and review
commands below work directly in a shell.

## Reconcile project state

Start with a read-only [sync-project-state](.agents/skills/sync-project-state/SKILL.md)
preview.

1. Select the issue or revision range, pin the integration revision, and
   read the owning decisions, merged PRs and verification records.
2. Record planned work from issues, integrated work from revisions on
   `main`, and published behavior from the artifact available on its
   stated channel. Record the date of any live observation. Keep missing
   approvals or evidence explicit.
3. Show both sources, the proposed correction and its destination.
   Submit the preview for review before making tracker changes.
4. Before an authorized edit, recheck both records. Read back the result
   and repeat the comparison. Skip equivalent evidence and leave unresolved
   decisions with the maintainer.

For an example, see the [release check for #153](.agents/past.md#december-28--checking-the-published-api).

## Check the Chat example

Follow the [downstream Cabal example](docs/user/public-api-guide.md#run-the-downstream-example)
in the unpacked source to run `cabal run exe:ollama-api-reader` in a separate
application. The [reader](examples/Reader.hs) and [fixture](examples/QuickstartCheck.hs)
use public imports from `Ollama.Native.Contracts` and `Ollama.Native.Operations`.
With the same `prepareChat` request, compare these results.

| HTTP status | Supplied bytes | What the caller observes |
| --- | --- | --- |
| 200 | `helloFixture` | The assistant text is `Hello!`. |
| 200 | `"not JSON"` | `singleResponse` accepts the status. `interpretBody` fails with `MalformedResponse`. |
| 418 | `"not JSON"` | `singleResponse` returns `Left (UnexpectedStatus 418)` before any decoding. |

The example defines `BodyRejected` for the 200 failure and `StatusRejected`
for the 418 failure. The pure library interprets a supplied status and bytes.
The caller or Client executes HTTP. The [local verifier](#local-verification)
runs the packaged reader and checks its output. See the [passing GHC 9.10.3 run](https://github.com/black-belt-badger/ollama-api/actions/runs/51340978065/job/158611863325)
at the release revision.

## Local verification

Run the full verifier from the root of a Git checkout. If you have an
extracted source distribution, use the public guide's
[Cabal quickstart](docs/user/public-api-guide.md#run-the-chat-example)
there, and use a matching checkout to [review the archive](#review-a-source-archive).

On Linux, put GHC and Haddock 9.10.3,
Stack 3.11.1 and cabal-install 3.16.1.0 on `PATH`. Install Git, GNU
coreutils, tar, gzip, zlib development headers (`zlib1g-dev` on Debian or
Ubuntu), and ICU's `uconv` (`icu-devtools`).
The first build may fetch dependencies using the checked-in Stack locks.
Use a writable, executable temporary directory with room for a second
build. Set `OLLAMA_VERIFY_TMPDIR` to choose that directory if necessary.

```sh
./tools/verify-release
```

Hackage distributes one source tarball per package version. An `sdist`
packs the files declared in the Cabal manifest. A checkout can build
with a file that the manifest forgot to include, so we build and test
the exact tarball from a clean extraction. Both [Cabal sdist](https://cabal.readthedocs.io/en/stable/cabal-commands.html#cabal-sdist)
and [Stack sdist](https://docs.haskellstack.org/en/latest/commands/sdist_command/)
produce the Hackage format. Use Cabal to create the release candidate
and Stack's locked compiler plans to build and test it.

The verifier uses Hpack to check that the committed Cabal manifest
matches `package.yaml`. It selects the supplied candidate or generates
one with `cabal sdist`. The checks cover four kinds of failure.

- Strict tests catch changes in library behavior, including JSON bytes,
  protocol errors and streaming. They run in the checkout and from the archive
  with a fixed seed, without environment or `.hspec` overrides.
- Archive checks compare the packed paths and bytes to the expected source.
  The archived Cabal file must retain the public issue tracker URL.
  Markdown links, Haddock and runnable examples check what readers receive.
- Frozen source, import policy and package registration checks guard
  legacy compatibility, module visibility and the pure library's dependencies.
- The independent consumer builds and runs against the extracted library.
  Compiler probes exercise public imports and hidden modules. [Issue #78](https://github.com/black-belt-badger/ollama-api/issues/78)
  describes the coverage needed before retiring duplicate consumer tests.

To exercise archive fixtures without a full build, run:

```sh
./tools/verify-release --archive-fixtures
```

### LTS 25.3 compatibility

With GHC 9.12.5 and Haddock on `PATH`, run the same verifier against
`packaging/stack/9.12.5.yaml`.
Set `OLLAMA_VERIFY_POLICY_GHC_BIN` to the GHC 9.10.3 bin directory for the maintainer tools.

```sh
./tools/verify-release 9.12.5
```

This is an opt-in plan. The default `./tools/verify-release` continues to use
LTS 24.67 and GHC 9.10.3.

The LTS 25.3 snapshot supplies QuickCheck 2.17.1. The test bounds also admit the default snapshot’s QuickCheck.

### Manual links from Haddock

Maintain the user manual in Markdown under `docs/user/`. Haddock links
to a public repository commit so readers get the guide and recipes for the
documented package. When updating those destinations, choose a public revision that contains the
corresponding guide and examples. Update the Haddock links, the package
description in `package.yaml` and the revision in
`tools/verification/CheckPackage.hs` together, and open the rendered links to
confirm the destination headings. The verifier checks the rendered links,
then parses the shipped guides as GitHub-flavored Markdown to validate
their links and heading anchors offline.

### Prepare the Hackage documentation archive

Use the GHC and Haddock 9.10.3 toolchain. Build Hackage-format docs in a fresh
extraction of the checked source archive, with the Cabal build directory
outside the checkout. The command writes the documentation tarball to that
build directory. Keep `source_archive` set to the absolute path of the
checked source archive and use the exact descriptor from its extraction.

```sh
cd "$extracted_source"
cabal haddock lib:ollama-api --haddock-for-hackage --disable-documentation \
  --builddir="$haddock_build"
cd "$checkout"
source_digest=$(sha256sum "$source_archive")
target=x86_64-linux
compiler="ghc-$(ghc --numeric-version)"
./tools/verify-release --hackage-docs \
  "$haddock_build/ollama-api-$version-docs.tar.gz" "$release_artifacts" \
  "$extracted_source/ollama-api.cabal" "${source_digest%% *}" "$target" "$compiler"
```

Set `target` to the actual Haddock build target. The `0.1.3.0` descriptor
declares no Cabal flags. The launcher first checks the public library
against the 19-module policy using `haddock-bundles` at
`f81c1c489d1acadd9639faedfbecd6458b52d49e`. A coverage mismatch stops the
command before packaging. The policy's remaining fields belong to the
shared bundle schema. Ollama's archive repair and link checks use their
existing local verifier.

Use an existing output directory separate from the Cabal output. The verifier
validates the input archive before staging. It requires a single
`ollama-api-$version-docs` directory tree with regular files and directories.
It rejects symbolic links, hard links and entries outside that tree. It uses
the source pages bundled by Haddock for instance attributions whose defining
modules are private and gives generated instance methods working fragment
links. It validates the repacked archive with the same rules, then checks
internal files and fragments, verifies the Markdown reader links and prints
the corrected archive's SHA-256. Use that checked archive for Hackage
documentation. To recheck a fresh extraction independently, run
`./tools/verify-release --check-hackage-docs "$extracted_doc_root"`.

### Check the published documentation links

From the checkout root, use Bash, `jq` and the maintainer toolchain to run
the offline replay.

```sh
./tools/check-published-docs
```

The replay checks two links from the published 0.1.3.0 Hackage page: the
offline Chat quickstart in the package contents and the public module index
in the README. Both checks require the exact pinned GitHub revision and the
rendered section anchor. An offline control redirects the Chat link to a
stale revision that returns HTTP 200 with the expected anchor; the revision
check must refuse it.

To check the actual published page, opt in to anonymous HTTPS:

```sh
./tools/check-published-docs --live
```

First use can download and build the locked `haddock-bundles` tool. Once it
is installed, the default replay uses only the local response fixtures.
The published-link check and the Haddock coverage preflight share the
`tools/haddock-coverage/stack.yaml` plan. Review the versioned destinations
and allowed URLs in `tools/published-docs/policy.json` when changing the
published page or guide revision.

### Checkout tooling layout

| Path | Purpose |
| --- | --- |
| `tools/verify-release` | Contributor and CI launcher for the `verify-release` executable in `tools/verification/VerifyRelease.hs`. |
| `tools/package.yaml`, `tools/stack.yaml` and its lock | Local `ollama-api-tools` package and GHC 9.10.3 maintainer plan. |
| `tools/verification/` | `CheckPackage.hs` implements source, archive, link and registration checks. `ImportPolicy.hs` uses the GHC parser and samples from `fixtures/imports/`. `DocumentationArchive.hs` owns Haddock archive admission. `SourceArchiveFixtures.hs` checks both archive policies. |
| `tools/common/DocLinks.hs` | URL and filesystem helpers for the package checks. |
| `stack.yaml`, `packaging/stack/` | Locked library compiler plans. |
| `packaging/consumer/` | Separate downstream package template and compiler probes used with the independently unpacked library. |
| `.github/workflows/ci.yml` | Selects the compiler and revision, provisions dependencies and calls the contributor launcher. |

The launcher builds the maintainer executables in the tools project and
runs the driver with the selected library compiler on `PATH`. The driver
owns the checks for that plan and builds the library and consumer from
a fresh extraction. It calls the second executable, `check-package`, for
archive, documentation and package policy checks. This lets the import
checker use the pinned GHC parser while the driver exercises other compilers.
Library tests and examples live in `test/` and `examples/`.
See the [verification diagram](docs/developer/architecture/README.md#release-verification)
for the checkout and extracted-package flow.

The maintainer plan pins the shared `source-archive` package at
`b1518eeb1f51e141ad119fe646b0c6c77e325efa`. The source reviewer uses its
Ollama policy to snapshot, check and stage source archives in fresh
directories. Ollama API supplies the expected inventory and verifies the
staged package and installed consumer. The Haddock archive reviewer keeps
its separate member limits and documentation tree checks.

Run either test suite with `stack test ollama-api:test:ollama-api-test` or
`stack test ollama-api:test:ollama-api-native-test`. Each suite discovers
`*Spec.hs` modules exporting `spec` in its own directory under `test/`.
Append `--test-arguments='--ignore-dot-hspec --seed=9124'` to reproduce the
verifier's seed and ignore `.hspec`. The verifier also clears inherited
`HSPEC_*` environment settings for both test runs.
List new native test modules in `package.yaml` so Cabal ships them.

For the bounded NDJSON framing check, run `./tools/check-framing`
from a Git checkout. See `tools/framing/README.md` for the pinned Quint and
TLC tools, finite bounds, expected counterexample and corresponding Haskell
tests. This CI job runs separately from the package build.

Change `package.yaml` before editing the generated descriptor. Stack 3.11.1
bundles Hpack 0.39.6. Regenerate the descriptor with
`stack --lock-file error-on-write --hpack-force config build-files` and review
the resulting `ollama-api.cabal` diff. Adding a shipped file also requires
updating the archive inventory in `tools/verification/CheckPackage.hs`. The
verifier checks `cabal sdist --list-only` against that inventory before copying
the listed files into staging. For changes to
`tools/package.yaml`, regenerate its descriptor with
`stack --stack-yaml tools/stack.yaml --lock-file error-on-write --hpack-force config build-files`.

### Archive admission limits

Source archives may contain up to 128 regular files and 256 total TAR
member headers. Documentation archives may contain up to 256 regular files
and 512 total member headers. Every explicit directory uses a header slot.
The separate file and header budgets leave room for parent entries produced
by packaging tools while bounding the work on directory-heavy inputs.
A source archive with 128 files can pass with or without explicit parents.
The same inventory with more than 256 total headers is refused even when
every directory is an expected parent. Source inventory checks still compare
the expected regular paths and bytes and reject unexpected directories.
Reference comparisons require matching explicit entries.

Both formats accept up to 16 MiB per member and 32 MiB for the expanded TAR
stream, including headers, member padding, end markers and final zero
padding. A MiB is 1,048,576 bytes. The byte caps bound memory even for
compressible inputs. TAR end markers and zero padding use no member header
slots. Each limit is inclusive. Resource refusals start with
`Archive resource limit`. Inventory, type, content and malformed input
checks have their own diagnostics.

The gzip input cap is 8 MiB (8,388,608 bytes) for source and documentation
archives. Fresh Cabal, Stack and Haddock inputs were all below 0.6 MiB, so
the cap leaves more than thirteen times the largest measured compressed
size. The input and expanded caps apply independently. Compressed bytes
are counted as they are read, across the entire stream, including gzip
headers, trailers and empty or concatenated members. Reads are at most
32 KiB and at most one byte past the remaining allowance. That byte
distinguishes an archive ending exactly at the limit from excess input.
The verifier refuses the excess before passing the read to the inflater.
Valid concatenated members still form one TAR stream, and gzip and TAR
framing checks still apply. The verifier retains only the expanded bytes
produced by each output chunk, so small concatenated members do not pin
whole inflater buffers.

### Archive permissions and staging

Cabal and Stack source distributions and the Hackage-format Haddock inputs
use ordinary octal modes. The verifier accepts permission bits within octal
`0777`. Regular files must include owner read (`0400`). Explicit directories
must include owner read and search (`0500`). Setuid, setgid, sticky and any
other bits outside `0777` are refused. The TAR mode field must contain octal
digits followed by space or NUL padding. Blank fields, GNU base-256 modes
and malformed octal are refused. Ignored uid, gid and modification-time
fields still accept blank, GNU base-256 or valid octal encodings.

Archive admission validates mode on each input, including a reference
archive, before any candidate files are staged. Staging writes fresh files
with mode `0644` or `0755` when the header includes owner execute (`0100`).
Group and other execute bits alone do not request an executable staged
file. New directories use the local creation mask. The staging process
uses local ownership and timestamps. Source comparisons check inventory,
type and bytes after permission validation.

## Check the Python inventory

With the GHC 9.10.3 verification tools on `PATH`, run this check in a clean
Git checkout or stage all intended changes first.

```sh
./tools/check-python-guard
```

The shared guard checks the Git index and freshly built Cabal and Stack
source distributions against the empty baseline. Package commands read the
working tree, so keep it in sync with the index. The GHC 9.10.3 CI jobs compare
the PR head and proposed merge against the PR base, and pushes to main
against the previous main tip. Locally the check uses HEAD unless
`PYTHON_GUARD_BASE` names a fetched full commit ID. The initial adoption
uses the reviewed empty baseline against the pre-guard tip.

## Reproduce a CI job

CI on Ubuntu 24.04 runs seven locked plans on the PR head and GitHub's
proposed merge commit. Push jobs verify the triggering commit. To reproduce
a job, check out its SHA, put the matching GHC and Haddock on `PATH`, and
pass that version to the verifier.
Set `policy_bin` to the absolute path of the directory containing the
GHC 9.10.3 tools. The launcher uses that compiler to build the maintainer
executables and the driver uses it for the import-policy check.

```sh
EXPECTED_SHA="$(git rev-parse HEAD)" OLLAMA_VERIFY_POLICY_GHC_BIN="$policy_bin" \
  ./tools/verify-release 9.4.8
```

Use the top-level lock for 9.10.3 and the checked-in plans under
`packaging/stack/` for the other jobs. Some GHC 9.4.8 bindists require GNU gold
for `hsc2hs`. Use a separate `STACK_ROOT` per compiler when running jobs
concurrently.

The independent Cabal job uses GHC 9.2.8, Cabal 3.16.1.0, the public Hackage
index and `jq`. It enables both suites during solving and records every
package and version reachable from the API library in the job log. Use
`cabal.project.ghc-9.2.8` for the supported Cabal resolution on this compiler.

```sh
cabal update
cabal build all --project-file=cabal.project.ghc-9.2.8 --dry-run
./tools/check-cabal-runtime dist-newstyle/cache/plan.json
cabal test all --project-file=cabal.project.ghc-9.2.8 \
  --test-show-details=direct --test-options='--ignore-dot-hspec --seed=9124'
```

## Review a source archive

From a clean checkout of the proposed release commit, create and review
a local candidate:

```sh
cabal sdist
version=$(sed -n 's/^version: //p' package.yaml)
archive="$PWD/dist-newstyle/sdist/ollama-api-$version.tar.gz"
tar -tzf "$archive"
sha256sum "$archive"
OLLAMA_VERIFY_SDIST="$archive" ./tools/verify-release
```

For a supplied candidate, set `archive` to its absolute path and compare
its SHA-256 with the submitter's. This file is the verifier's sole archive input.
The verifier checks it against
the checkout before extracting and building an independent consumer.
It prints the checked archive's digest. Use the archive's README and
quickstart to review the distributed guides. Run the verification programs
from a Git checkout. Set `OLLAMA_VERIFY_ARTIFACTS` to an existing disk-backed
directory outside the checkout to retain the checked archive, Haddock and consumer
binaries. Otherwise the verifier removes its scratch directory on exit.

## Review and maintenance

Keep HTTP, filesystem effects and credentials in callers. Review changes
to public signatures, wire behavior and error precedence through the public
imports. Keep provider credentials and user data out of fixtures.

### Compatibility policy

The [first Hackage release](.agents/present.md#release-status), `0.1.3.0`,
established the compatibility baseline for the public API and observable
behavior. Compare later changes with the relevant published versions and
apply the Haskell Package Versioning Policy. [Baseline decision](https://github.com/black-belt-badger/ollama-api/issues/131)

### Development history

The checksum file `tools/verification/legacy-0.1.2.0.sha256` tracks intentional
changes to the legacy modules and regression suite during development. It
records changes since the
[original baseline at `db2146e`](https://github.com/black-belt-badger/ollama-api/blob/db2146e713229e2f7b31fa1f20c31425c6d04ed4/ci/legacy-0.1.2.0.sha256).
Use this history and the GitHub-only `v0.1.2.0` tag as regression evidence. [PR #19](https://github.com/black-belt-badger/ollama-api/pull/19)
made a metadata-only exception for Chat and Embed at the historical tag.
Chat exports `chatEndpoint` and projects its existing accessors from it.
Embed exports `legacyEmbeddingsEndpoint` for `/api/embeddings`. Both modules
retain their existing public signatures and codec implementations. The
System One checksum reflects [PR #21](https://github.com/black-belt-badger/ollama-api/pull/21),
which imports `foldl'` from `Data.Foldable` for older compilers.
The regression suite checksum reflects [PR #58](https://github.com/black-belt-badger/ollama-api/pull/58),
which moved `test/Spec.hs` to
`test/legacy/LegacySpec.hs` and the change from an executable `main` to a
discovered `spec`. Its previous SHA-256 was
`87bff0ba65cd8a7d4dbf8679f98df4b04e8a89f12e04bc7c203e5bee7bfc0f31`.
The examples, completion property and QuickCheck settings are the same.

### Pre-Hackage behavior changes

The candidate review updates the Reply checksum for PS expiry validation
and the Embed checksum for a Haddock clarification. PS accepts hour-only
offsets consistently and checks leap seconds at UTC month-end. Direct
embedding error precedence is unchanged.

The reviewed API revision `b9cd41a` passes all 20 current compatibility
checksums. Its manifest differs from the original frozen baseline on eight
entries. Chat, Embed, System One and the moved legacy test account for four
of those entries as described above. The other four came from the
[native contract review in PR #124](https://github.com/black-belt-badger/ollama-api/pull/124).

| Module | Observable change from the frozen baseline |
| --- | --- |
| `Ollama.Models` | `decodeModels` rejects a Tags envelope containing both `error` and `models`. The previous decoder returned the provider error. |
| `Ollama.Native` | `decodeProgress` rejects a completed byte count larger than the total when both are supplied. `parseCreateConfig` validates file map size and paths, draft quantization prerequisites, manifest-list conflicts and case-folded struct keys. |
| `Ollama.Reply` | UTC timestamp decoding checks leap-second placement. `parseWireTime` checks offsets in its zoned fallback. The new `decodeExclusiveReply` is available for callers that require disjoint success and error members. |
| `Ollama.Web` | `mkSearchRequest` rejects counts above ten and `decodeSearch` rejects mixed error and results envelopes. The request-aware decoder also applies the requested limit, or the provider default of five. |

The Haddock review refreshes 13 checksums for comment edits in the legacy
sources. The follow-up Cabal compatibility fix refreshes the checker and
legacy test checksums. The legacy checker validates a bounded numeric
projection for exponents that cannot fit in Scientific, preserving the
original request bytes and omitting unrepresentable optional reply numbers.
The original checksum manifest and historical tag are separate comparison
points. At `b9cd41a` the tag comparison differs on Models, Native, Reply,
System One, Web and the moved test.

The historical `v0.1.2.0` tag identifies
`7ae3f6960228edb0bfdff87c26614ed2937964bf`.

### Handoff

Report [CI results](#reproduce-a-ci-job) for the PR head and proposed merge
separately. Before an authorized merge, record the tree from
`git merge-tree --write-tree "$base" "$head"` only on exit 0. Review it
against the base. If either SHA moves, repeat the review and affected checks.

After integration, set `result` to the landed SHA reported by the merged PR.
Check the tree and parents against the [agreement](.agents/workflow-v1.md)
and confirm reachability from the refreshed target.

```sh
git fetch origin main
git show -s --format='%H %T %P' "$result"
git merge-base --is-ancestor "$result" origin/main
```

Check for later reversals. Link the push run and attempt on that exact
commit, list missing acceptance evidence and name the next owner.
Candidate upload and permanent publication with tagging require separate
owner approvals.
