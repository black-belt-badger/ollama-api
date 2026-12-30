# ollama-api

`ollama-api` prepares native Ollama requests and interprets replies in pure
Haskell. Inspect the prepared method, path, query, destination, identity and
exact body bytes. Then use the actual HTTP status to select the reply rule
paired with that request. Use [ollama-client](https://github.com/black-belt-badger/ollama-client)
for managed HTTP, credentials, streaming reads and upload sources.

[ollama-api 0.1.3.0 on Hackage](https://hackage.haskell.org/package/ollama-api-0.1.3.0)
by Marek Dudek, licensed under the [MIT licence](https://github.com/black-belt-badger/ollama-api/blob/444d0eaa0ebc7ccc7e1ac2a856636743a1817797/LICENSE).
The [source archive](https://github.com/black-belt-badger/ollama-api/blob/444d0eaa0ebc7ccc7e1ac2a856636743a1817797/CONTRIBUTING.md#review-a-source-archive) ships the
manual and examples. To read them offline, open `docs/user/README.md` in the unpacked archive.

- `Ollama.Native.Contracts` provides typed inputs, smart constructors, result
  types and protocol errors.
- `Ollama.Native.Operations` prepares single, streaming and blob-upload
  operations and exposes their request and response views.
- `Ollama.Native.Framing` splits response chunks into size-bounded NDJSON
  records for the selected streaming decoder.

Start with the [offline Chat quickstart](https://github.com/black-belt-badger/ollama-api/blob/444d0eaa0ebc7ccc7e1ac2a856636743a1817797/docs/user/public-api-guide.md)
to get `Hello!` from synthetic bytes and see how to handle rejected status,
malformed replies and interrupted streams. The
[cookbook](https://github.com/black-belt-badger/ollama-api/blob/444d0eaa0ebc7ccc7e1ac2a856636743a1817797/docs/user/cookbook.md) has worked recipes and a
[public module index](https://github.com/black-belt-badger/ollama-api/blob/444d0eaa0ebc7ccc7e1ac2a856636743a1817797/docs/user/cookbook.md#public-module-index) for
prepared operations and direct codecs.
Report bugs through the [public issue tracker](https://github.com/black-belt-badger/ollama-api/issues).
Use the private reporting path in the [security policy](https://github.com/black-belt-badger/ollama-api/blob/444d0eaa0ebc7ccc7e1ac2a856636743a1817797/SECURITY.md).

We use AI-assisted software engineering (AI4SE) to refine issues,
implement changes, and review patches and release evidence. With or
without an assistant, use the [contributor workflow](https://github.com/black-belt-badger/ollama-api/blob/444d0eaa0ebc7ccc7e1ac2a856636743a1817797/CONTRIBUTING.md) and
its [local verification steps](https://github.com/black-belt-badger/ollama-api/blob/444d0eaa0ebc7ccc7e1ac2a856636743a1817797/CONTRIBUTING.md#local-verification).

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
boot-package dependencies as well as these libraries. These LTS 24.67
profiles override the snapshot's `unordered-containers` with 0.2.21.1.

For the current checkout, the [opt-in LTS 25.3 plan](https://github.com/black-belt-badger/ollama-api/blob/main/CONTRIBUTING.md#lts-253-compatibility)
uses GHC 9.12.5 and the snapshot's `unordered-containers` 0.2.21.1.

The GHC 9.2.8 Stack profile uses `time` 1.12.2 and `th-compat` 0.1.3.
For Cabal on GHC 9.2.8, the supported runtime profile also requires
`constraints: th-compat == 0.1.3` in the consuming project. The default
Hackage solve can select a newer `th-compat` through `network-uri` and bring
in `directory`, which the runtime audit rejects. The
[independent Cabal job](https://github.com/black-belt-badger/ollama-api/blob/444d0eaa0ebc7ccc7e1ac2a856636743a1817797/CONTRIBUTING.md#reproduce-a-ci-job) checks the constrained
library closure and runs both tests against that resolution.

The separate GHC 9.14.2 profile is for local experiments. In addition to
the `unordered-containers` override, it selects a newer `tagged` to
accommodate the compiler's bundled `template-haskell`.

## Documentation

- [User manual](https://github.com/black-belt-badger/ollama-api/blob/444d0eaa0ebc7ccc7e1ac2a856636743a1817797/docs/user/README.md)
- [Current requirements and release status on main](https://github.com/black-belt-badger/ollama-api/blob/main/.agents/present.md)
- [Architecture](https://github.com/black-belt-badger/ollama-api/blob/444d0eaa0ebc7ccc7e1ac2a856636743a1817797/docs/developer/architecture/README.md)
- [Documentation index](https://github.com/black-belt-badger/ollama-api/blob/444d0eaa0ebc7ccc7e1ac2a856636743a1817797/docs/README.md)

For maintenance enquiries, contact [Marek Dudek](mailto:marek.dudek@gmail.com).
