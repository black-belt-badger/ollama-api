# Contributing to ollama-api

Try the [offline Chat quickstart](manual/public-api-guide.md). Use a focused
branch, discuss substantial API changes in an issue, and state the
observable change and how you tested it in the pull request. For protocol
changes, cite the upstream source or version and include accepted and
rejected offline fixtures.

## Local verification

From the repository root on Linux, put GHC and Haddock 9.10.3,
Stack 3.11.1 and cabal-install 3.16.1.0 on `PATH`. Install Git, GNU
coreutils, tar, gzip, zlib development headers (`zlib1g-dev` on Debian or
Ubuntu), and ICU's `uconv` (`icu-devtools`).
The first build may fetch dependencies using the checked-in Stack lock.
Use a writable, executable temporary directory with room for a second
build. Set `OLLAMA_VERIFY_TMPDIR` to choose that directory if necessary.

```sh
runghc ci/Verify.hs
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
stack --system-ghc --no-install-ghc --lock-file error-on-write \
  exec --package zlib -- runghc -ici -package=Cabal -package=zlib \
  ci/CheckPackage.hs archive-fixtures
```

The API and client each carry their own `SourceArchive.hs` and
`SourceArchiveFixtures.hs`. Replay the fixtures in all four Ollama and SEC
EDGAR packages when changing either file.

Run either test suite with `stack test ollama-api:test:ollama-api-test` or
`stack test ollama-api:test:ollama-api-native-test`. Each suite discovers
`*Spec.hs` modules exporting `spec` in its own directory under `test/`.
Append `--test-arguments='--seed=9124'` to reproduce the verifier's seed.
List new native test modules in `package.yaml` so Cabal ships them.

Change `package.yaml` before editing the generated descriptor. Stack 3.11.1
bundles Hpack 0.39.6. Regenerate the descriptor with
`stack --lock-file error-on-write --hpack-force config build-files` and review
the resulting `ollama-api.cabal` diff. Adding a shipped file also requires
updating the archive inventory in `ci/CheckPackage.hs` and the staging
inputs in `ci/Verify.hs`.

## Reproduce a CI job

CI on Ubuntu 24.04 runs six locked plans on the PR head and GitHub's
proposed merge commit. Push jobs verify the triggering commit. To reproduce
a job, check out its SHA, put the matching GHC and Haddock on `PATH`, and
pass that version to the verifier.
Keep GHC 9.10.3 available for the source-policy parser. For example, set
`policy_bin` to the directory containing the GHC 9.10.3 tools before running:

```sh
EXPECTED_SHA="$(git rev-parse HEAD)" OLLAMA_VERIFY_POLICY_GHC_BIN="$policy_bin" \
  runghc ci/Verify.hs 9.4.8
```

Use the top-level lock for 9.10.3 and the checked-in plans under
`ci/stack/` for the other jobs. Some GHC 9.4.8 bindists require GNU gold
for `hsc2hs`. Use a separate `STACK_ROOT` per compiler when running jobs
concurrently.

## Review a source archive

From a clean checkout of the proposed release commit, create and review
a local candidate:

```sh
cabal sdist
archive="$PWD/dist-newstyle/sdist/ollama-api-0.1.2.0.tar.gz"
tar -tzf "$archive"
OLLAMA_VERIFY_SDIST="$archive" runghc ci/Verify.hs
```

For a supplied candidate, set `archive` to its absolute path and compare
its SHA-256 with the submitter's. The verifier checks the archive against
the checkout before extracting and building an independent consumer.
It prints the checked archive's digest. Use the archive's README and
quickstart to review the distributed guides. Run the `ci/` tools from a
Git checkout. Set `OLLAMA_VERIFY_ARTIFACTS` to an existing disk-backed
directory outside the checkout to retain the archives, Haddock and consumer
binaries. Otherwise the verifier removes its scratch directory on exit.

## Review and maintenance

Keep HTTP, filesystem effects and credentials in callers. Preserve
existing signatures, error precedence and frozen source bytes. Explain
any intentional compatibility change in the PR and exercise it through
public imports. Keep provider credentials and user data out of fixtures.

The compatibility checksum file `ci/legacy-0.1.2.0.sha256` records the legacy
modules and regression suite at the initial public version. Review intentional
changes to that baseline together with their compatibility consequences.
The Chat and Embed checksums include a reviewed metadata-only exception from
the [original baseline at `db2146e`](https://github.com/black-belt-badger/ollama-api/blob/db2146e713229e2f7b31fa1f20c31425c6d04ed4/ci/legacy-0.1.2.0.sha256).
Chat exports `chatEndpoint` and projects its existing accessors from it.
Embed exports `legacyEmbeddingsEndpoint` for `/api/embeddings`. Both modules
retain their existing public signatures and codec implementations. The
System One checksum reflects the import of `foldl'` from `Data.Foldable`,
which is available on the older compilers.
The regression suite checksum reflects the move from `test/Spec.hs` to
`test/legacy/LegacySpec.hs` and the change from an executable `main` to a
discovered `spec`. Its previous SHA-256 was
`87bff0ba65cd8a7d4dbf8679f98df4b04e8a89f12e04bc7c203e5bee7bfc0f31`.
The examples, completion property and QuickCheck settings are the same.

Contributors can build and inspect the candidate and report the tested
SHA, checks and failures in the PR. Maintainers check each required job
on that SHA before integration. Creating tags, uploading candidates
or publishing a release requires separate maintainer authorization.
