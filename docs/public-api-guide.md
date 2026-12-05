# Using the pure Ollama API library

`ollama-api` prepares and validates native Ollama protocol operations. It does
**not** open network connections, choose credentials, retry requests, manage
models, or render application UI. Its prepared operations expose exact HTTP
request facts and a matching response interpreter. This separation is
intentional: applications control their own policy and effects.

This guide describes the checked-in development package, **not an already
published Hackage release**. The first Hackage publication is deferred until
the independently developed `ollama-client` is ready.

## Choose a surface

| Module | Use it for | Responsibility left to you |
| --- | --- | --- |
| `Ollama.Native.Contracts` | Validated model/input types, typed replies and protocol errors | Whether a model or operation suits the chosen server |
| `Ollama.Native.Operations` | Prepared single, stream and blob-upload requests plus matching response rules | HTTP, identity, authorization, body limits and cancellation |
| `Ollama.Native.Framing` | Bounded incremental NDJSON record splitting | Stream completion policy and deciding whether to read more |
| `Ollama.Chat`, `Ollama.Generate` and other legacy `Ollama.*` modules | Compatibility with the original exact-byte protocol encoders and decoders | Using their older lower-level interfaces correctly |

For a new integration, **prefer the three `Ollama.Native.*` modules**. Older
modules remain available for source compatibility and deliberately preserve
their historical codec behavior. In particular, do not assume every legacy
decoder enforces the same response rules as a prepared native operation.

The public `Ollama.Native.Contracts` facade re-exports relevant types from
legacy and internal modules. The existing detailed [prepared-operation
guide](prepared-operations.md) records the route and error decisions. The
[coverage profile](native-coverage.md) identifies precisely which behaviors
were verified against the pinned server source, and where hosting/model
capabilities remain conditional.

## Prepare a request without executing it

The following example is illustrative **pure code**. It constructs a valid
Chat input and reads an origin-relative request. It does not issue HTTP or
send an API key.

```haskell
{-# LANGUAGE OverloadedStrings #-}

module QuickstartCheck (prepareHello) where

import Data.ByteString (ByteString)
import Ollama.Native.Contracts
  ( Destination (ConfiguredServer), RequestIdentity, chatInput
  , defaultChatOptions, mkModel, userMessage
  )
import Ollama.Native.Operations
  ( BodyBytes, prepareChat, requestContentType, requestDestination
  , requestIdentity, requestMethod, requestPath, requestQuery, singleRequest
  )

prepareHello
  :: Maybe (ByteString, ByteString, ByteString, Maybe ByteString,
            Destination, RequestIdentity, BodyBytes)
prepareHello = do
  model <- mkModel "fixture"
  let input = chatInput model [userMessage "Hello"] defaultChatOptions
      (headFields, body) = singleRequest (prepareChat ConfiguredServer input)
  pure ( requestMethod headFields, requestPath headFields
       , requestQuery headFields, requestContentType headFields
       , requestDestination headFields, requestIdentity headFields, body)
```

`mkModel` returns `Nothing` for invalid model names, hence `prepareHello` is
a `Maybe` result. This is not a network-aware readiness check. The result
contains method, path, encoded query (without `?`), content type,
destination and identity metadata, and either an absent body or exact
prepared JSON bytes.

An executor must send those bytes **unchanged**. It must not infer a base URL
from the path, silently switch from local to cloud, or attach a credential
merely because one is configured somewhere in the application.

## Interpret the matching single response

For a prepared single operation, first select a rule with the **actual**
received HTTP status:

```haskell
case singleResponse prepared actualStatus of
  Left unexpected -> -- this operation rejects the status
    ...
  Right bodyRule ->
    case interpretBody bodyRule receivedBody of
      Left protocolFailure -> ...
      Right value -> ...
```

These are separate failure stages. `UnexpectedStatus` says a status is
unsupported by that particular operation; `ProtocolError` says a selected
body rule rejected the bytes or the provider's in-band response. Neither
represents a network failure. The eventual effectful client must expose
transport, timeouts, cancellation and authorization failures separately.

The three possible selected body rules are:

- `RequiredBody`: truly empty input is `MissingBody`.
- `OptionalBody`: truly empty input selects a known empty value.
- `RequireEmpty`: any bytes, **including JSON whitespace**, are `UnexpectedBody`.

An accepted HTTP status is not enough to prove a valid provider response:
run `interpretBody` and retain its typed result or failure. Do not silently
treat an incomplete single response as a completed one.

## Consume a stream incrementally

A stream consists of a prepared request, a status-dependent decoder, and an
independent bounded NDJSON framer. `frameNext` returns either `NeedInput`
or a single `Frame recordBytes remainingBytes`, preserving untouched bytes.
A frame excludes LF; an immediately preceding CR remains in the frame.

```haskell
import Ollama.Native.Framing
  ( FrameStep (..), frameNext, positiveByteCount, startFraming )
import Ollama.Native.Operations
  ( Record (..), prepareChatStream, streamRequest, streamResponse )

-- The application picks a positive maximum number of bytes per record.
-- Feed received chunks into the framer; do not assume reads align with lines.
```

Only **after** accepting the response status with `streamResponse` should
you decode each nonblank record. A decoded `Progress` is not completion.
A decoded `Terminal` may include the final text delta: deliver it **exactly
once**, then stop immediately without interpreting or requesting subsequent
records. Trailing bytes after a valid terminal record do not revoke success.
Skip permitted blank NDJSON records before decoding.

At EOF, `finishFraming` yields at most one buffered unterminated record.
It does **not** prove provider completion. An EOF following progress without
a terminal record is an **application-level premature EOF**, not success.
The library intentionally does not invent an `IO`-level cancellation or
premature-EOF exception type.

Use callbacks or another incremental consumer to avoid storing entire
streams. Whatever adapter is chosen must specify callback exceptions,
backpressure, early stop, byte/record/body limits and resource cleanup.
The future `ollama-client` is intended to provide that adapter, not duplicate
the pure protocol interpreter.

The shipped [offline executable example](../examples/Offline.hs) covers
status selection, exact Chat request bytes, stream splitting, the final
delta, premature EOF, and a synthetic single response. Run it without a
server or credentials.

## Distinguish destinations from identity

`requestDestination` yields `ConfiguredServer` or `OllamaCloud`.
`requestIdentity` returns one of four **requirements**, not a credential:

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
to the calling application or future effectful client.

## Model lifecycle and uploads

Prepared operations cover catalog discovery, model details, running models,
version and readiness, create/pull/push/copy/delete, embeddings, System One,
account data and certain web routes. **Not every route is portable.** Some
require a configured server, while others permit either destination. The
prepared request's destination and identity are authoritative for execution.

`prepareBlobUpload` yields a `PreparedUpload` describing the request and a
validated digest; **it does not read or upload the blob**. The executor must
read a caller-authorized source, verify the expected digest/length as needed,
stream the octets with resource limits and apply the actual upload response
rule. It must not mistake the digest for an already transmitted body.

Avoid retries after uncertain dispatch or after any streamed output unless
a specific operation and policy prove replay safe. No retry policy is encoded
in `ollama-api`.

## Errors and guarantees

- Input smart constructors report `Maybe` or `Either InputError` before any
  request can be sent. A validated input is not proof of server capability.
- The prepared interpreter preserves protocol errors, error precedence and
  exact numeric/JSON spellings where its contract requires them. It does not
  automatically sanitize every provider error; applications must apply
  context-appropriate redaction.
- Inference completion and terminal metrics have stricter checked semantics
  than some of the older codec modules. Use the same prepared value for both
  request bytes and decoder; do not match an unrelated decoder to a request.
- Client-side timeouts, unsupported HTTP statuses, midstream disconnects
  and partial effects need distinct error handling. Successful parsing does
  not imply authorization, provider truth or a correct model-generated answer.
- The verified GHC matrix is documented in the
  [repository README](../README.md); it is evidence for particular locked
  dependency plans, **not a promise that every lower-bound combination was
  tested**, nor a claim of Windows/macOS CI coverage.

## Where the future `ollama-client` fits

The proposed effectful library will execute `PreparedSingle`,
`PreparedStream` and eventually `PreparedUpload` with a managed HTTP/TLS
client, typed transport errors and ordered callback streaming. It should
reuse the exact request/response semantics above, not create another wire
codec. It may add opt-in structured-output helpers, but it should not
silently choose a model, retry an uncertain paid request, maintain an agent
loop, approve charges or own the application UI.

These are design goals, **not exported functions** in this package.
See the `ollama-client` design review before depending on an API shape.
