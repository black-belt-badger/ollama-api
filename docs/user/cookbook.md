# Offline endpoint cookbook

[Build the example runner](public-api-guide.md#run-the-chat-example) before
trying these recipes. Use the same shell so `runner` still points to the
executable.

```sh
"$runner" list
"$runner" all
```

Pass any recipe name in the tables to the same executable. Each endpoint
recipe checks and prints the prepared method, path and query, destination,
identity, content type, request body, supplied HTTP status and reply bytes,
and the projected result. All fixtures run offline. The native test suite
runs the same recipes by name. See the [recipe source](../../examples/EndpointRecipes.hs)
and [test registration](../../test/native/ExampleSpec.hs).

Choose a task to find its runnable recipes:

- [Get a Chat or Generate reply, or stream it](#chat-and-generate)
- [Embed a batch or decode a decision](#embeddings-and-decisions)
- [Check server readiness or choose a model inventory](#readiness-and-model-inventory)
- [Manage models and blobs](#model-lifecycle-and-blobs)
- [Use account or web operations](#accounts-and-web)

The default destination in these tables is the configured server. A GET or
HEAD has no request body. POST bodies are JSON except for bodyless session
routes and the caller-provided blob upload. The fixture status is HTTP 200
unless the row gives another status.

## Chat and Generate

The [Chat walkthrough](public-api-guide.md#from-input-to-answer) uses
`prepareChat`. Run the paired recipes to compare the destination and
identity requirement while keeping the request body and reply the same.

```sh
"$runner" prepareChat prepareChat/cloud
```

Both print `Result "Hello!"`. The first prints `ConfiguredServer` and
`ConfiguredByExecutor`. The second prints `OllamaCloud` and
`DirectCloudBearer`.

Use the streaming counterparts for incremental output and the native
variants for extensions such as runner selection or continuation context.

| Route | Recipe name | Input, prepared request and result | If it fails |
| --- | --- | --- | --- |
| `POST /api/chat` | `prepareChat` | Send a user message “Say hello” to model `fixture` with `stream:false`. The done reply gives `Hello!`. | [Select the status first](#status-and-body-rules) |
| | `prepareChat/cloud` | Select `OllamaCloud` with `DirectCloudBearer` for the same single request. Decode the same `Hello!`. | [Read the route metadata](#destination-and-identity) |
| | `prepareChatStream` | Set `stream:true` on the same input. Two records give `Hel` and `lo!` with terminal evaluation count 2. Run `stream` to see the pieces displayed on one line. | [Handle a truncated stream](#stream-completion) |
| | `prepareNativeChat` | Add `runner:"mlx"` and select single mode. Extract `Hello!` from the native inference wrapper. | [Read the route metadata](#destination-and-identity) |
| | `prepareNativeChatStream` | Set `stream:true` with the same runner. Unwrap both progress and completion and display the same two deltas once. | [Handle a truncated stream](#stream-completion) |
| `POST /api/generate` | `prepareGenerate` | Send “Describe the sky” and an empty system prompt with `stream:false`. The completed `response` is `Blue sky.`. | [Select the status first](#status-and-body-rules) |
| | `prepareGenerate/cloud` | Select `OllamaCloud` with `DirectCloudBearer` for the same single request. Decode the same `Blue sky.`. | [Read the route metadata](#destination-and-identity) |
| | `prepareGenerateStream` | Set `stream:true`. Progress emits `Blue ` and completion emits `sky.`. | [Handle a truncated stream](#stream-completion) |
| | `prepareNativeGenerate` | Add a `{{ .Prompt }}` template override. The single reply gives `Blue sky.` and continuation context `[7,9]`. | [Read the route metadata](#destination-and-identity) |
| | `prepareNativeGenerateStream` | Use the same template with `stream:true`. Read both deltas and recover context `[7,9]` on completion. | [Handle a truncated stream](#stream-completion) |

## Embeddings and decisions

Run `"$runner" prepareEmbed` to decode two vectors in input order.
The media fixture exercises protocol shape with synthetic bytes. Check
the chosen model's [input profile](../developer/architecture/ollama-server-compatibility.md#embedding-input-profiles)
before sending image or audio data.

| Route | Recipe name | Input, prepared request and result | If it fails |
| --- | --- | --- | --- |
| `POST /api/embed` | `prepareEmbed` | Prepare the portable text batch `["red","blue"]` for `fixture`. The two vectors are `[[1,0],[0,1]]` in input order. | [Check the reply against its request](#request-bound-validation) |
| | `prepareEmbed/cloud` | Select `PortableEmbed OllamaCloud` for the same batch. The request requires `DirectCloudBearer` and the fixture gives the same ordered vectors. | [Read the route metadata](#destination-and-identity) |
| | `prepareEmbedWithRunner` | Add the configured-server runner `mlx`. The same ordered vectors come back. | [Read the route metadata](#destination-and-identity) |
| `POST /api/embeddings` | `prepareLegacyEmbeddings` | Prepare a single `prompt:"red"` with `options:null`. The legacy `embedding` field gives `[1,0]`. | [Check the reply against its request](#request-bound-validation) |
| `POST /v1/systemone` | `prepareSystemOne` | Send state “Draft reviewed” and the question `ready`. The validated answer is `NoulAnswer 0.75`. | [Check the reply against its request](#request-bound-validation) |
| | `prepareSystemOne/cloud` | Select `OllamaCloud` with `DirectCloudBearer` for the same question. Decode the same validated `ready` answer. | [Read the route metadata](#destination-and-identity) |
| | `prepareNativeSystemOne` | Adapt the same request to the native builder. The extended reply gives `NativeNoulAnswer 0.75` and 2 cached prompt tokens. | [Check the reply against its request](#request-bound-validation) |

## Readiness and model inventory

### Discovery projections

Run `"$runner" prepareTags prepareNativeTags prepareTagsDiscovery` to
compare three projections of the same catalog response. All return the
fixture name `fixture`. The latter two expose additional metadata.

Choose the least demanding projection that supplies the fields you need.
For a fixed destination, all three prepare the same bodyless `GET /api/tags`
request. Run the three recipe names on the common fixture to compare their
results, or append `/cloud` to each name for the public cloud catalog.

| Choose | When you need | Reply at an accepted status |
| --- | --- | --- |
| `prepareTags` | Ordinary model summaries, such as a picker that lists names | HTTP 200, `Reply [AvailableModel]`. Validates summary fields and ignores capability extensions. |
| `prepareNativeTags` | Typed capabilities or manifest details, such as a capability filter or runner display | HTTP 200, `Reply [NativeTag]`. Also validates capabilities and manifest details. |
| `prepareTagsDiscovery` | A best-effort inventory when optional metadata can be malformed | HTTP 200–299, `Reply [TagDiscovery]`. Projects usable fields independently and distinguishes remote marker states. |

Run `"$runner" prepareTagsDiscovery/partial-metadata` to see discovery
keep the name `fixture`, report the boolean `remote_model` as
`DiscoveryMalformed`, and report the absent `remote_host` as
`DiscoveryUnknown`. Discovery still requires a JSON body and a valid
catalog structure with a `models` array of objects. An empty HTTP 204
yields `MissingBody`. [Runnable inventory fixtures](../../examples/EndpointRecipes.hs)
Each prepared Tags projection rejects an envelope that combines a known
success field with `error`. Unknown extensions can still be inspected in
successful reply documents.

| Route | Recipe name | Input, prepared request and result | If it fails |
| --- | --- | --- | --- |
| `GET /` | `prepareRoot` | Read the exact plain-text body `Ollama is running`. | [Select the status first](#status-and-body-rules) |
| `HEAD /` | `prepareRootHead` | An empty body and 200 produce `()`. | [Keep HEAD bodies empty](#status-and-body-rules) |
| `GET /api/version` | `prepareVersion` | Extract `ServerVersion "0.1.2"` from the version object. | [Select the status first](#status-and-body-rules) |
| `HEAD /api/version` | `prepareVersionHead` | Check the version route with 200 and zero bytes. | [Keep HEAD bodies empty](#status-and-body-rules) |
| `GET /api/tags` | `prepareTags` | Read the model name `fixture` through the ordinary summary on the common catalog fixture. | [Use the intended inventory projection](#discovery-projections) |
| | `prepareTags/cloud` | Select `OllamaCloud` for the same catalog, which requires `PublicCloudCatalog`. | [Read the route metadata](#destination-and-identity) |
| | `prepareNativeTags`, `prepareNativeTags/cloud` | Read the same fixture with manifest runner `mlx` and advertised `completion` capability. | [Use the intended inventory projection](#discovery-projections) |
| | `prepareTagsDiscovery`, `prepareTagsDiscovery/cloud` | Read the name and the remote host as `DiscoveryPresent "https://example.com"` on the same fixture. | [Use the intended inventory projection](#discovery-projections) |
| `HEAD /api/tags` | `prepareTagsHead` | Check the catalog route with 200 and zero bytes on the configured server. | [Keep HEAD bodies empty](#status-and-body-rules) |
| `GET /api/status` | `prepareStatus` | Read `disabled:true` with cloud setting source `env`. | [Select the status first](#status-and-body-rules) |
| `POST /api/show` | `prepareShow` | Ask for `fixture` with `verbose:false`. The model description includes `FROM fixture`. | [Use the intended inventory projection](#discovery-projections) |
| | `prepareShowDiscovery` | Use the same input and response. Read `DiscoveryPresent ["completion"]` from its discovery projection. | [Use the intended inventory projection](#discovery-projections) |
| `GET /api/ps` | `preparePS` | Read loaded model `fixture` and context length 8192. | [Use the intended inventory projection](#discovery-projections) |
| | `prepareNativePS` | Read `fixture` and reported runner `mlx` from the same running row. | [Use the intended inventory projection](#discovery-projections) |

## Model lifecycle and blobs

Run `"$runner" preparePullStream` to see transfer progress followed by
the terminal `success` record. The example uses fixture bytes and
performs no model download.

| Route | Recipe name | Input, prepared request and result | If it fails |
| --- | --- | --- | --- |
| `POST /api/pull` | `preparePull` | Send model `fixture` with `stream:false` and decode status `success`. | [Check lifecycle completion](#stream-completion) |
| | `preparePullStream` | Use `stream:true` and read `downloading` at 2 of 4, then `success`. | [Check lifecycle completion](#stream-completion) |
| `POST /api/create` | `prepareCreate` | Prepare model `fixture` with a checked configuration from `base-fixture`. The single reply reports `success`. | [Check lifecycle completion](#stream-completion) |
| | `prepareCreateStream` | Stream the same creation. Read `writing manifest` followed by `success`. | [Check lifecycle completion](#stream-completion) |
| `POST /api/push` | `preparePush` | Prepare publishing `fixture` with `stream:false`. The synthetic terminal reply is `success`. | [Check lifecycle completion](#stream-completion) |
| | `preparePushStream` | Switch to `stream:true` and read `uploading` at 2 of 4, followed by `success`. | [Check lifecycle completion](#stream-completion) |
| `POST /api/copy` | `prepareCopy` | Copy source `fixture` to `fixture-copy`. Empty 200 selects `Nothing` for the optional copy reply. | [Select the status first](#status-and-body-rules) |
| `DELETE /api/delete` | `prepareDelete` | Supply `fixture-copy`. A successful 200 has zero body bytes and gives `()`. | [Require an empty body](#status-and-body-rules) |
| `HEAD /api/blobs/:digest` | `prepareBlobHead` | Use the SHA-256 digest of `abc` as a canonical path segment. Empty 200 gives `BlobPresent`. | [Distinguish the digest and the source](#blob-digest-and-upload) |
| `POST /api/blobs/:digest` | `prepareBlobUpload` | Prepare the same digest and `application/octet-stream` for the bytes supplied by the executor. Empty 201 gives `BlobCreated`. | [Distinguish the digest and the source](#blob-digest-and-upload) |

## Accounts and web

Run `"$runner" prepareMe prepareSignout` to decode the fixture account
`Reader` and then the successful empty result `()` from JSON `null`.

Use `prepareSignout` for session sign-out. It sends `POST /api/signout`
with no path argument. The deprecated `prepareDisconnect` route sends
`DELETE /api/user/keys/:encodedKey` and requires an already encoded segment.
Both expect JSON `null` at HTTP 200. [Session wire contract](../developer/architecture/README.md#local-account-session-and-experimental-operations)

| Route | Recipe name | Input, prepared request and result | If it fails |
| --- | --- | --- | --- |
| `GET /api/usage` | `prepareUsage` | Ask for `?range=7d&scope=self` with `SignedInServerAccount`. Read eight matching daily buckets, including the final partial day. | [Check the reply against its request](#request-bound-validation) |
| | `prepareUsage/cloud` | Select `OllamaCloud` with `DirectCloudBearer` for the same query. Decode the same eight daily buckets. | [Read the route metadata](#destination-and-identity) |
| `GET /api/balance` | `prepareBalance` | Use the configured server’s signed-in account. The purchased-balance fixture gives USD 2.50. | [Read the route metadata](#destination-and-identity) |
| | `prepareBalance/cloud` | Select `OllamaCloud` and observe `DirectCloudBearer`. Decode the same USD 2.50. | [Read the route metadata](#destination-and-identity) |
| `POST /api/me` | `prepareMe` | With no request body, read signed-in user `Reader` with plan `free`. | [Read the route metadata](#destination-and-identity) |
| `POST /api/signout` | `prepareSignout` | Prepare sign-out without a request body. JSON `null` at 200 gives `()`. | [Select the status first](#status-and-body-rules) |
| `DELETE /api/user/keys/:encodedKey` | `prepareDisconnect` | Prepare the deprecated sign-out alias with synthetic segment `Zml4dHVyZQ`. The pinned server ignores the segment and signs out its own account. JSON `null` gives `()`. | [Read the route metadata](#destination-and-identity) |
| `POST /api/web_search` | `prepareWebSearch` | Send query `fixture` with `max_results:2` to direct cloud. The ordered titles are `First hit` and `Second hit`. | [Read the route metadata](#destination-and-identity) |
| `POST /api/web_fetch` | `prepareWebFetch` | Prepare direct-cloud fetch for `https://example.com/hello`. Read title `Hello page`, content `Hello!` and an empty link list. | [Read the route metadata](#destination-and-identity) |
| `POST /api/experimental/web_search` | `prepareWebSearchExperimental` | Send the same search through the configured server with identity requirement `SignedInServerAccount`. Read the same ordered hits. | [Read the route metadata](#destination-and-identity) |
| `POST /api/experimental/web_fetch` | `prepareWebFetchExperimental` | Send the same URL through the configured server and decode the same fixture. | [Read the route metadata](#destination-and-identity) |
| `GET /api/experimental/model-recommendations` | `prepareModelRecommendations` | Read the configured server’s recommendations in order, `fixture-local` then `fixture:cloud`. | [Use the intended inventory projection](#discovery-projections) |

## Public module index

The first two entries use the Chat quickstart. Every other entry has a
runner command and a worked snippet in
[ModuleExamples.hs](../../examples/ModuleExamples.hs). For prepared work,
import shared names such as `mkModel` and `validateObject` from
`Ollama.Native.Contracts`. These are identical re-exports of the original
definitions. Import a module directly when you need an additional
capability, such as `Ollama.BlobDigest.blobPath` for building a blob path
or `Ollama.GenerationFields.keepAliveField` for serializing a field.

Direct codecs use their own failure types. For a `ReplyDecoder a`,
`Left String` means the payload failed decoding or validation,
`Right (Left Text)` contains a provider error, and `Right (Right (Reply a))`
carries the typed value and original bytes. The executor supplies the
status and any required record boundaries.

| Import | Worked example | Contract to check |
| --- | --- | --- |
| `Ollama.Native.Contracts` | [Validate a model and build Chat input](public-api-guide.md#from-input-to-answer) | Constructors validate local input. Native metric durations are in nanoseconds and evaluation counts are in tokens. |
| `Ollama.Native.Operations` | [Prepare Chat and interpret its reply](public-api-guide.md#from-input-to-answer) | The actual HTTP code selects the paired decoder or yields `UnexpectedStatus`. Body and record failures use `ProtocolError`. |
| `Ollama.Native.Framing` | [Keep a split record and inspect its remainder](#native-framing) | A positive byte limit excludes LF and includes any preceding CR. `RecordTooLarge` reports the limit. |
| `Ollama.Account` | [Encode usage parameters and decode the matching account reply](#account) | Usage decoding checks the original query and bucket window. Monetary fields are in USD. |
| `Ollama.BlobDigest` | [Canonicalize a blob digest path](#blobdigest) | Bad digest syntax gives `Left String`. A success body containing any bytes gives `UnexpectedBlobBody`. |
| `Ollama.Chat` | [Encode Chat and read a legacy chunk](#chat) | Decode failure is distinct from `ChatProviderError`. The completion check requires a final `done:true` chunk. |
| `Ollama.Delete` | [Encode deletion and decode its empty response](#delete) | Blank model names give `Nothing`. A nonempty success body gives `UnexpectedDeleteBody`. |
| `Ollama.Embed` | [Encode embedding input and decode its vector](#embed) | Optional dimensions must be positive. The decoder takes the original input and requires the expected vector count and uniform positive width. |
| `Ollama.Endpoint` | [Inspect the Chat and Generate endpoint descriptors](#endpoint) | These accessors describe wire metadata. The executor applies the status and authorization policy. |
| `Ollama.Generate` | [Read text from a legacy Generate response](#generate) | Decode failure is distinct from the provider error result. The completion check requires a final `done:true` chunk. |
| `Ollama.GenerationFields` | [Serialize a keep-alive field](#generationfields) | Legacy metadata and token log probability projections can omit malformed optional data. Keep-alive strings use provider syntax. |
| `Ollama.Image` | [Collect frames from a compatible image fixture](#image) | Supply positive dimensions in pixels and a positive step count when set. Complete exactly one valid image (at most 16 MiB) with a done frame. Assembly reports `MissingImage` or `MultipleImages`. |
| `Ollama.JSON` | [Validate a JSON options object](#json) | `Left String` indicates a failed object check. The checked encoding drops surrounding whitespace and preserves the interior spellings. |
| `Ollama.Model` | [Validate the same model through both imports](#model) | Empty or all-whitespace names give `Nothing`. Accepted text retains its spelling. |
| `Ollama.Models` | [Decode the lower-level catalog projection](#models) | Use the decoder for Tags, PS or Show. Sizes are bytes. Tags rejects mixed error and models envelopes. |
| `Ollama.Native` | [Decode a legacy transfer progress record](#native) | Progress counters are nonnegative bytes and completed cannot exceed total when both are present. Only status `success` signals completion. |
| `Ollama.Reply` | [Recover a value and its original bytes](#reply) | `decodeExclusiveReply` rejects provider errors mixed with known success fields. The wire time projection retains the spelling and UTC instant. |
| `Ollama.SystemOne` | [Validate a decision reply with its request](#systemone) | The decoder uses the original question names, kinds and choices. Malformed answers and provider errors are separate outcomes. |
| `Ollama.Web` | [Use the web search encoder and decoder directly](#web) | Search requires a query and a limit of 1–10 when specified. `decodeSearchFor` checks the requested ceiling. Fetch URL validation checks syntax. |

### Native Framing

Run `"$runner" Native.Framing`. Feed `{"n":` to `frameNext` and
retain `NeedInput pending`. Feed `1}\n{"n":2}` to `pending`. The first
record is `{"n":1}` and the untouched remainder is `{"n":2}`.

### Account

Run `"$runner" Account`. `encodeUsageQuery` gives
`?range=7d&scope=self` including the question mark. Pass the same query to
`decodeUsage` and count eight buckets in the decoded value.

### BlobDigest

Run `"$runner" BlobDigest`. `parseBlobDigest` accepts a `sha256:`
digest with 64 uppercase hex digits. `blobPath` builds an origin-relative
`/api/blobs/sha256:…` path whose hex digits are lowercase.
The contracts facade also exports the parser and the canonical digest text.

### Chat

Run `"$runner" Chat`. `encodeChatRequest` encodes a legacy
`UserMessage`. `decodeChatResponse False False` returns a `ChatReply`
whose text is `Hello!` and whose `chatDone` is true.

### Delete

Run `"$runner" Delete`. Build the deletion with `mkDeleteRequest`
(also in `Native.Contracts`), then `encodeDeleteRequest` gives
`{"model":"fixture-copy"}`. After accepting the HTTP status, call
`decodeDeleteSuccessBody` on zero bytes to obtain `()`.

### Embed

When a response includes both a string `error` and `embeddings`,
`Ollama.Embed.decodeEmbed` returns the provider error. The HTTP 200 decoder
from `prepareEmbed` reports `MalformedResponse` for the same mixed reply.

Run `"$runner" Embed`. `encodeEmbed` writes input `red` with
`truncate:true`. Pass the same `SingleInput "red"` to `decodeEmbed`
and read one vector, `[1,0]`.

### Endpoint

Run `"$runner" Endpoint`. Apply `endpointMethod` and `endpointPath`
to `Ollama.Chat.chatEndpoint` and `Ollama.Generate.generateEndpoint` to see
`POST /api/chat` and `POST /api/generate`. The original modules still
export these legacy constants.

- `Ollama.Chat` exports `chatMethod`, `chatPath`, `chatContentType` and `chatSuccessStatus`.
- `Ollama.Generate` exports `generateMethod`, `generatePath`, `generateContentType` and `generateSuccessStatus`.

### Generate

Run `"$runner" Generate`. Apply `decodeGenerateResponse` to the
fixture and read `responseText` from `Generated chunk` to get `Blue sky.`.

### GenerationFields

Run `"$runner" GenerationFields`. Use `keepAliveField` to encode
`UnloadImmediately` as `{"keep_alive":0}`. Prepared generation options
take the same `KeepAlive` from `Native.Contracts`.

### Image

Run `"$runner" Image`. Decode the legacy frames with
`decodeImageFrame`, keep the image from the first frame with `gatherImage`,
and pass the final `done:true` frame to `completeImage`. The result is the
three fixture bytes `abc`. This codec is for compatible server profiles.

### JSON

Run `"$runner" JSON`. Check `{ "temperature":0 }` with
`validateObject` and use `objectEncoding` to see the original whitespace
and number spelling. The same validator is available through
`Native.Contracts` for prepared options and schemas.

### Model

Run `"$runner" Model`. Validate `fixture` through `Ollama.Model`,
recover its spelling with `modelText` and compare the value with
`Ollama.Native.Contracts.mkModel "fixture"`. Both imports give the same
opaque `Model` type.

### Models

Run `"$runner" Models`. Decode the common catalog fixture with
`decodeModels` and map `availableName` over the reply to get `fixture`.

### Native

Run `"$runner" Native`. Decode a transfer record using
`decodeProgress`, then read status `downloading` and counts 2 of 4.
The result accessors also work when imported through `Native.Contracts`.

### Reply

Run `"$runner" Reply`. From a single decoded version reply,
`replyValue` gives `ServerVersion "0.1.2"` and `replyBytes` gives the
original JSON including surrounding spaces. Both accessors are also
available through `Native.Contracts`.

### SystemOne

Run `"$runner" SystemOne`. Supply the prepared recipe’s original
decision input to the lower-level `decodeSystemOneResponse` and read the
validated `ready` answer, `NoulAnswer 0.75`.

### Web

Run `"$runner" Web`. Build the search input with `mkSearchRequest`,
encode with `encodeSearch` and decode with `decodeSearch` to read the
same titles in order. `Native.Contracts` also exports the input constructor
and result types.

## Troubleshooting

The [downstream Chat example](public-api-guide.md#run-the-downstream-example)
executes status rejection, invalid response bytes and EOF after a progress
record against the packaged library.

### Status and body rules

Pass the actual status to `singleResponse` before calling `interpretBody`.
For example, `prepareVersion` rejects 404 with `UnexpectedStatus 404`.
An accepted 200 with no bytes for that same operation gives `MissingBody`.
HEAD and prepared Delete require zero bytes, so even one space gives
`UnexpectedBody`. Copy accepts an empty success body. Sign-out expects
the four JSON bytes `null`. An accepted status may select an error-body
decoder on routes that describe their error statuses.

### Stream completion

An EOF after a record with `done:false` is premature. At EOF,
`finishFraming` can offer one buffered record. Decode it once and accept
it only as completion if it is terminal. A record beyond the configured
budget fails with `RecordTooLarge`. Stop immediately after terminal
completion, even when the same chunk contains further bytes. For pull,
create and push, status `success` identifies the terminal record. A progress
record alone gives `IncompleteSingle` in single mode.

### Request bound validation

Keep the prepared operation paired with the transport response. Dropping
one of two vectors causes an embedding cardinality failure. After checking
count and uniform nonempty vectors, the decoder checks an explicit
dimension against the returned width. A System One
answer with an unasked name or unsubmitted choice fails validation.
A usage reply with a different range, scope, grouping or bucket window
fails validation even when its JSON parses.
Both prepared web search routes also check the result count against the
requested ceiling, which defaults to five when omitted and is at most ten.

### Destination and identity

Read both `requestDestination` and `requestIdentity` from the prepared
request. `DirectCloudBearer` calls for a bearer credential supplied by the
executor when it sends the request. The paired Chat recipes show the
change from `ConfiguredByExecutor` to `DirectCloudBearer` with the same
JSON and reply. Configured-server Usage and experimental search use that
server’s signed-in account. The cloud catalog is public. Inspect the configured
server profile when a native control or configured-server route is
unavailable.

### Blob digest and upload

A digest must have `sha256:` and exactly 64 hex digits. Empty 404 on the
blob HEAD selects `BlobAbsent`. Upload metadata carries the expected
digest and content type. Supply and verify the actual blob separately,
then interpret the upload status. Empty 201 selects `BlobCreated`.

See the [pinned coverage profile](../developer/architecture/ollama-server-compatibility.md)
for server and hosted qualifications.
