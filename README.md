# ollama-api

`ollama-api` is a Haskell library for native Ollama request encoding and
response interpretation. Prepare a request to inspect its method, path,
destination, identity and exact body bytes, then apply the status and
response view paired with that request. Applications supply HTTP transport,
credentials, streaming reads, file access and resource management.

Development version 0.1.2.0 by Marek Dudek, licensed under the [MIT licence](LICENSE).
Use [ollama-client](https://github.com/black-belt-badger/ollama-client) for
managed HTTP execution. Both packages are preparing for a
[coordinated first Hackage release](https://github.com/black-belt-badger/ollama-api/issues/25).

- `Ollama.Native.Contracts` provides typed inputs, smart constructors, result
  types and protocol errors.
- `Ollama.Native.Operations` prepares single, streaming and blob-upload
  operations and exposes their request and response views.

**New to the library?** Use the [offline Chat quickstart](docs/public-api-guide.md)
to prepare a request and get `Hello!` from a supplied fixture. Then use
`Ollama.Native.Framing` to [display the same reply incrementally](docs/public-api-guide.md#display-the-same-answer-a-piece-at-a-time)
and try the [endpoint cookbook and public module examples](docs/cookbook.md).
The [contribution guide](CONTRIBUTING.md)
explains verification and compatibility. Use the private reporting path
in the [security policy](SECURITY.md). The current GitHub release tag v0.1.2.0
precedes the verified compiler-matrix update. The first Hackage upload is
deliberately deferred, and no new upload/tag is implied by these guides.

## Verified compiler compatibility

The minimum verified compiler on Linux x86-64 is GHC 9.2.8. The locked plans use LTS 24.67,
Aeson 2.2.5.1, Hspec 2.11.18 and QuickCheck 2.15.0.1. Each row uses its
own GHC and Haddock, Stack 3.11.1 with Hpack 0.39.6, and cabal-install 3.16.1.0.

| GHC | `base` | `bytestring` | `text` | `time` | Library build | Both strict test suites | Distribution and consumer |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 9.2.8 | 4.16.4.0 | 0.12.2.0 | 2.1.3 | 1.12.2 | Pass | Pass | Pass |
| 9.4.8 | 4.17.2.1 | 0.12.2.0 | 2.1.3 | 1.12.2 | Pass | Pass | Pass |
| 9.6.7 | 4.18.3.0 | 0.12.2.0 | 2.1.3 | 1.12.2 | Pass | Pass | Pass |
| 9.8.4 | 4.19.2.0 | 0.12.1.0 | 2.1.1 | 1.12.2 | Pass | Pass | Pass |
| 9.10.3 | 4.20.2.0 | 0.12.2.0 | 2.1.3 | 1.12.2 | Pass | Pass | Pass |
| 9.12.4 | 4.21.2.0 | 0.12.2.0 | 2.1.4 | 1.14 | Pass | Pass | Pass |

The distribution checks include archive contents, `cabal check`, Haddock,
and tests, shipped examples and a consumer built from an independent extraction.
They also check the installed package's exports, hidden modules and opaque
constructors. The tests cover exact JSON bytes and numeric tokens, malformed
input and error precedence, and NDJSON framing, completion and EOF.

The 9.10.3 plan uses the top-level Stack lock. The profiles in `ci/stack`
select the other compiler versions and pin dependency replacements. The
older compilers use newer `bytestring` and `text` where their bundled
versions fall below the existing bounds. The profile locks track affected
boot-package dependencies as well as these libraries.

GHC 9.2.8 also uses `time` 1.12.2 and `th-compat` 0.1.3. The latter provides
the Template Haskell helpers `network-uri` uses. Newer `th-compat` releases
pull `directory` into the runtime dependency tree on GHC 9.2.8, which the
package audit rejects. For a Cabal project on GHC 9.2.8, use
`constraints: th-compat == 0.1.3` to reproduce that dependency choice.

The optional local GHC 9.14.2 trial passed the same checks with `base` 4.22.1.0,
`bytestring` 0.12.2.0, `text` 2.1.4 and `time` 1.15. Its lock selects newer
`tagged` and `unordered-containers` versions that accommodate the compiler's
bundled `template-haskell`. The trial is outside the release CI matrix.

## Try the shipped examples

The [Chat walkthrough](docs/public-api-guide.md) includes build commands for
both a Git checkout and an extracted source archive. The example runner
accepts one or more recipe names, `list` to print the choices, `stream` to
display Chat one delta at a time, and `all` to run the full set.

- [Endpoint cookbook and module index](docs/cookbook.md)
- [Prepared-operations reference](docs/prepared-operations.md)
- [Pinned server coverage](docs/native-coverage.md)
- [Public API recommendations and compatibility implications](docs/public-surface-recommendations.md)

For maintenance enquiries, contact [Marek Dudek](mailto:marek.dudek@gmail.com).

## Development

From a Git checkout, the default development compiler is GHC 9.10.3.

```sh
stack --system-ghc --lock-file error-on-write setup
stack --system-ghc --lock-file error-on-write test --ghc-options="-Wall -Wcompat -Werror"
```

Run the complete package verification with the default compiler and ICU's
`uconv` tool (`icu-devtools` on Debian and Ubuntu).

```sh
TMPDIR=/var/tmp runghc ci/Verify.hs
```

For another matrix entry, put that compiler and its Haddock first on `PATH`
and point the import-policy check at the 9.10.3 toolchain. The policy checker
uses GHC's parser API and shares its pinned compiler across the matrix.

```sh
TMPDIR=/var/tmp OLLAMA_VERIFY_POLICY_GHC_BIN=/path/to/ghc-9.10.3/bin \
  runghc ci/Verify.hs 9.4.8
```

CI on Ubuntu 24.04 runs all six Linux plans on the exact PR head and
on GitHub's proposed merge commit. Push jobs check the triggering
commit. To reproduce a job, check out its SHA, use the matching plan
and tools, and set `EXPECTED_SHA="$(git rev-parse HEAD)"` for the verifier.

The verifier builds fresh Stack and Cabal archives and tests both using
the same locked Stack plan. It checks member headers before extraction
and compares the complete private staging tree and file contents against
the checkout. Each archive gets seeded tests, Haddock, and a fresh installed
consumer. Set `OLLAMA_VERIFY_SDIST` to an absolute archive path to check a
third, supplied archive through the same gate.

By default the verifier removes its scratch directory on exit. To retain
the archives, Haddocks and consumer binaries, set `OLLAMA_VERIFY_ARTIFACTS`
to an existing disk-backed directory outside the checkout. Use a separate
`STACK_ROOT` per compiler if needed to isolate concurrent runs.

Some GHC 9.4.8 binary distributions configure `hsc2hs` for GNU gold. Use a
toolchain with that linker installed or configure the distribution for the
host's linker.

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
