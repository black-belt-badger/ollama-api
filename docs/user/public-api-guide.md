# Get Hello! offline

Prepare a Chat request and decode a supplied reply using `ollama-api`.
Start with `Ollama.Native.Contracts` for validated inputs and typed results
and `Ollama.Native.Operations` for request preparation and reply
interpretation. The example uses a made-up model name and synthetic
response bytes. You need a Haskell build and the package dependencies.
The example runs without an Ollama server, a model download or credentials.

[User manual contents](README.md)

## Run the Chat example

Run one of the following blocks from the root of your Git checkout or
unpacked source archive. Keep the same shell for the later commands,
which use the `runner` path set here. The first build may fetch dependencies.

In a Git checkout, use Stack 3.11.1 and GHC 9.10.3 on your path.
Stack uses the checked-in dependency lock. Select the exact library unit
from Stack's local package database to build the runner against this checkout.

```sh
stack --system-ghc --no-install-ghc --lock-file error-on-write build ollama-api:lib
local_db=$(stack --system-ghc --no-install-ghc --lock-file error-on-write path --local-pkg-db)
unit=$(ghc-pkg --package-db="$local_db" field ollama-api id --simple-output)
mkdir -p .stack-work/offline
runner=.stack-work/offline/ollama-offline
stack --system-ghc --no-install-ghc --lock-file error-on-write exec ghc -- \
  --make -i -iexamples -hide-all-packages -Wall -Wcompat -Werror \
  -package base -package aeson -package bytestring -package text -package-id "$unit" \
  -outputdir .stack-work/offline -o "$runner" examples/Offline.hs
"$runner" prepareChat
```

In an unpacked source archive, use GHC 9.10.3 and cabal-install
3.16.1.0 on your path. `cabal exec` supplies the package environment for
the library built from this archive and its dependencies.

```sh
cabal build lib:ollama-api
mkdir -p dist-newstyle/offline
runner=dist-newstyle/offline/ollama-offline
cabal exec -- ghc --make -i -iexamples -Wall -Wcompat -Werror \
  -outputdir dist-newstyle/offline -o "$runner" examples/Offline.hs
"$runner" prepareChat
```

The example prints this request and result. The request has an empty query.

```text
prepareChat
Request POST /api/chat
Destination ConfiguredServer, identity ConfiguredByExecutor
Content-Type application/json
Body {"model":"fixture","messages":[{"role":"user","content":"Say hello"}],"stream":false}
Fixture 200 {"message":{"role":"assistant","content":"Hello!"},"done":true}
Result "Hello!"
```

Continue with [success and failure in a downstream app](#run-the-downstream-example)
to build a small Cabal executable against the same library.

## From input to answer

```text
 model + user message
          |
     prepareChat
       /      \
 HTTP request   prepared operation + status 200
                       |
                    body rule + fixture bytes
                       |
                     Hello!
```

1. Validate the model name with `mkModel`, add a `userMessage`, then
   pass that input and `ConfiguredServer` to `prepareChat`.
2. Read `singleRequest` to obtain the `RequestHead` and `BodyBytes`.
   An executor resolves the origin from the destination and sends the
   prepared method, origin-relative path and query, media type and exact
   bytes. `NoBody` represents an absent body. Send `JSONBytes` as supplied
   to preserve any checked JSON fragments and number spellings.
3. Pass the actual status to `singleResponse` on the same prepared value.
   An accepted status gives a `SingleBody ChatFinal`. Feed the supplied
   bytes to `interpretBody`, then project the assistant text with
   `chatContent . finalMessage`.

The helper and its failure type live in the shipped
[Chat quickstart source](../../examples/QuickstartCheck.hs). Follow
[`prepareChat` in the cookbook](cookbook.md#chat-and-generate) to run the
same fixture and compare its configured-server and direct-cloud requests.

```haskell
{-# LANGUAGE OverloadedStrings #-}

module QuickstartCheck (helloInput, helloRequest, helloReply, helloFixture,
                        SingleFailure (..), interpretSingle) where

import Data.ByteString (ByteString)
import Data.Text (Text)
import Ollama.Native.Contracts
  (ChatFinal, ChatInput, Destination (ConfiguredServer), Model, ProtocolError, UnexpectedStatus,
   chatContent, chatInput, defaultChatOptions, finalMessage, mkModel, userMessage)
import Ollama.Native.Operations
  (PreparedSingle, interpretBody, prepareChat, singleResponse)

helloInput :: Model -> ChatInput
helloInput model = chatInput model [userMessage "Say hello"] defaultChatOptions

helloRequest :: Maybe (PreparedSingle ChatFinal)
helloRequest = do
  model <- mkModel "fixture"
  pure (prepareChat ConfiguredServer (helloInput model))

data SingleFailure
  = StatusRejected UnexpectedStatus
  | BodyRejected ProtocolError
  deriving (Eq, Show)

interpretSingle :: PreparedSingle a -> Int -> ByteString -> Either SingleFailure a
interpretSingle prepared status bytes = do
  rule <- either (Left . StatusRejected) Right (singleResponse prepared status)
  either (Left . BodyRejected) Right (interpretBody rule bytes)

helloReply :: PreparedSingle ChatFinal -> Int -> ByteString -> Either SingleFailure Text
helloReply prepared status bytes =
  chatContent . finalMessage <$> interpretSingle prepared status bytes

helloFixture :: ByteString
helloFixture = "{\"message\":{\"role\":\"assistant\",\"content\":\"Hello!\"},\"done\":true}"
```

Chat 404 yields `StatusRejected (UnexpectedStatus 404)` before the body is
examined. Some operations accept a status specifically to read an error
envelope. A valid error envelope at 401 from `prepareMe` yields
`BodyRejected (ProviderError "local Ollama returned an error")`.

For buffered Chat with a nonempty message list, a terminal response that
omits `message` yields `MalformedResponse`. Within a message, `content:""`
and omitted `content` both yield empty text. Tool-only replies can have
empty text and still carry calls to execute. Empty-message-list probes
and stream terminators can omit `message`. Null `message` or `content`
yields `MalformedResponse`.

For buffered Generate through `ConfiguredServer`, a nonempty prompt requires
a string `response` unless the model explicitly selects Cloud, for example
`kimi-k2.5:cloud` or `kimi-k2.5:32b-cloud`. The empty string is valid. Explicit
Cloud proxy replies, buffered `OllamaCloud` replies, empty-prompt load and
unload probes, and stream terminators can omit `response`. A null `response`
yields `MalformedResponse`.

An HTTP executor can select the rule as soon as headers arrive and
collect a body within its own limit. See the [body
rules](cookbook.md#status-and-body-rules) for required, optional and
zero-byte replies.

## Display the same answer a piece at a time

Add `Ollama.Native.Framing` for bounded record splitting when you read
the streaming response in chunks.

```sh
"$runner" stream
"$runner" prepareChatStream
```

The first command prints the prepared request, then displays `Hel` and
`lo!` as separate writes on one line. The second prints the supplied
records and checks both deltas and the terminal metric.

```text
Request POST /api/chat
Destination ConfiguredServer, identity ConfiguredByExecutor
Content-Type application/json
Body {"model":"fixture","messages":[{"role":"user","content":"Say hello"}],"stream":true}
Hello!
```

The supplied HTTP 200 has two NDJSON records with a blank CRLF line between
them. The first read ends inside the first record.

```json
{"message":{"role":"assistant","content":"Hel"},"done":false}

{"message":{"role":"assistant","content":"lo!"},"done":true,"eval_count":2}
```

1. Call `prepareChatStream` with the same input. Inspect its request with
   `streamRequest`, then use `streamResponse prepared 200` to select the
   record decoder.
2. Start a framer with a positive byte limit. In the example the limit is
   128 bytes per record excluding LF. On `NeedInput pending`, keep that
   framer and supply the next read. On `Frame record rest`, skip blank
   records and feed each other record to the selected decoder.
3. Display each `Progress` delta as it arrives. Process the saved remainder
   with a fresh framer before reading another chunk. On `Terminal final`,
   display `finalMessage final` once and stop before reading the rest. The
   terminal record reports an evaluation count of 2 in this fixture.

At EOF, use `finishFraming` to offer at most one buffered record to
the decoder. If the stream ends before a terminal result, report
premature EOF. The transport owns cancellation and cleanup, including
when the caller stops after a progress event.

The shipped [streaming source](../../examples/StreamExample.hs) yields the
next event on demand, and the [display loop](../../examples/Offline.hs) flushes
each progress delta before asking for the next event. In a transport adapter,
the same order lets the consumer stop or slow subsequent reads.

## Run the downstream example

From the unpacked source archive, use GHC 9.10.3 and cabal-install
3.16.1.0 to build a fresh Cabal application. Copy the
[application](../../examples/Reader.hs), its two fixture modules and its
[Cabal file](../../examples/ollama-api-reader.cabal) into a separate directory.
Cabal builds the application against the library package from your archive.
The first build may fetch dependencies.

```sh
api_source=$PWD
app=$(mktemp -d)
cp examples/Reader.hs examples/QuickstartCheck.hs examples/StreamExample.hs \
  examples/ollama-api-reader.cabal "$app/"
printf 'packages: . "%s"\n' "$api_source" > "$app/cabal.project"
(cd "$app" && cabal run exe:ollama-api-reader)
```

The program prints these lines after any Cabal build output.

```text
200 valid body: Hello!
UnexpectedStatus: 418
200 invalid body: MalformedResponse
Stream progress: Hel
Stream ended: PrematureEOF
```

Both failure cases supply the same invalid body. The 418 is rejected before
decoding. The 200 selects a decoder, which reports malformed JSON. The
stream shows the received delta before the app reports EOF without a terminal
record. `SingleFailure` and `StreamFailure` belong to the example. The
library supplies `UnexpectedStatus`, `ProtocolError` and `FrameError`.

Use the same commands from a checkout if you want to build the app against
that tree with Cabal. Once the specified version is available from your
package index, use `packages: .` for the separate app to resolve it there.
For live execution, supply the name of a model available on your
configured server and follow the [Client path](#execute-a-prepared-operation-with-ollama-client).

## What to try next

Run `"$runner" all` for the whole example set, or pick a recipe from
the [endpoint cookbook](cookbook.md). The cookbook also has a
[worked index of all public modules](cookbook.md#public-module-index) and
[troubleshooting cases](cookbook.md#troubleshooting).

## Choose a surface

| Module | Use it for | Responsibility left to you |
| --- | --- | --- |
| `Ollama.Native.Contracts` | Validated model/input types, typed replies and protocol errors | Whether a model or operation suits the chosen server |
| `Ollama.Native.Operations` | Prepared single, stream and blob-upload requests plus matching response rules | HTTP, identity, authorization, body limits and cancellation |
| `Ollama.Native.Framing` | Bounded incremental NDJSON record splitting | Stream completion policy and deciding whether to read more |
| `Ollama.Chat`, `Ollama.Generate` and other legacy `Ollama.*` modules | Compatibility with the original exact-byte protocol encoders and decoders | Using their older lower-level interfaces correctly |

For a new integration, keep the prepared value from encoding through
decoding. Rules can depend on the input, destination and single or stream
mode. For an existing caller using `encodeChatRequest` and
`decodeChatResponse`, keep the legacy module if its wire behavior is what
the application needs. With direct codecs the caller chooses the HTTP
status and supplies any decoder flags, matching request data and completion
policy. For example, the legacy Chat decoder rejects nonempty tool calls.
Prepared Chat exposes tool calls in its typed reply.

The public `Ollama.Native.Contracts` facade re-exports relevant types from
legacy and internal modules. See the module Haddock for the types and
response contracts. The
[coverage profile](../developer/architecture/ollama-server-compatibility.md) identifies precisely which behaviors
were verified against the pinned server source, and where hosting/model
capabilities remain conditional.

## Read request metadata

`requestDestination` yields `ConfiguredServer` for the executor's origin
or `OllamaCloud` for the direct cloud profile. `requestQuery` contains
encoded bytes without the leading question mark. Append the question mark
only when there is a query. `requestIdentity` describes which identity
the executor uses.

| Identity | Meaning for the executor |
| --- | --- |
| `ConfiguredByExecutor` | Use application policy for the configured server |
| `SignedInServerAccount` | The configured server uses its own signed-in account |
| `DirectCloudBearer` | Direct cloud access requires an authorized bearer credential |
| `PublicCloudCatalog` | Direct cloud catalog is public |

Do not forward bearer tokens to an arbitrary configured-server origin, to a
redirected origin, or to a public catalog endpoint just because one exists.
The pure library neither supplies nor audits credentials. TLS trust, proxy
rules, redirects, authorization gates and paid-request confirmation belong
to the caller or to the managed transport in `ollama-client`.

## Model lifecycle and uploads

Prepared operations cover catalog discovery, model details, running models,
version and readiness, create/pull/push/copy/delete, embeddings, System One,
account data and certain web routes. **Not every route is portable.** Some
require a configured server, while others permit either destination. The
prepared request's destination and identity are authoritative for execution.

`prepareBlobUpload` yields a `PreparedUpload` describing the request and
its expected SHA-256 digest. The executor reads a caller-authorized source
within its resource limits and verifies the exact bytes before dispatch.
On a mismatch it returns a failure without sending a request. Otherwise it
sends the verified bytes and selects the upload rule using the actual
response status.

Avoid retries after uncertain dispatch or after any streamed output unless
a specific operation and policy prove replay safe. No retry policy is encoded
in `ollama-api`.

## Errors and guarantees

| Stage | Outcome | What to inspect |
| --- | --- | --- |
| Construct input | `Nothing`, `Left String`, `InputError`, `EncodedKeyError` or `InferenceInputError`, depending on the constructor | Correct the local input. Capability also depends on the selected server and model. |
| Select a response rule | `UnexpectedStatus` carries the actual HTTP code | Check the route and destination. This selection runs before decoding any body. |
| Apply the body rule | `MissingBody` or `UnexpectedBody` | Check the zero-byte policy for the selected status. |
| Decode the selected body or record | `MalformedResponse` or `ProviderError` | Inspect payload shape or provider failure. Provider error text can be sensitive. |
| Validate the result against the request | `IncompleteSingle`, `EmbeddingCardinality`, `EmptyEmbeddingVector`, `InconsistentEmbeddingWidth` or `MalformedResponse` | Check completion, returned counts and widths, and the original request parameters. |
| Split records and finish a stream | `RecordTooLarge` from the framer, or premature EOF detected by the caller | Discard the unfinished result or surface it as partial output. Success requires terminal evidence. |

Use the status and error constructor for program decisions. Diagnostic
text helps investigation and some routes redact provider details.
Transport timeouts, cancellation and uncertain server-side effects belong
to the executor. The [compatibility table](../../README.md#verified-compiler-compatibility)
records the tested Linux compiler and dependency plans.

## Execute a prepared operation with ollama-client

Use `Ollama.Native.Client` from the separate
[ollama-client](https://github.com/black-belt-badger/ollama-client) package.
Configure and scope a client with `withClient`, then pass the prepared
operation to `runSingle`, `runStream`, `runStreamWithTerminal` or
`runUpload`. The client supplies HTTP/TLS, credential routing, typed
failures, ordered callbacks and verified upload sources. The application
chooses the model, decides whether to send the request and handles the result.

The client quickstart linked from the [ollama-client README](https://github.com/black-belt-badger/ollama-client)
uses the same prepared Chat operation shown here.

## Match native options to the destination

Use `validateConfiguredChat` and `validateConfiguredGenerate` before
preparing a request for the pinned configured-server profile. Both check
the local `top_logprobs` range of 0–20. Use `Nothing` for the template
and continuation arguments to `validateConfiguredGenerate` with the
standard Generate builders. When using the native builders, pass the
same optional values to the check and the builder. An explicit count
bounds the returned alternatives per token in both single and streaming
replies. The generated token is separate from the alternatives.

For local Generate in raw mode, omit the template and any nonempty
continuation. The encoder omits system text in raw mode and the server
ignores a raw suffix after checking model support for insertion.
Non-raw insertion uses the prompt and suffix. The local insertion branch
does not consume system text or model-default messages. Use `Nothing`
for a fresh templated prompt with the model's default messages. `Just []`
explicitly suppresses those messages.

Use `DefaultManifest` in Show for normal runner selection. A blank
`SelectRunner` also asks the configured server for its default. Explicit
Cloud model references bypass local runner selection for Show, Chat,
Generate and Embed. The configured server clears `runner` before proxying.

For manifest-backed remote Chat and Generate, the configured server
normalizes `runner` and uses it to select the local manifest. It then
clears `runner` before forwarding to the remote target from that manifest.
Omitting the selector can change both the manifest and the remote target.

Show leaves the system prompt in place for an empty override. Its
`parameters` describe the stored options and its
`modelfile` includes the applied overrides. If you use both advertised
thinking fields in Show discovery, check that the default is among the
choices before selecting it.

A successful prepared embedding reply must match explicit dimensions
after count, empty-vector and uniform-width checks. An empty local batch
continues to expect no vectors. Hosted and experimental web search allow
at most ten results per request, and the reply may return fewer than the
requested maximum. Omission requests the default ceiling of five.

[Configured-server compatibility](../developer/architecture/ollama-server-compatibility.md)
