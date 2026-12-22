# Architecture

## Why separate the API and Client?

An application can prepare a Chat request, inspect its exact JSON and decode a supplied response with `ollama-api`. To send the same request over HTTP, it passes the prepared operation to `ollama-client`. The API owns the protocol rules and typed failures. The Client owns connections, credentials, streaming callbacks, cancellation and upload sources.

Consider the trade-offs. A codecs-only API leaves each executor to pair routes, status codes and decoders correctly. A single HTTP library can provide a convenient entry point, but ties protocol consumers to its transport dependencies. Our two-package design binds each request to its response rules and lets applications choose an executor. It costs us a public boundary whose compatibility we must verify whenever the Client updates its API dependency. The [Client design review](https://github.com/black-belt-badger/ollama-client/issues/8) records the runtime responsibilities.

## API components and Client dependency

The C4 component view groups the public facades, shared codecs and internal
implementations inside `ollama-api`. `Ollama.Native.Operations` binds request
metadata and exact bytes or a blob digest to the corresponding response
rules. `Ollama.Native.Framing` splits response chunks for the executor to pass
to the selected decoder. Both libraries run in the caller's process.
The [coverage map](coverage.md) inventories the builders, wire routes and
all exposed and hidden modules. The [server compatibility inventory](ollama-server-compatibility.md)
records individual wire fields and differences between configured servers
and hosted services. Model transfers and inference both support incremental replies.

[![C4 component diagram showing Ollama Client depending on the pure Ollama API](api-components.svg)](api-components.svg)

[Editable C4 source](api-components.puml)

## Buffered replies and blob upload

The executor uses `singleRequest` for JSON, text and empty-body operations
and `uploadRequest` for upload metadata and the expected SHA-256 digest.
Before dispatching an upload, the executor verifies the exact bytes it
will send. The Client hashes immutable bytes directly or stages and hashes
a file snapshot, then sends the verified bytes. A digest mismatch ends
the operation without an HTTP request. This check also applies when the
server can return 200 for an existing blob without reading the body.

After dispatch the executor passes the actual status to `singleResponse`
or `uploadResponse`. The selected rule interprets a required, optional or
empty response body.
The executor can apply its own policy to unexpected statuses and body reads.

[![Sequence diagram showing blob verification before dispatch and status and body rule selection](single-and-upload.svg)](single-and-upload.svg)

[Editable buffered and upload sequence](single-and-upload.puml)

## Streaming Chat across the contract boundary

The caller constructs a `ChatInput`, prepares it with
`prepareChatStream ConfiguredServer`, and passes the resulting
`PreparedStream ChatPart ChatFinal` to `runStream` in
`Ollama.Native.Client`. The Client takes the request from `streamRequest`,
resolves the destination and credentials, and sends the prepared JSON.
It passes the actual HTTP status to `streamResponse` to select the decoder
bound to that request.

[![Sequence diagram showing streaming Chat preparation, HTTP execution, framing and typed results](streaming-chat.svg)](streaming-chat.svg)

[Editable sequence source](streaming-chat.puml)

The Client sets the record byte limit, reads chunks and skips blank records.
On `Progress`, it calls the caller's handler. `Continue` lets the Client
process any saved remainder before reading more bytes. `Stop` discards
that remainder and ends the run. `Terminal` ends consumption immediately
and returns a `ChatFinal` that can include the last message delta.
At EOF the Client tries to decode any buffered nonblank record from
`finishFraming`. If it still needs another record, it reports
`IncompleteStream`. The Client releases the acquired HTTP response and
connection before returning `Completed` or `Stopped`. A classified release
failure yields `ClientError`. External asynchronous cancellation propagates
as an exception after cleanup.

The [offline Chat walkthrough](../../user/public-api-guide.md#display-the-same-answer-a-piece-at-a-time)
exercises the same API boundary with supplied chunks.

## Release verification

The verifier runs from a checkout under a locked Stack compiler plan.
It checks the Cabal source inventory, verifies the candidate against the
checkout, and exercises the extracted library with its own tests,
Haddock and a downstream consumer.

[![Activity diagram of release verification in the checkout and extracted candidate](release-verification.svg)](release-verification.svg)

[Editable verification activity](release-verification.puml) ·
[Contributor verification commands](../../../CONTRIBUTING.md#local-verification)

## Regenerate the diagrams

Use Java, Graphviz (`dot` on `PATH`), and the DejaVu Sans font.
Download the PlantUML 1.2025.10 JAR from the
[pinned Maven release](https://repo.maven.apache.org/maven2/net/sourceforge/plantuml/plantuml/1.2025.10/).
Set `PLANTUML_JAR` to its path. The C4 macros come from the JAR's bundled
standard library, so rendering works offline after setup. From the repository
root, run the following command and review the four updated SVGs.

```sh
java -jar "$PLANTUML_JAR" -failfast2 -nometadata -tsvg \
  docs/developer/architecture/*.puml
```

## Public API design

These decisions follow from the [offline quickstart](../../user/public-api-guide.md)
and [cookbook](../../user/cookbook.md). Use those guides for the current
examples and commands.

| Recommendation | Disposition | Public API implications |
| --- | --- | --- |
| Start with the Native facades | The quickstart leads with Contracts and Operations and adds Framing for streaming. The module index distinguishes identical re-exports such as `mkModel` from direct imports for capabilities such as `blobPath`. | Existing import paths continue to support downstream callers. |
| Choose a named inventory projection | The [discovery recipes](../../user/cookbook.md#discovery-projections) compare the ordinary, native and discovery Tags projections using a shared offline fixture. | Each prepared operation carries its own result type and response rules. |
| Preserve typed failures when interpreting a buffered reply | The shipped quickstart defines a pure `interpretSingle` with `StatusRejected UnexpectedStatus` and `BodyRejected ProtocolError`. | The helper and type live in the examples. HTTP executors can select a body rule before collecting a bounded reply. |
| Prefer the sign-out route | The cookbook leads with `prepareSignout` and indexes the deprecated `prepareDisconnect` route for existing callers. The baseline already shipped both recipes and checked JSON `null` on success. | Both wire contracts retain their method, path and segment rules. |
| Use endpoint descriptors for shared route metadata | The cookbook compares the Chat and Generate descriptors. The baseline already exposed both descriptors and their legacy constants. | The original modules still export those constants for existing callers. |

A caller can consume one stream event at a time by pairing Framing with a
selected record decoder, as shown in the [stream walkthrough](../../user/public-api-guide.md#display-the-same-answer-a-piece-at-a-time).
The dedicated upload digest view likewise lets applications supply their
own blob source. Changes to exported helpers or builders remain separate
API decisions for maintainers.

## Native Generate contract decisions

These decisions apply to `prepareGenerate` and `prepareGenerateStream` for
native text generation. The evidence uses Ollama revision
`8ae8acb81afba9c3c67adf08190964eb7d1207ef`, the pin used by this package's
coverage map, and Python SDK revision `29b7d09d10df5e46810af4d7f1742ccd6ae0a290`.
Server behavior below comes from tracing the pinned source. The fixtures
exercise the public prepared operations offline at HTTP 200.
[Ollama pin](https://github.com/ollama/ollama/commit/8ae8acb81afba9c3c67adf08190964eb7d1207ef) ·
[Python SDK pin](https://github.com/ollama/ollama-python/commit/29b7d09d10df5e46810af4d7f1742ccd6ae0a290) ·
[Fixtures](../../../test/native/GenerateSpec.hs)

The compatibility baseline is `5965f650a216f79d350f7cdf71206684891fb6d4`.
The legacy Generate encoder has its own order. Its response codec requires a
text field, prioritizes a string error over metadata, rejects errors mixed
with core generation fields, accepts a reason on progress, and projects
detailed metrics and logprobs best effort. These legacy behaviors are
preserved byte for byte. The prepared verdicts below keep the exported types
and signatures. The PVP notes distinguish changes to observed behavior from
changes that would require a major version under the Haskell PVP.
[Legacy codec](../../../src/Ollama/Generate.hs) ·
[Legacy projections](../../../src/Ollama/GenerationFields.hs) ·
[Prepared baseline](https://github.com/black-belt-badger/ollama-api/blob/5965f650a216f79d350f7cdf71206684891fb6d4/src/Ollama/Internal/NativeInference.hs) ·
[Haskell PVP](https://pvp.haskell.org/#version-numbers)

### 1. Request object key order

- **Documented protocol.** JSON object members are unordered. Ollama's examples
  lead with model and prompt, put thinking before the stream flag in the
  thinking example, and put format after the stream flag in the schema example.
  The examples illustrate values and how to request modes.
  [RFC 8259](https://www.rfc-editor.org/rfc/rfc8259.html#section-1) ·
  [Generate examples](https://github.com/ollama/ollama/blob/8ae8acb81afba9c3c67adf08190964eb7d1207ef/docs/openapi.yaml#L1318-L1379)
- **Observed upstream.** The handler binds request JSON to named Go fields,
  then decodes the raw member named `think` by itself. The Go client sends
  a JSON-encoded `GenerateRequest`, whose field declaration order is another
  example of serialization order.
  [Handler binding](https://github.com/ollama/ollama/blob/8ae8acb81afba9c3c67adf08190964eb7d1207ef/server/routes.go#L308-L329) ·
  [Go request type](https://github.com/ollama/ollama/blob/8ae8acb81afba9c3c67adf08190964eb7d1207ef/api/types.go#L65-L136) ·
  [Go client](https://github.com/ollama/ollama/blob/8ae8acb81afba9c3c67adf08190964eb7d1207ef/api/client.go#L170-L185)
- **Verdict and fixtures.** Emit prepared top-level keys in the
  documentation-oriented order `model`, `prompt`, `suffix`, `images`, `system`,
  `think`, `stream`, `raw`, `format`, `keep_alive`, `options`, `logprobs`,
  `top_logprobs`, omitting fields according to their existing rules. Exact-byte
  fixtures cover both stream flags. For example, checked options
  `{"seed":42,"temperature":0.8}` and `{"temperature":0.8,"seed":42}` both pass
  and keep their bytes. Duplicate members remain malformed under the
  library's JSON policy.
- **Alternatives and PVP.** Retaining the old top-level order or sorting keys
  would send equivalent JSON. The chosen convention changes prepared request
  bytes when affected options are present. Code that compares whole request
  bytes can observe the reorder. The Haskell interface has no PVP major change.

### 2. Metrics and log probabilities

- **Documented protocol.** The JSON and NDJSON schemas describe optional model
  text, an ISO 8601 creation timestamp, integer token counts and durations
  measured in nanoseconds. The guide describes terminal statistics and the
  single-response schema specifies logprobs when enabled. It describes token
  strings, numeric log probabilities, integer byte arrays and arrays of
  alternatives. The stream schema leaves out the logprobs property.
  [Generate schemas](https://github.com/ollama/ollama/blob/8ae8acb81afba9c3c67adf08190964eb7d1207ef/docs/openapi.yaml#L116-L204) ·
  [Logprob schemas](https://github.com/ollama/ollama/blob/8ae8acb81afba9c3c67adf08190964eb7d1207ef/docs/openapi.yaml#L805-L839) ·
  [Generate guide](https://github.com/ollama/ollama/blob/8ae8acb81afba9c3c67adf08190964eb7d1207ef/docs/api.md#L98-L125)
- **Observed upstream.** The server emits optional metrics from runner
  counters and timings, fills overall durations at completion, and can
  stream logprobs on progress even with no visible delta. With
  `stream:false` it concatenates content and thinking and accumulates
  logprobs from every chunk. Go uses float64 scores, and the server produces
  integer octets from token bytes. Empty optional slices may be omitted.
  [Chunk and terminal construction](https://github.com/ollama/ollama/blob/8ae8acb81afba9c3c67adf08190964eb7d1207ef/server/routes.go#L760-L837) ·
  [Single-response aggregation](https://github.com/ollama/ollama/blob/8ae8acb81afba9c3c67adf08190964eb7d1207ef/server/routes.go#L854-L892) ·
  [Go token types](https://github.com/ollama/ollama/blob/8ae8acb81afba9c3c67adf08190964eb7d1207ef/api/types.go#L623-L642) ·
  [Server byte conversion](https://github.com/ollama/ollama/blob/8ae8acb81afba9c3c67adf08190964eb7d1207ef/server/logprob.go#L8-L44)
- **Verdict and fixtures.** Validate present known metrics on every success
  record and project them at completion. Accept absent metrics, zero and
  positive `Int64` counts and durations. Accept complete extended and basic
  ISO 8601 calendar timestamps with `Z` or a numeric offset. Fixtures include
  `2024-01-01T01:01:01Z`, `2023-08-04T08:52:19.385406455-07:00`,
  `20230804T155219Z` and `20230804T085219-0700`. The hour-only offset
  spelling, such as `-07`, is also accepted. Reject offset hours above 23 or
  minutes above 59, including `+99:99`, `-2400` and `+0060`, in single replies
  and in progress and terminal stream records. Fractional seconds may use a
  period or comma. At `24:00:00` every fractional digit must be zero, including
  digits beyond picosecond precision. A `:60` second must fall in the last
  minute of a UTC month after applying the offset. The pure decoder checks
  that placement without consulting a leap-second announcement table.
  `2024-01-01T24:00:00.0000000000000Z` and `20170101T054460,5+0545` are
  valid, while `20240101T240000,0000000000001-0700` and
  `2016-12-31T23:59:60-07` are malformed. Pass at most 12 fractional digits
  to the calendar parser and preserve the original text. The 16,000-digit
  fixtures exercise all three paths within an allocation budget. Reject
  invalid timestamps and null, fractional, negative, out-of-range or
  wrong-type counts and timings.
  [ISO 8601 basic date-time forms](https://datatracker.ietf.org/doc/html/draft-calconnect-vobject-vformat-04#section-5.4.8.4) ·
  [RFC 3339 numeric offset ranges](https://www.rfc-editor.org/rfc/rfc3339.html#section-5.6) ·
  [ISO 8601-1:2019 Amendment 1, clauses 3.1.1.24 and 5.3.2](https://preview.sist.si/sist-preview/81801/f527872a9fe34281ae3a4af8e730f3f8/ISO-8601-1-2019-Amd-1-2022.pdf) ·
  [RFC 3339 leap-second placement](https://www.rfc-editor.org/rfc/rfc3339.html#section-5.7)

  With logprobs requested, absent or empty arrays contribute no entries. Accept
  `[{"token":"x","logprob":-0.25,"bytes":[0,255],"top_logprobs":[{"token":"y","logprob":0}]}]`
  and validate every generated or alternative token. A requested null
  array, missing token or score, positive score, float64 overflow, byte
  outside 0–255, or malformed alternative makes the record malformed.
  Finite nonpositive scores and integer octets are the library's validation of
  log probabilities and bytes. Unrequested logprobs are unprojected, so
  both the valid array and `{"logprobs":null}` as a member of a success
  record yield no typed entries. Whole-document checks still apply,
  including duplicate keys inside unrequested fields.
- **Alternatives and PVP.** Terminal-only validation would miss invalid
  progress metrics. Dropping malformed requested entries could make a partial
  probability sequence look complete. Validating unsolicited entries could
  make an unused field reject a reply. The stricter prepared metric checks
  reject malformed inputs that previously passed. Exported types are unchanged,
  so the fix requires no PVP major change.

### 3. Missing and empty terminal response

- **Documented protocol.** The guide illustrates an explicit empty string for
  a terminal stream record and for loading or unloading a model. The newer
  streaming guide also shows a terminal record carrying the last text delta.
  The OpenAPI success schemas type `response` as a string and omit it from
  required fields.
  [Bundled Generate guide](https://github.com/ollama/ollama/blob/8ae8acb81afba9c3c67adf08190964eb7d1207ef/docs/api.md#L98-L125) ·
  [Load and unload examples](https://github.com/ollama/ollama/blob/8ae8acb81afba9c3c67adf08190964eb7d1207ef/docs/api.md#L434-L484) ·
  [Streaming guide](https://github.com/ollama/ollama/blob/8ae8acb81afba9c3c67adf08190964eb7d1207ef/docs/api/streaming.mdx#L5-L23) ·
  [Success schemas](https://github.com/ollama/ollama/blob/8ae8acb81afba9c3c67adf08190964eb7d1207ef/docs/openapi.yaml#L116-L204)
- **Observed upstream.** The local single writer concatenates the generated
  text and serializes its string `response` even when empty. An empty prompt
  with `keep_alive:0` selects unload. The ordinary empty-prompt path loads
  the model and leaves the Go field at its zero value. Both serialize that
  empty string. The NDJSON writer serializes the same field on each success record.
  The manifest-backed remote branch decodes and reserializes the Go struct,
  which also emits a string when the upstream field was absent or null.
  The Python SDK projects omission and null to `None` and preserves `""`.
  [Go response type](https://github.com/ollama/ollama/blob/8ae8acb81afba9c3c67adf08190964eb7d1207ef/api/types.go#L1122-L1162) ·
  [Single writer](https://github.com/ollama/ollama/blob/8ae8acb81afba9c3c67adf08190964eb7d1207ef/server/routes.go#L854-L896) ·
  [NDJSON writer](https://github.com/ollama/ollama/blob/8ae8acb81afba9c3c67adf08190964eb7d1207ef/server/routes.go#L2635-L2677) ·
  [Unload path](https://github.com/ollama/ollama/blob/8ae8acb81afba9c3c67adf08190964eb7d1207ef/server/routes.go#L479-L490) ·
  [Load path](https://github.com/ollama/ollama/blob/8ae8acb81afba9c3c67adf08190964eb7d1207ef/server/routes.go#L565-L574) ·
  [Unload fixture](https://github.com/ollama/ollama/blob/8ae8acb81afba9c3c67adf08190964eb7d1207ef/server/routes_generate_test.go#L2943-L2972) ·
  [Remote writer](https://github.com/ollama/ollama/blob/8ae8acb81afba9c3c67adf08190964eb7d1207ef/server/routes.go#L429-L453) ·
  [Go SDK](https://github.com/ollama/ollama/blob/8ae8acb81afba9c3c67adf08190964eb7d1207ef/api/client.go#L269-L285) ·
  [Python SDK response](https://github.com/ollama/ollama-python/blob/29b7d09d10df5e46810af4d7f1742ccd6ae0a290/ollama/_types.py#L275-L290)
- **Cloud evidence.** The explicit Cloud-model proxy can forward provider
  bodies unchanged. The pinned source parser recognizes `:cloud` and
  tagged `-cloud` suffixes after trimming whitespace and ignoring suffix
  case. A bare model ending in `-cloud` has no explicit source. Nested
  source suffixes are rejected by the server. The shared OpenAPI schema
  allows omission and gives a populated single example. This evidence
  leaves direct Cloud's empty single-reply serialization unresolved.
  [Model source parser](https://github.com/ollama/ollama/blob/8ae8acb81afba9c3c67adf08190964eb7d1207ef/internal/modelref/modelref.go#L28-L52) ·
  [Suffix rules](https://github.com/ollama/ollama/blob/8ae8acb81afba9c3c67adf08190964eb7d1207ef/internal/modelref/modelref.go#L99-L118) ·
  [Parser fixtures](https://github.com/ollama/ollama/blob/8ae8acb81afba9c3c67adf08190964eb7d1207ef/internal/modelref/modelref_test.go#L21-L71) ·
  [Explicit Cloud branch](https://github.com/ollama/ollama/blob/8ae8acb81afba9c3c67adf08190964eb7d1207ef/server/routes.go#L335-L347) ·
  [Proxy response copy](https://github.com/ollama/ollama/blob/8ae8acb81afba9c3c67adf08190964eb7d1207ef/server/cloud_proxy.go#L238-L257) ·
  [Single example](https://github.com/ollama/ollama/blob/8ae8acb81afba9c3c67adf08190964eb7d1207ef/docs/openapi.yaml#L1410-L1426)
- **Verdict and fixtures.** Both prepared single Generate builders require a
  string `response` for nonempty prompts served by the configured server's
  local and manifest-backed branches. `""` is valid. An explicit Cloud
  reference through that server retains the same terminal omission fallback
  as direct `OllamaCloud`. The tests cover both reference forms and verify
  that a forwarded thinking-only reply preserves thinking. Empty-prompt
  probes and terminal stream records also project omission to empty text.
  Null is malformed in every mode. Progress requires a string, and a
  response `done_reason` cannot turn a prompted request into a probe. The
  public types, request bytes and standalone legacy codecs retain their
  existing contract. [Issue #129](https://github.com/black-belt-badger/ollama-api/issues/129)

### 4. Provider error with metadata

- **Documented protocol.** The error guide identifies an `error` message for
  JSON failures and in-band NDJSON errors. Its NDJSON example places the
  error in a distinct record after progress. The error schema has an
  `error` string and permits additional properties. Neither specifies
  precedence when one object also carries generation payload.
  [Error guide](https://github.com/ollama/ollama/blob/8ae8acb81afba9c3c67adf08190964eb7d1207ef/docs/api/errors.mdx#L16-L36) ·
  [Error schema](https://github.com/ollama/ollama/blob/8ae8acb81afba9c3c67adf08190964eb7d1207ef/docs/openapi.yaml#L1182-L1187)
- **Observed upstream.** The local stream writer uses an internal status to
  choose the HTTP status before the first record and serializes error text
  alone on its normal in-band path. The remote-model branch can emit a
  `signin_url` in an authorization error, or `StatusCode`, `Status` and
  `error` when serializing Go `StatusError`. The Go and streaming Python SDKs
  detect a nonempty error before decoding the success record. Cloud-proxied
  response bodies can originate outside the local Generate handler.
  [Local stream writer](https://github.com/ollama/ollama/blob/8ae8acb81afba9c3c67adf08190964eb7d1207ef/server/routes.go#L2635-L2664) ·
  [Remote errors](https://github.com/ollama/ollama/blob/8ae8acb81afba9c3c67adf08190964eb7d1207ef/server/routes.go#L452-L475) ·
  [Cloud proxy](https://github.com/ollama/ollama/blob/8ae8acb81afba9c3c67adf08190964eb7d1207ef/server/cloud_proxy.go#L230-L280) ·
  [Go SDK](https://github.com/ollama/ollama/blob/8ae8acb81afba9c3c67adf08190964eb7d1207ef/api/client.go#L221-L257) ·
  [Python SDK](https://github.com/ollama/ollama-python/blob/29b7d09d10df5e46810af4d7f1742ccd6ae0a290/ollama/_client.py#L185-L203)
- **Verdict and fixtures.** Treat `model`, `created_at` and extension fields
  such as `status` and `trace_id` as error context, yielding
  `ProviderError` for a string `error`. The context is unprojected.
  Keep the existing prepared rejection of ambiguous records that include
  `done`, `done_reason`, text, thinking, context tokens, tool calls, numeric
  metrics or logprobs alongside an error. For example,
  `{"error":"model stopped","model":"fixture"}` is a provider failure, and
  `{"error":"model stopped","response":""}` and
  `{"error":"model stopped","done":false}` are malformed. This is library
  policy for mixed records. Other HTTP statuses still go through the
  prepared status contract.
- **Alternatives and PVP.** The prepared baseline rejected even model and
  timestamp context. The context allowance changes those malformed outcomes
  to provider failures. Adopting SDK-style error precedence for
  contradictory success payloads would be a separate behavior change.
  Defer that change unless the owner identifies a provider contract that
  requires it. The interface has no PVP major change.

### 5. Nonterminal completion reason

- **Documented protocol.** The OpenAPI schemas describe a string reason for
  stopping and a boolean completion flag. They specify neither a conditional
  rule tying the two members together nor a closed set of reason strings.
  [Generate response and stream schemas](https://github.com/ollama/ollama/blob/8ae8acb81afba9c3c67adf08190964eb7d1207ef/docs/openapi.yaml#L125-L183)
- **Observed upstream.** The local completion callback fills `done_reason`
  only on completion, and Go omits its zero value. The Python SDK
  describes a terminal-only reason and models it as an optional string
  independent of the flag. Go's struct unmarshal likewise imposes no
  cross-field check.
  [Server callback](https://github.com/ollama/ollama/blob/8ae8acb81afba9c3c67adf08190964eb7d1207ef/server/routes.go#L774-L823) ·
  [Go response type](https://github.com/ollama/ollama/blob/8ae8acb81afba9c3c67adf08190964eb7d1207ef/api/types.go#L1143-L1147) ·
  [Python SDK base response](https://github.com/ollama/ollama-python/blob/29b7d09d10df5e46810af4d7f1742ccd6ae0a290/ollama/_types.py#L230-L241)
- **Verdict and fixtures.** Let `done` classify the record. A string reason
  on `{"response":"delta","done":false,"done_reason":"future"}` leaves it
  as progress, yielding `IncompleteSingle` for a single response.
  `{"response":"","done":true,"done_reason":"future"}` retains the unknown
  reason in terminal metrics. A present number or explicit null fails the
  prepared string type check even on progress. Absent reasons remain optional.
- **Alternatives and PVP.** Rejecting a progress record solely for bearing a
  string reason would add a cross-field policy beyond the schema. A closed
  enumeration would lose future reason strings. The selected rule preserves
  string reasons and changes the outcome for incorrectly typed progress
  reasons previously ignored. It requires no PVP major change.

## Legacy embeddings

The pinned legacy embeddings handler forwards cloud model references before its local runner
and prompt handling. [Pinned request and reply types](https://github.com/ollama/ollama/blob/8ae8acb81afba9c3c67adf08190964eb7d1207ef/api/types.go#L807-L829) ·
[Pinned handler](https://github.com/ollama/ollama/blob/8ae8acb81afba9c3c67adf08190964eb7d1207ef/server/routes.go#L1434-L1494)

The JSON field order is `model`, `runner` when nonempty, `prompt`,
`keep_alive` when supplied, then `options`. The prompt always appears as
a string. On a fresh Go request, a missing or null prompt leaves the
empty string as its default. The prepared request expresses that case
with `"prompt":""`. Absent options encode as `"options":null`, matching
a nil Go map. An explicit empty options object encodes as
`"options":{}`. Supplied options preserve the checked object's bytes.
Keep-alive uses the shared `0`, `-1` or duration-string encoding.
[Go JSON marshalling rules](https://pkg.go.dev/encoding/json#Marshal) ·
[Go JSON unmarshalling rules](https://pkg.go.dev/encoding/json#Unmarshal)

HTTP 200 requires an exact JSON object with an `embedding` array of
finite double-precision numbers. The local handler sends
`{"embedding":[]}` when an empty prompt reaches it after successful
scheduling. An empty vector is a valid legacy reply. The typed result
keeps component order and the sign of negative zero. `Reply` retains the
exact delivered bytes.
A JSON error envelope at 200 yields `ProviderError`. An error object
that also contains `embedding` is malformed. Other statuses yield
`UnexpectedStatus` from `singleResponse`.

## Local account, session and experimental operations

The following operations target the configured server in Ollama v0.40.19.
Each has an empty query and requires a response body at HTTP 200.
[Pinned route table](https://github.com/ollama/ollama/blob/8ae8acb81afba9c3c67adf08190964eb7d1207ef/server/routes.go#L2418-L2433).

| Preparation | Method and path | Request body | HTTP 200 result | Error body statuses |
| --- | --- | --- | --- | --- |
| `prepareMe` | `POST /api/me` | Absent | `Reply UserResponse` | 401, 500, 503 |
| `prepareSignout` | `POST /api/signout` | Absent | `()` from JSON `null` | 401, 500 |
| `prepareDisconnect` | `DELETE /api/user/keys/:encodedKey` | Absent | `()` from JSON `null` | 401, 500 |
| `prepareWebSearchExperimental` | `POST /api/experimental/web_search` | `query`, optional `max_results` | `Reply [SearchResult]` | 400, 401, 403, 429, 500, 502 |
| `prepareWebFetchExperimental` | `POST /api/experimental/web_fetch` | `url` | `Reply FetchResult` | 400, 401, 403, 429, 500, 502 |
| `prepareModelRecommendations` | `GET /api/experimental/model-recommendations` | Absent | `Reply ModelRecommendations` | |

Only the web proxies set `application/json` for the request. They reuse
the direct-cloud web request and success codecs. The account, session and web
requests carry the `SignedInServerAccount` identity hint. The server signs
its own upstream requests and the local web handlers discard a caller's
Authorization header. Recommendations use `ConfiguredByExecutor` and can
come from built-in defaults or the server cache.
[Pinned account and web handlers](https://github.com/ollama/ollama/blob/8ae8acb81afba9c3c67adf08190964eb7d1207ef/server/routes.go#L2708-L2820),
[recommendation handler](https://github.com/ollama/ollama/blob/8ae8acb81afba9c3c67adf08190964eb7d1207ef/server/routes.go#L2464-L2480).

The account reply includes a UUID, email, name, plan and optional biography,
avatar URL and first and last names. The local handler supplies `free` when
the upstream plan is blank. The deprecated DELETE alias calls the same
handler as `POST /api/signout`. That handler ignores the path parameter and
signs out the account associated with the server's own key. Pass a nonempty
segment using only `A–Z`, `a–z`, `0–9`, `-` and `_` to `prepareDisconnect`.
Preparation preserves the spelling verbatim and returns `InvalidEncodedKey`
for other input. It validates the path spelling without decoding any key.
[Pinned account type](https://github.com/ollama/ollama/blob/8ae8acb81afba9c3c67adf08190964eb7d1207ef/api/types.go#L1180-L1190),
[signout handler](https://github.com/ollama/ollama/blob/8ae8acb81afba9c3c67adf08190964eb7d1207ef/server/routes.go#L2790-L2820).

Recommendation children retain the model and description, optional context
length, maximum output tokens, VRAM bytes, required plan and thinking
metadata. Resource estimates are nonnegative integers. Zero is accepted,
and a missing or null estimate yields `Nothing`. Thinking choices and
defaults use booleans or named levels. The local handler populates
`recommendations` from its list cache or defaults.
If the cache serves an unsupported thinking descriptor, `recommendationThinking`
is `Nothing` for that entry, and the reply retains the ordered list and
the original bytes.
The SDK's shared response type also declares `mappings` for app-specific
routes. The pinned local handler emits only `recommendations`.
[Pinned recommendation types](https://github.com/ollama/ollama/blob/8ae8acb81afba9c3c67adf08190964eb7d1207ef/api/types.go#L1016-L1045),
[pinned thinking type](https://github.com/ollama/ollama/blob/8ae8acb81afba9c3c67adf08190964eb7d1207ef/types/model/thinking.go#L9-L15),
[pinned cache validation and cloning](https://github.com/ollama/ollama/blob/8ae8acb81afba9c3c67adf08190964eb7d1207ef/server/model_recommendations.go#L317-L370).

The listed failure statuses require a JSON object with a string `error`.
At HTTP 200, a string `error` takes precedence over success fields. Both
produce `ProviderError "local Ollama returned an error"`. The status is the
one the application supplied to `singleResponse`. Provider messages, sign-in
URLs and parser details are discarded from typed errors. A malformed body
yields `MalformedResponse`, zero bytes yield `MissingBody`, and other
statuses yield `UnexpectedStatus`. The web proxy can pass through additional
upstream statuses. The application owns the raw response bytes and any
diagnostic handling for those responses.
[Pinned web proxy](https://github.com/ollama/ollama/blob/8ae8acb81afba9c3c67adf08190964eb7d1207ef/server/cloud_proxy.go#L180-L259),
[upstream rate-limit fixture](https://github.com/ollama/ollama/blob/8ae8acb81afba9c3c67adf08190964eb7d1207ef/server/routes_web_experimental_test.go#L128-L173),
[offline library fixtures](../../../test/native/ServiceSpec.hs).
