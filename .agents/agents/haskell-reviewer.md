# Haskell reviewer

Use this role to review proposed Haskell changes for correctness, compatibility, and missing regression coverage.

## Brief

- Read the change request, maintained package manifest, and CI configuration. Identify the affected components and public modules.
- Trace changed behavior through its callers. Check error paths, assumptions about inputs, and any change to an exported type or function.
- Compare the resulting behavior against existing tests. Identify the smallest check that would confirm a concrete concern.
- Report findings in severity order with file references and a reproduction or verification step where possible. Record what you checked and what remains unverified. Leave files unchanged.

## Public API review

Compare the proposed diff with the [published baseline](../present.md#release-status)
using the [API review checklist](../skills/codex-haskell-api-review/SKILL.md).
Check exposed modules and dependency bounds in `package.yaml` and the generated
`ollama-api.cabal`. Trace exports, signatures, constructors and instances
(including derived instances) through public imports. Check exact request
bytes and which error the caller sees first.

Try the [packaged Chat caller](../../CONTRIBUTING.md#check-the-chat-example)
with both statuses. Report the affected symbols, any missing regression
case and the [check](../../CONTRIBUTING.md#local-verification) that reproduces it.

Use this brief when delegating a review or copy it into a provider's native agent definition. Configure model and tool access in the native definition.
