# Requirements

## Integrated contract

The API library prepares native Ollama requests and interprets responses
without performing transport or reading credentials. The [coverage
inventory](native-coverage.md) maps server operations to the
library's contracts. The [native protocol decisions](native-protocol-decisions.md)
record wire-level rationale and upstream evidence. The [architecture section](architecture/README.md)
records design and compatibility rationale. See the [release state](../../.agents/memory/current-state.md)
for the integrated revisions and their verification records.

## Planned follow-ups

The paired release scope in [API #25](https://github.com/black-belt-badger/ollama-api/issues/25)
requires the reviewed Client M1–M3 library and its installed examples.
The [Client design review](https://github.com/black-belt-badger/ollama-client/issues/8)
explicitly separates type-derived schemas and defines the initial execution
surface. The issues below track work beyond that reviewed implementation.
For issues without an explicit scheduling decision, their place after
the first release is provisional and should be confirmed in #25.

| Requirement | Owning issue | Scope or deferral evidence |
| --- | --- | --- |
| Derive a schema from a Haskell type and decode the result | [Client #23](https://github.com/black-belt-badger/ollama-client/issues/23) | Design review separates this feature. First-release timing is open. |
| Run a bounded multi-turn tool loop | [Client #24](https://github.com/black-belt-badger/ollama-client/issues/24) | #25 leaves application-owned agent loops outside its release gate. |
| Provide a scripted client for application tests | [Client #25](https://github.com/black-belt-badger/ollama-client/issues/25) | Follow-up issue. Release timing is open. |
| Teach model lifecycle and VRAM inspection | [Client #26](https://github.com/black-belt-badger/ollama-client/issues/26) | Follow-up recipe for existing operations. Release timing is open. |
| Evaluate optional conversation storage | [Client #27](https://github.com/black-belt-badger/ollama-client/issues/27) | Follow-up evaluation. Release timing is open. |
| Evaluate stream accumulation and a Conduit adapter | [Client #28](https://github.com/black-belt-badger/ollama-client/issues/28) | Initial client uses callbacks. Adapter scope and release timing are open. |
| Evaluate environment setup and runtime diagnostics | [Client #29](https://github.com/black-belt-badger/ollama-client/issues/29) | The design excludes implicit environment-key lookup from the initial surface. Timing of the broader follow-up is open. |
| Evaluate a runtime JSON Schema builder | [Client #30](https://github.com/black-belt-badger/ollama-client/issues/30) | Follow-up evaluation. Release timing is open. |

An MCP adapter has no confirmed public owning issue or release decision
here. The tool-loop issue covers registered Haskell handlers. Confirm the
adapter's ownership and scope before scheduling it.
