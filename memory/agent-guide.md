# Working on ollama-api

Start with the [contributor workflow](../CONTRIBUTING.md) and the [offline quickstart](../manual/public-api-guide.md). Keep the library pure and transport-independent. Use public imports and synthetic responses in examples. For observable protocol changes, add offline tests for accepted and rejected inputs and identify the upstream behavior being exercised.

Run `runghc ci/Verify.hs` before proposing a change. Preserve the frozen compatibility checks and the installed archive consumer.

Keep user instructions in `manual/`, requirements and architecture decisions in `design/`, and agent workflow guidance in `memory/`. Link to the owning document when another audience needs it. Keep runnable examples in `examples/` and the verification entry point in `ci/`.
