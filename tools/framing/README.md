# Checking incremental NDJSON framing

Run the [same check as CI](../check-framing) from a Git checkout on Linux
x86-64 with Stack 3.11.1, GHC 9.10.3, Java 21, curl and tar.

```sh
./tools/check-framing
```

The first run downloads [Quint 0.35.1](https://github.com/quint-co/quint/releases/tag/v0.35.1)
and [Apalache 0.62.4](https://github.com/apalache-mc/apalache/releases/tag/v0.62.4)
into `$XDG_CACHE_HOME/arkalos-quint (normally ~/.cache/arkalos-quint)`. For offline use, point `QUINT_TOOLS_DIR` at a
directory containing the two release assets, `quint-linux-amd64` and
`apalache.tgz`. The runner checks both SHA-256 digests on every run. Quint
compiles [Framing.qnt](Framing.qnt) to temporary TLA+ through a local
Apalache server. The bundle pins the TLC explicit-state checker. The
[framing job](../../.github/workflows/ci.yml) uses its own Stack project. The package has no dependency on these tools.

## Shared runner pin

The tools-only [Stack project](stack.yaml) verifies the SHA-256 of the bundled
Arkalos package. Public CI and clean clones can build without credentials.
To reproduce the archive from an authorized Arkalos checkout, run from
the Ollama API repository root:

```sh
pin=356958c34b7ed3a9fb938da327cd275a0cf49302
git -C "$ARKALOS_CHECKOUT" archive --mtime=2000-01-01T00:00:00Z \
  --prefix=arkalos-quint/ "$pin:tools/arkalos-quint" | gzip -n > /tmp/arkalos-quint.tar.gz
cmp /tmp/arkalos-quint.tar.gz tools/framing/vendor/arkalos-quint-356958c.tar.gz
```

Set `EXPECTED_SHA` to require a clean checkout at the exact full revision.
The two replay checks compare every input and output row in order.

## Bound and caller

The model chooses a cap of 1, 2 or 3 bytes and builds every word of length
0 through 4 over `x` (120), CR (13) and LF (10). Each byte either starts a
chunk or extends the last nonempty chunk. One optional empty chunk can
appear before, between or after chunks, including on empty input. This
gives 121 words, 3,422 chunk lists and **10,266 cases** across the three caps.
For a partition with k nonempty chunks there are k + 1 places for the
empty read, plus the partition itself.

The caller always continues until the first error or a separate EOF event.
After a frame it drains the untouched suffix with a fresh budget before
reading the next chunk. The model stores pending bytes in order, abstracting
the reversed list of copied fragments in
[Framing.hs](../../src/Ollama/Native/Framing.hs). The reference concatenates
all chunks and splits at every LF before checking lengths. It preserves empty
records and CR. An empty residual list means no tail and a singleton means
one unterminated record. Error zero means success and a positive value is the
limit in `RecordTooLarge`.

## Properties and Haskell replay

Run the [FramingSpec](../../test/native/FramingSpec.hs) examples with the
[development toolchain](../../CONTRIBUTING.md#local-verification).

```sh
stack test ollama-api:test:ollama-api-native-test --test-arguments='--ignore-dot-hspec --seed=9124 --match Framing'
```

| Quint check | Observable result | Hspec example |
| --- | --- | --- |
| `wholeInput` | At EOF or the first error, the emitted prefix, error and final tail equal the whole-word reference. | “matches an LF split…” independently generates all 10,266 cases and calls the public Haskell framer. |
| `oneFrame` | A call either buffers all bytes, fails at the first excess byte, or emits exactly one record. Appending LF and the returned suffix reconstructs the pending bytes and chunk. | “drains the Quint exact-limit witness…” checks each returned suffix and the CR tail. |
| `budget` | Pending bytes plus nonnegative remaining capacity equal the cap. LF is free and CR consumes a byte. | “handles exact limits…” and “drains the Quint exact-limit witness…” test split records, empty reads, LF at the limit and an extra byte. |

The full search must finish with **61,245 distinct states** and an empty
queue. Only EOF and error states can stutter. Review any coverage change
before updating the expected count. The runner prints the revision,
versions, counts, both traces and elapsed time. It uses one worker,
fingerprint polynomial 0 and seed 154.

Both traces use cap 1 and chunks `["x", "", "\n\n\r"]`. The correct reader
emits `"x"` with suffix `"\n\r"`, emits an empty frame with suffix `"\r"`,
then returns CR at EOF. The deliberately false `noExample` predicate
requires TLC to show that successful path. The fault removes the one-byte
lookahead for LF, charging the delimiter against the cap. It must violate
`wholeInput` by reporting `RecordTooLarge 1` on the third chunk before
emitting anything. Both checks require TLC exit 12, the named violation
and the expected sequence of states. A timeout, compilation failure,
empty search, missing trace or unrelated error fails the job.

These results cover the finite model and the corresponding Haskell inputs.
They do not establish equivalence for arbitrary bytes, lengths, caps or
counts of empty chunks. Allocation, integer overflow, JSON decoding,
caller stop decisions, provider completion and transport are outside the model.
