# Recommendations for the public API

These decisions follow from the [offline quickstart](../manual/public-api-guide.md)
and [cookbook](../manual/cookbook.md).

| Recommendation | Disposition | Public API implications |
| --- | --- | --- |
| Start with the Native facades | The quickstart leads with Contracts and Operations and adds Framing for streaming. The module index distinguishes identical re-exports such as `mkModel` from direct imports for capabilities such as `blobPath`. | Existing import paths continue to support downstream callers. |
| Choose a named inventory projection | The cookbook compares the ordinary, native and discovery Tags recipes against shared offline fixtures. It gives each projection a concrete caller and lists its status and validation rules. | Each prepared operation carries its own result type and response rules. |
| Preserve typed failures when interpreting a buffered reply | The shipped quickstart defines a pure `interpretSingle` with `StatusRejected UnexpectedStatus` and `BodyRejected ProtocolError`. | The helper and type live in the examples. HTTP executors can select a body rule before collecting a bounded reply. |
| Prefer the sign-out route | The cookbook leads with `prepareSignout` and indexes the deprecated `prepareDisconnect` route for existing callers. The baseline already shipped both recipes and checked JSON `null` on success. | Both wire contracts retain their method, path and segment rules. |
| Use endpoint descriptors for shared route metadata | The cookbook compares the Chat and Generate descriptors. The baseline already exposed both descriptors and their legacy constants. | The original modules still export those constants for existing callers. |

The existing Chat and Generate recipes cover ordinary builders and explicit
native extensions. The shipped stream reader already demonstrates a pure
fold over Framing and a selected record decoder, and upload uses its
dedicated digest view. The library provides pure preparation, framing and
interpretation. Applications own transport, credentials, bounded reads,
cancellation and blob sources. Changes to exported helpers or builders
remain separate API decisions for maintainers.
