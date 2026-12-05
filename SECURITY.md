# Security policy

`ollama-api` is a pure protocol description and decoder library. It does not
send requests, own tokens, connect to Ollama or execute tool calls. Bugs in
untrusted-input parsing, response validation, byte/size handling or request
metadata can nevertheless have security consequences for applications.

Please **do not publish credentials, production user data, private provider
responses or exploitable details in a public GitHub issue**. Report a suspected
vulnerability privately to the maintainer using the contact listed in
`package.yaml` (currently Marek Dudek), or GitHub private vulnerability
reporting if it is enabled for this repository. A minimal synthetic fixture,
affected API, expected/observed behavior and affected revisions help.

We will acknowledge reports and evaluate impact before public disclosure.
No guaranteed response SLA, security-support lifetime or CVE assignment is
currently promised. The first Hackage release has not yet been authorized.

Applications and the separately planned `ollama-client` remain responsible
for TLS, redirects, credential isolation and redaction, request budgets,
cancellation, model suitability and permission to send potentially paid
requests. Do not mistake successful protocol decoding for a trusted result.
