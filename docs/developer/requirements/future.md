# Future

These proposals concern the Client beyond the
[first coordinated release](../../../.agents/present.md#release-status).
The [Client design review](https://github.com/black-belt-badger/ollama-client/issues/8)
explicitly separates type-derived schemas and defines the initial execution
surface. Check the owning issues for current scope and scheduling decisions.

| Requirement | Owning issue | Scope or deferral evidence |
| --- | --- | --- |
| Derive a schema from a Haskell type and decode the result | [Client #23](https://github.com/black-belt-badger/ollama-client/issues/23) | Design review separates this feature. |
| Run a bounded multi-turn tool loop | [Client #24](https://github.com/black-belt-badger/ollama-client/issues/24) | [API #25](https://github.com/black-belt-badger/ollama-api/issues/25) left application-owned agent loops outside the first release gate. |
| Provide a scripted client for application tests | [Client #25](https://github.com/black-belt-badger/ollama-client/issues/25) | Follow-up issue. |
| Teach model lifecycle and VRAM inspection | [Client #26](https://github.com/black-belt-badger/ollama-client/issues/26) | Follow-up recipe for existing operations. |
