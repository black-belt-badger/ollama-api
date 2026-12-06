# Contributing to ollama-api

Thank you for considering a contribution. This is a deliberately **pure,
transport-independent** Haskell package. The public home is
[Black Belt Badger](https://github.com/black-belt-badger/ollama-api).

Please open an issue before a substantial API change. Small documentation,
test and independently reproduced codec corrections are welcome as focused
pull requests. Include a short statement of the source/version of the Ollama
protocol behavior, when applicable, plus positive and negative offline
fixtures. Do not include private provider credentials or real user data.

## Local verification

Use Stack 3.11.1, GHC 9.10.3, cabal-install 3.16.1.0 and ICU's `uconv`
(`icu-devtools` on Debian and Ubuntu) from a clean Linux checkout.

```sh
stack --system-ghc --lock-file error-on-write test \
  --ghc-options="-Wall -Wcompat -Werror"
TMPDIR=/var/tmp runghc ci/Verify.hs 9.10.3
```

The package integrity, source-archive, documentation and registration
checks now run in Haskell via `ci/CheckPackage.hs`, using the GHC 9.10.3
policy compiler and its bundled Cabal parser. The Haskell driver runs Stack,
Cabal, Haddock and the installed-consumer workflow. The locked Stack
snapshot supplies the Haskell zlib package for gzip-only decoding through
end of input. The verifier then compares exact tar members and file bytes
to the source manifest before staging. Install the system zlib development
headers and GNU gzip to build the verifier and generate its fixtures.

The API and client each carry their own copy of `SourceArchive.hs` and
`SourceArchiveFixtures.hs`. They can verify their archives independently.
When changing either file, replay the archive fixtures in all four Ollama
and SEC EDGAR packages. To run these fixtures alone, use
```sh
stack --system-ghc --no-install-ghc --lock-file error-on-write \
  exec --package zlib -- runghc -ici -package=Cabal -package=zlib \
  ci/CheckPackage.hs archive-fixtures
```

The strict verifier checks frozen legacy source bytes, exact JSON and error
semantics, request/response framing, negative import policies, both test
suites, the complete extracted source archive, Haddock cross-links and an
independent consumer that imports the public quickstart. It also compiles
and runs every shipped cookbook recipe against the installed package. The
native Hspec suite runs the same recipes and exercises chunk repartitioning
with QuickCheck. Please do not weaken a gate merely to make a pull request
green.

Run either suite independently with `stack test ollama-api:test:ollama-api-test`
or `stack test ollama-api:test:ollama-api-native-test`. Hspec discovers
`*Spec.hs` modules exporting `spec` under `test/legacy` or `test/native`,
respectively. Each suite has its own discovery entry point. Append
`--test-arguments='--seed=9124'` to replay the review run. The legacy completion
property explicitly uses QuickCheck seed 10201 and initial size 0, with
200 successful cases, maximum size 40 and maximum 200 shrinks.
List new native test modules in `package.yaml` so Cabal ships them in the source
archive. The explicit list leaves out the standalone `examples/Offline.hs`
program.

The six-compiler CI matrix covers GHC 9.2.8 through 9.12.4. Individual
dependencies are locked in CI profiles. Treat the GHC versions and dependency
bounds as distinct claims; check any newly supported combination.

## Package boundary

The main Cabal library lists public modules in `exposed-modules`. Start with
`Ollama.Native.Contracts`, `Ollama.Native.Operations` and `Ollama.Native.Framing`
for the prepared API. Existing public compatibility modules remain available.
The implementation under `Ollama.Internal` is hidden.

Shared examples in `examples/` use public imports and supply reply bytes and
status values directly. Hspec runs the same recipes. The library has no Cabal
executable component. `examples/Offline.hs` is an example entry point built
against the installed package by the verifier, which also checks that external
imports of hidden modules fail.

## Design conventions

- Reuse smart constructors and typed prepared operations; preserve
  established public API and error precedence unless change is reviewed.
- Keep HTTP, filesystem effects, credentials, model-policy decisions, tool
  execution and UI logic out of this package. The planned effectful
  `ollama-client` belongs in a separate repository.
- Keep byte-exact legacy compatibility checks. If a necessary change touches
  a frozen file, document the reason and compare the old/new behavior and
  consumer impact explicitly rather than silently updating its checksum.
- Add source-backed regression fixtures for both valid and malformed cases.
  Report a tested source revision and version; do not claim server behavior
  from inference alone.
- Keep reviews scoped, use a feature branch, and require green exact-head CI
  for integration. Maintainer approval is required for tags, releases,
  Hackage candidate uploads and final publication.

Current package compatibility and API reference:
[README](README.md) · [Public API guide](docs/public-api-guide.md) ·
[Cookbook](docs/cookbook.md) · [Prepared operations](docs/prepared-operations.md).

This policy does not grant contributors access to private 9rove applications.
