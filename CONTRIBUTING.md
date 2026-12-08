# Contributing to ollama-api

Use a focused branch, discuss substantial API changes in an issue, and state the
observable change and how you tested it in the pull request. For protocol
changes, cite the upstream source or version and include accepted and
rejected offline fixtures.

## Find the relevant material

- Use the [documentation index](docs/README.md) to find the manual,
  requirements, and contributor guidance.
- Start with the issue's acceptance criteria and the
  [requirements and design notes](docs/requirements/README.md). Keep proposals
  and unresolved decisions in their owning issues.
- Use the [public API guide](docs/user-manual/public-api-guide.md) and
  [tested cookbook](docs/user-manual/cookbook.md) for downstream usage. Keep runnable
  examples in `examples/` and use public imports and synthetic responses.
- Use [local verification](#local-verification) to build the package and
  test the patch. In the PR, link the issue and report the tested revision,
  commands, results, and remaining gaps. Cite the tested archive's digest
  when describing distribution results.
- Use the [release state](.agents/memory/current-state.md) to find integration and
  verification evidence. [#25](https://github.com/black-belt-badger/ollama-api/issues/25)
  owns release decisions. [#61](https://github.com/black-belt-badger/ollama-api/issues/61)
  owns the public manual, cookbook, and Haddock reader journey.

## Assistant setup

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

Preview before proposing any tracker or documentation update:

1. Select the issue or revision range, pin the integration revision, and
   read the owning decisions, merged PRs and verification records.
2. Record planned work from issues, integrated work from revisions on
   `main`, and published behavior from the artifact available on its
   stated channel. Record the date of any live observation. Keep missing
   approvals or evidence explicit.
3. Report each discrepancy with both sources, the destination and the
   proposed correction. Keep decisions with the maintainer and provide
   the preview for review before making tracker changes.

The [release-state audit](.agents/memory/current-state.md) applies this workflow
to the paired Hackage release.

## Local verification

Run the full verifier from the root of a Git checkout. If you have an
extracted source distribution, use the public guide's
[Cabal quickstart](docs/user-manual/public-api-guide.md#run-the-chat-example)
there, and use a matching checkout to [review the archive](#review-a-source-archive).

On Linux, put GHC and Haddock 9.10.3,
Stack 3.11.1 and cabal-install 3.16.1.0 on `PATH`. Install Git, GNU
coreutils, tar, gzip, zlib development headers (`zlib1g-dev` on Debian or
Ubuntu), and ICU's `uconv` (`icu-devtools`). Set up Pandoc as described under
[Generate the manuals](#generate-the-manuals).
The first build may fetch dependencies using the checked-in Stack locks.
Use a writable, executable temporary directory with room for a second
build. Set `OLLAMA_VERIFY_TMPDIR` to choose that directory if necessary.

```sh
./tools/verify-release
```

The verifier checks frozen legacy source bytes, exact JSON and error
semantics, request/response framing and the import policy. It runs both
strict test suites in the checkout and from fresh Stack and Cabal source
archives. It validates every gzip member through end of input, compares
exact TAR paths and bytes before staging, and checks the extracted tree.
Both archives get Markdown link checks, Haddock cross-links, an independent
installed-package consumer, public and hidden API boundary checks and all
shipped offline recipes. The native Hspec suite runs the same recipes and
uses QuickCheck for stream chunk repartitioning.

To exercise archive fixtures without a full build, run:

```sh
./tools/verify-release --archive-fixtures
```

### Generate the manuals

The Markdown files in `docs/user-manual/` are the source for the HTML
manuals shipped with Haddock. From a Git checkout, set up the pinned
renderer and run the standalone command after editing the Markdown. Put
[Pandoc 3.8.3](https://github.com/jgm/pandoc/releases/tag/3.8.3) on `PATH`
along with Stack 3.11.1 and GHC 9.10.3. If another GHC is first on `PATH`,
set `OLLAMA_VERIFY_POLICY_GHC_BIN` to the GHC 9.10.3 bin directory.

```sh
./tools/generate-manual
./tools/generate-manual --check
```

Include the regenerated HTML in the patch. The release verifier uses the same
executable to compare generated pages and check relative links in the checkout
and in each unpacked archive. From the checkout, run
`./tools/generate-manual --check SOURCE_DIR` to check a specific extraction.
Use `--check-haddock DIR` to check the guide, cookbook, and recipe links in a
built Haddock tree.

The [renderer comparison for #67](https://github.com/black-belt-badger/ollama-api/issues/67)
used Pandoc 3.8.3 with `commonmark+pipe_tables+gfm_auto_identifiers` and the
project's HTML template. Across five shipped pages, the generated manuals
preserved all 74 heading IDs, all 286 link destinations and all 16 code
blocks, including their language classes and copyable text. CommonMark
renders three list markers as bullets where the old pages showed literal
hyphens. The Haskell tool rewrites links to the generated pages, preserves
query and fragment spelling, and checks relative targets and anchors.

### Checkout tooling layout

| Path | Purpose |
| --- | --- |
| `tools/verify-release` | Contributor and CI launcher for the `verify-release` executable in `tools/verification/VerifyRelease.hs`. |
| `tools/package.yaml`, `tools/stack.yaml` and its lock | Local `ollama-api-tools` package and GHC 9.10.3 maintainer plan. |
| `tools/verification/` | `CheckPackage.hs` implements source, archive, link and registration checks. `ImportPolicy.hs` uses the GHC parser and samples from `fixtures/imports/`. `SourceArchive.hs`, `SourceArchiveFixtures.hs` and the legacy checksum live alongside them. |
| `tools/generate-manual`, `tools/docs/` | Standalone Haskell command in `GenerateManual.hs` and the Pandoc HTML template. |
| `tools/common/DocLinks.hs` | URL and filesystem checks shared by the package and manual tools. |
| `stack.yaml`, `packaging/stack/` | Locked library compiler plans. |
| `packaging/consumer/` | Separate downstream package template and compiler probes used with the independently unpacked library. |
| `.github/workflows/ci.yml` | Selects the compiler and revision, provisions dependencies and calls the contributor launcher. |

The launcher builds the maintainer executables in the tools project and
runs the driver with the selected library compiler on `PATH`. The driver
owns the checks for that plan, creates the library archives and builds the
library and consumer in fresh projects from the extracted distributions.
Library tests and examples live in `test/` and `examples/`.

The API and client each carry their own `SourceArchive.hs` and
`SourceArchiveFixtures.hs`. Replay the fixtures in all four Ollama and SEC
EDGAR packages when changing either file. The locked compiler profiles,
Haskell archive checks and extracted-package probes follow the sibling
repositories' verification conventions. [Ollama Client](https://github.com/black-belt-badger/ollama-client/tree/4443949/ci), [SEC EDGAR API](https://github.com/black-belt-badger/sec-edgar-api/tree/17deaa7/ci), [SEC EDGAR Client](https://github.com/black-belt-badger/sec-edgar-client/tree/e8fd95e/ci).

Run either test suite with `stack test ollama-api:test:ollama-api-test` or
`stack test ollama-api:test:ollama-api-native-test`. Each suite discovers
`*Spec.hs` modules exporting `spec` in its own directory under `test/`.
Append `--test-arguments='--seed=9124'` to reproduce the verifier's seed.
List new native test modules in `package.yaml` so Cabal ships them.

Change `package.yaml` before editing the generated descriptor. Stack 3.11.1
bundles Hpack 0.39.6. Regenerate the descriptor with
`stack --lock-file error-on-write --hpack-force config build-files` and review
the resulting `ollama-api.cabal` diff. Adding a shipped file also requires
updating the archive inventory in `tools/verification/CheckPackage.hs` and the staging
inputs in `tools/verification/VerifyRelease.hs`. For changes to
`tools/package.yaml`, regenerate its descriptor with
`stack --stack-yaml tools/stack.yaml --lock-file error-on-write --hpack-force config build-files`.

## Reproduce a CI job

CI on Ubuntu 24.04 runs six locked plans on the PR head and GitHub's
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
its SHA-256 with the submitter's. The verifier checks the archive against
the checkout before extracting and building an independent consumer.
It prints the checked archive's digest. Use the archive's README and
quickstart to review the distributed guides. Run the verification programs
from a Git checkout. Set `OLLAMA_VERIFY_ARTIFACTS` to an existing disk-backed
directory outside the checkout to retain the archives, Haddock and consumer
binaries. Otherwise the verifier removes its scratch directory on exit.

## Review and maintenance

Keep HTTP, filesystem effects and credentials in callers. Preserve
existing signatures, error precedence and frozen source bytes. Explain
any intentional compatibility change in the PR and exercise it through
public imports. Keep provider credentials and user data out of fixtures.

The compatibility checksum file `tools/verification/legacy-0.1.2.0.sha256`
protects the legacy modules and regression suite, including reviewed exceptions to the
[original baseline at `db2146e`](https://github.com/black-belt-badger/ollama-api/blob/db2146e713229e2f7b31fa1f20c31425c6d04ed4/ci/legacy-0.1.2.0.sha256).
Review intentional changes to that baseline together with their
compatibility consequences. [PR #19](https://github.com/black-belt-badger/ollama-api/pull/19)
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

Contributors can build and inspect the candidate and report the tested
SHA, checks and failures in the PR. Maintainers check each required job
on that SHA before integration. See [#25](https://github.com/black-belt-badger/ollama-api/issues/25)
for maintainer approval of candidate upload and the separate approval
for final publication and tagging.
