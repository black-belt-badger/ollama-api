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

**New to the library?** Use the [offline Chat quickstart](manual/public-api-guide.md)
to prepare a request and get `Hello!` from a supplied fixture. Then use
`Ollama.Native.Framing` to [display the same reply incrementally](manual/public-api-guide.md#display-the-same-answer-a-piece-at-a-time)
and try the [endpoint cookbook and public module examples](manual/cookbook.md).
The [contribution guide](CONTRIBUTING.md)
explains verification and compatibility. Use the private reporting path
in the [security policy](SECURITY.md). The current GitHub release tag v0.1.2.0
precedes the verified compiler-matrix update.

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

The [Chat walkthrough](manual/public-api-guide.md) includes build commands for
both a Git checkout and an extracted source archive. The example runner
accepts one or more recipe names, `list` to print the choices, `stream` to
display Chat one delta at a time, and `all` to run the full set.

- [Endpoint cookbook and module index](manual/cookbook.md)
- [Prepared-operations reference](manual/prepared-operations.md)
- [Pinned server coverage](manual/native-coverage.md)
- [Public API recommendations and compatibility implications](design/public-surface-recommendations.md)

For maintenance enquiries, contact [Marek Dudek](mailto:marek.dudek@gmail.com).

## Development

Run `runghc ci/Verify.hs` from the checkout with the tools in the
[contributor guide](CONTRIBUTING.md#local-verification). The guide also
covers reproducing CI jobs and reviewing source archives.
