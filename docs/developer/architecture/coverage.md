# Architecture coverage map

The [C4 component view](api-components.svg) groups the library by responsibility.
The [buffered and upload sequence](single-and-upload.svg) shows how the executor
uses the request-bound status and body rules. The [streaming sequence](streaming-chat.svg)
uses Chat to show the same framing and completion boundary used by Generate
and model lifecycle streams. The [release verification activity](release-verification.svg)
shows the contributor and CI path through the checkout and candidate archive.

## Prepared operations

The table inventories every public preparation function in
`Ollama.Native.Operations` by wire route. Here, configured server
means the executor's selected Ollama origin, which can itself proxy a cloud
model. Direct cloud means that the executor targets Ollama Cloud.
See the [server field inventory](ollama-server-compatibility.md#field-inventory-at-v04019)
for upstream evidence and model-specific behavior. The [offline cookbook](../../user/cookbook.md)
provides runnable examples of each preparation family.

| Capability and route | Public preparation functions | Destination and diagram path |
| --- | --- | --- |
| Chat, `POST /api/chat` | `prepareChat`, `prepareChatStream`, `prepareNativeChat`, `prepareNativeChatStream` | Standard builders support both destinations. Native controls are for the configured server. Buffered or streaming. |
| Text generation, `POST /api/generate` | `prepareGenerate`, `prepareGenerateStream`, `prepareNativeGenerate`, `prepareNativeGenerateStream` | Standard builders support both destinations. Native controls, template and continuation are for the configured server. Buffered or streaming. |
| Embeddings, `POST /api/embed` | `prepareEmbed`, `prepareEmbedWithRunner` | Portable text supports both destinations. Media, load-only input and runner selection are configured-server extensions. Buffered. |
| Legacy embeddings, `POST /api/embeddings` | `prepareLegacyEmbeddings` | Configured server. Buffered. |
| Decisions, `POST /v1/systemone` | `prepareSystemOne`, `prepareNativeSystemOne` | Standard builder supports both destinations. Native JSON inputs, runner and extended projection use the configured server. Buffered. |
| Readiness, `HEAD /`, `GET /`, `HEAD /api/version`, `HEAD /api/tags`, `GET /api/status`, `GET /api/version` | `prepareRootHead`, `prepareRoot`, `prepareVersionHead`, `prepareTagsHead`, `prepareStatus`, `prepareVersion` | Configured server. Buffered, with empty HEAD responses and a text response at the root GET. |
| Catalog, `GET /api/tags` | `prepareTags`, `prepareNativeTags`, `prepareTagsDiscovery` | Configured server or public direct-cloud catalog. Choose summary, native, or tolerant discovery projection. Buffered. |
| Model details, `POST /api/show` | `prepareShow`, `prepareShowDiscovery` | Configured server. Request selects the manifest mode and projection. Buffered. |
| Runtime inventory, `GET /api/ps` | `preparePS`, `prepareNativePS` | Configured server. Buffered. |
| Model creation, `POST /api/create` | `prepareCreate`, `prepareCreateStream` | Configured server. Checked Create configuration with buffered or streaming completion. |
| Model transfer, `POST /api/pull` and `POST /api/push` | `preparePull`, `preparePullStream`, `preparePush`, `preparePushStream` | Configured server. Buffered or streaming progress and completion. |
| Model copy and deletion, `POST /api/copy` and `DELETE /api/delete` | `prepareCopy`, `prepareDelete` | Configured server. Buffered, with optional copy status and empty deletion success. |
| Blob presence and upload, `HEAD` and `POST /api/blobs/:digest` | `prepareBlobHead`, `prepareBlobUpload` | Configured server. Buffered presence check or upload of executor-supplied bytes. |
| Account balances and usage, `GET /api/balance` and `GET /api/usage` | `prepareBalance`, `prepareUsage` | Signed-in configured server or direct-cloud bearer. Buffered. |
| Local identity and session, `POST /api/me`, `POST /api/signout`, `DELETE /api/user/keys/:encodedKey` | `prepareMe`, `prepareSignout`, `prepareDisconnect` | Signed-in configured server. Buffered, with redacted local failure handling. The DELETE route is deprecated. |
| Hosted web, `POST /api/web_search` and `POST /api/web_fetch` | `prepareWebSearch`, `prepareWebFetch` | Direct-cloud bearer. Buffered. |
| Configured-server web, `POST /api/experimental/web_search` and `POST /api/experimental/web_fetch` | `prepareWebSearchExperimental`, `prepareWebFetchExperimental` | Signed-in configured server. Buffered, with redacted local failure handling. |
| Recommendations, `GET /api/experimental/model-recommendations` | `prepareModelRecommendations` | Configured server. Buffered. |

## Public modules and implementation boundaries

Module names in this table are relative to `Ollama`. It includes all 19
exposed modules and the seven hidden implementation modules. The cookbook's
[public module index](../../user/cookbook.md#public-module-index) shows direct imports.

| C4 component | Modules and coverage |
| --- | --- |
| Typed contracts | `Native.Contracts` provides smart constructors, checked inputs, typed results and errors, and re-exports shared lower-level definitions. |
| Operations | `Native.Operations` provides single, stream and upload builders. Request heads expose method, path, query, content type, destination and identity. The same prepared value selects status and body rules. The module also exposes native error decoding and the opt-in configured-server Chat and Generate validation. |
| Framing | `Native.Framing` bounds one record at a time, preserves the chunk remainder and handles EOF. The selected prepared decoder interprets a complete record as progress, terminal evidence, or protocol failure. |
| Inference codecs | `Internal.NativeInference` handles prepared Chat and Generate. `Chat`, `Generate` and `Image` provide direct codecs. The pinned local Generate handler does not serve the legacy image-output contract. |
| Model inventory and lifecycle | `Internal.NativeModels` implements native Tags and PS projections, Show manifests and tolerant discovery. `Models`, `Native` and `Delete` supply direct catalog, running models, lifecycle, version and deletion codecs. |
| Embeddings and blobs | `Embed` supplies embedding endpoint metadata and direct codecs. `BlobDigest` validates canonical digests and supplies blob lookup and upload metadata. |
| Server and hosted services | `Account` and `Web` supply direct account and web codecs. `SystemOne` supplies the core decision codecs and `Internal.NativeDecision` implements extended System One encoding and decoding. Readiness, local sessions, web proxies and recommendations are prepared in `Native.Operations`. |
| Shared codecs and values | `Endpoint`, `GenerationFields`, `JSON`, `Model` and `Reply` provide endpoint metadata, common inference fields, checked JSON, validated model names, and typed projections with original reply bytes. |
| Shared wire checks | `Internal.CheckedJSON`, `Internal.ExactJSON`, `Internal.JSONEndpoint` and `Internal.Timestamp` implement shared wire validation and metadata. |
| Executor and Ollama origins | Applications supply their own executor or use `ollama-client`. The executor owns transport, credentials, file and upload sources, streaming callbacks and resource lifetime. |
| Release verification activity | `tools/verify-release` builds and runs the maintainer driver and package checker. The driver uses locked Stack plans, strict fixture suites and Cabal's source archive. It verifies documentation and Haddock, installed boundaries and dependencies, and the independent consumer. [Contributor workflow](../../../CONTRIBUTING.md#local-verification) |
