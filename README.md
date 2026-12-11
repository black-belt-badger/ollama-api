# ollama-api

`ollama-api` is a Haskell library for native Ollama request encoding and
response interpretation. Prepare a request to inspect its method, path,
destination, identity and exact body bytes, then apply the status and
response view paired with that request. Applications supply HTTP transport,
credentials, streaming reads, file access and resource management.

Development version 0.1.3.0 by Marek Dudek, licensed under the [MIT licence](LICENSE).
Use [ollama-client](https://github.com/black-belt-badger/ollama-client) for
managed HTTP execution. Both packages are preparing for a
[coordinated first Hackage release](.agents/present.md).

- `Ollama.Native.Contracts` provides typed inputs, smart constructors, result
  types and protocol errors.
- `Ollama.Native.Operations` prepares single, streaming and blob-upload
  operations and exposes their request and response views.
- `Ollama.Native.Framing` splits response chunks into size-bounded NDJSON
  records for the selected streaming decoder.

Start with the [offline Chat quickstart](docs/user/public-api-guide.md).
It takes you from a prepared request to a tested cookbook recipe in a
Git checkout or an unpacked source archive.
Find the complete prepared surface and the direct codecs in the
[architecture coverage map](docs/developer/architecture/coverage.md).
Report bugs through the [public issue tracker](https://github.com/black-belt-badger/ollama-api/issues).
Use the private reporting path in the [security policy](SECURITY.md).

We use AI-assisted software engineering (AI4SE) to refine issues,
implement changes, and review patches and release evidence. With or
without an assistant, use the [contributor workflow](CONTRIBUTING.md) and
its [local verification steps](CONTRIBUTING.md#local-verification).

## Verified compiler compatibility

All six Linux x86-64 jobs passed on integrated revision `4733e4d`.
The locked plans use LTS 24.67, Aeson 2.2.5.1, Hspec 2.11.18 and
QuickCheck 2.15.0.1. Each row uses its own GHC and Haddock, Stack 3.11.1
with Hpack 0.39.6, and cabal-install 3.16.1.0. [Integrated CI run](https://github.com/black-belt-badger/ollama-api/actions/runs/48393844550)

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
constructors, and the issue tracker URL in the archived Cabal file.
The tests cover exact JSON bytes and numeric tokens, malformed
input and error precedence, and NDJSON framing, completion and EOF.

The 9.10.3 plan uses the top-level Stack lock. The profiles in `packaging/stack/`
select the other compiler versions and pin dependency replacements. The
older compilers use newer `bytestring` and `text` where their bundled
versions fall below the existing bounds. The profile locks track affected
boot-package dependencies as well as these libraries. All supported profiles
override the snapshot's `unordered-containers` with 0.2.21.1.

The GHC 9.2.8 Stack profile uses `time` 1.12.2 and `th-compat` 0.1.3.
For Cabal on GHC 9.2.8, the supported runtime profile also requires
`constraints: th-compat == 0.1.3` in the consuming project. The default
Hackage solve can select a newer `th-compat` through `network-uri` and bring
in `directory`, which the runtime audit rejects. The
[independent Cabal job](CONTRIBUTING.md#reproduce-a-ci-job) checks the constrained
library closure and runs both tests against that resolution.

The separate GHC 9.14.2 profile is for local experiments. In addition to
the `unordered-containers` override, it selects a newer `tagged` to
accommodate the compiler's bundled `template-haskell`.

## Documentation

- [User manual](docs/user/README.md)
- [Present requirements](.agents/present.md) and [architecture](docs/developer/architecture/README.md)
- [Documentation index](docs/README.md)

For maintenance enquiries, contact [Marek Dudek](mailto:marek.dudek@gmail.com).
