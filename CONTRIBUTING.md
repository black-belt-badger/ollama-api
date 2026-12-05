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

From a clean checkout with Stack 3.11.1, GHC 9.10.3, cabal-install 3.16.1.0:

```sh
stack --system-ghc --lock-file error-on-write test \
  --ghc-options="-Wall -Wcompat -Werror"
TMPDIR=/var/tmp bash ci/verify.sh 9.10.3
```

The package integrity, source-archive, documentation and registration
checks now run in Haskell via `ci/CheckPackage.hs`, using the GHC 9.10.3
policy compiler. A small Bash coordinator remains for the external Stack,
Cabal, Haddock, tar and installed-consumer workflow; Python is not a
required verification dependency.

The strict verifier checks frozen legacy source bytes, exact JSON and error
semantics, request/response framing, negative import policies, both test
suites, the checked source archive, Haddock cross-links and an independent
consumer. Please do not weaken a gate merely to make a pull request green.

The six-compiler CI matrix covers GHC 9.2.8 through 9.12.4. Individual
dependencies are locked in CI profiles. Treat the GHC versions and dependency
bounds as distinct claims; check any newly supported combination.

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
[Prepared operations](docs/prepared-operations.md).

This policy does not grant contributors access to private 9rove applications.
