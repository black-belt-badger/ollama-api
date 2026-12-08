# Recommendations for the public API

These decisions follow from the [offline quickstart](../../user-manual/public-api-guide.md)
and [cookbook](../../user-manual/cookbook.md). Use those guides for the current
examples and commands.

| Recommendation | Disposition | Public API implications |
| --- | --- | --- |
| Start with the Native facades | The quickstart leads with Contracts and Operations and adds Framing for streaming. The module index distinguishes identical re-exports such as `mkModel` from direct imports for capabilities such as `blobPath`. | Existing import paths continue to support downstream callers. |
| Choose a named inventory projection | The [discovery recipes](../../user-manual/cookbook.md#discovery-projections) compare the ordinary, native and discovery Tags projections using a shared offline fixture. | Each prepared operation carries its own result type and response rules. |
| Preserve typed failures when interpreting a buffered reply | The shipped quickstart defines a pure `interpretSingle` with `StatusRejected UnexpectedStatus` and `BodyRejected ProtocolError`. | The helper and type live in the examples. HTTP executors can select a body rule before collecting a bounded reply. |
| Prefer the sign-out route | The cookbook leads with `prepareSignout` and indexes the deprecated `prepareDisconnect` route for existing callers. The baseline already shipped both recipes and checked JSON `null` on success. | Both wire contracts retain their method, path and segment rules. |
| Use endpoint descriptors for shared route metadata | The cookbook compares the Chat and Generate descriptors. The baseline already exposed both descriptors and their legacy constants. | The original modules still export those constants for existing callers. |

A caller can consume one stream event at a time by pairing Framing with a
selected record decoder, as shown in the [stream walkthrough](../../user-manual/public-api-guide.md#display-the-same-answer-a-piece-at-a-time).
The dedicated upload digest view likewise lets applications supply their
own blob source. Changes to exported helpers or builders remain separate
API decisions for maintainers.
