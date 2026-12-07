# Security policy

`ollama-api` is a pure protocol description and decoder library. It does not
send requests, own tokens, connect to Ollama or execute tool calls. Bugs in
untrusted-input parsing, response validation, byte/size handling or request
metadata can nevertheless have security consequences for applications.

Please **do not publish credentials, production user data, private provider
responses or exploitable details in a public GitHub issue**. Report a suspected
vulnerability privately to [Marek Dudek](mailto:marek.dudek@gmail.com)
or use GitHub's private vulnerability reporting if enabled on the
repository. Include the affected operation, version or commit, observed
behavior and a minimal offline reproducer when available.

We will acknowledge reports and evaluate impact before public disclosure.

[ollama-client](https://github.com/black-belt-badger/ollama-client) owns
managed HTTP transport, including TLS, request limits and credential
routing. Applications decide which server and model to trust and whether
to authorize potentially paid requests.

For Cabal projects using Aeson with `text-iso8601`, require
`text-iso8601 >= 0.1.1.2` in the project constraints. The checked Stack plan
already uses the patched parser. [HSEC-2026-0007](https://haskell.github.io/security-advisories/advisory/HSEC-2026-0007.html)
