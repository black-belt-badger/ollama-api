# GitHub Copilot for the Haskell blueprint

Use this guide with the [shared agent setup](../../.agents/README.md) and [contributor harness](../../.agents/HARNESS.md). The examples use the root Hpack package and its Stack LTS 24.67 plan. The browser package has its own Hpack manifest and frozen Cabal plan. Review the [dependency inventory](../../docs/dependencies.md) before changing either plan.

## Repository index

IntelliJ means local Copilot Chat in IntelliJ IDEA. Cloud means the GitHub-hosted sandbox. Actions means a Copilot cloud-agent session running in a GitHub Actions job. GitHub lists the IntelliJ instructions, prompts, custom agents, and skills as preview features. [Customization cheat sheet](https://docs.github.com/en/copilot/reference/customization-cheat-sheet) · [JetBrains feature matrix](https://docs.github.com/en/copilot/reference/copilot-feature-matrix#features-by-jetbrains-version)

| Path | Client | Discovery and verification |
| --- | --- | --- |
| [Repository instructions](../copilot-instructions.md) | IntelliJ, CLI, Cloud, Actions | Copilot discovers `.github/copilot-instructions.md`. Check the response references in IntelliJ or check `/instructions` in CLI. The file directs readers to the shared instructions. |
| [Package instructions](../instructions/package-manifest.instructions.md) | IntelliJ Chat, CLI, Cloud, Actions | Copilot matches `applyTo` against the files in context. Try a root or nested `package.yaml` or `*.cabal`, then compare with a request about a Haskell source file. In CLI, `copilot instruction list --json` shows the parsed patterns. |
| [Dependency review prompt](../prompts/review-dependency-change.prompt.md) | IntelliJ | Find the prompt under **Chat → Settings → Customizations → Workspace**, then run `/review-dependency-change` in chat. |
| [Read-only package reviewer](../agents/haskell-package-reviewer.agent.md) | IntelliJ, CLI, Cloud, Actions | Select `haskell-package-reviewer` in the agent picker or via `/agent` in CLI. Check that the selected profile has read and search tools and review a manifest change. |
| [PR handoff skill](../skills/copilot-review-handoff/SKILL.md) and [example](../skills/copilot-review-handoff/references/example-handoff.md) | IntelliJ Agent mode, CLI, Cloud, Actions | Copilot discovers the skill by name and description. Ask for the skill explicitly and check that it uses the bundled example to draft the handoff. In CLI, `copilot skill list --json` shows the selected skill path. |
| [Session hook](../hooks/session-context.json) and [script](../hooks/session-context.sh) | CLI on macOS/Linux, Cloud, Actions | Copilot discovers the hook under `.github/hooks/`. Review the hook before trusting a local checkout. GitHub's cloud agent uses the default branch's hook config. Check one invocation per start event with the procedure below. |
| [Shared CLI settings](settings.json) and [local override template](settings.local.json.example) | CLI | `copilot config --repo respectGitignore` should report `true`. For a workstation that needs hooks disabled, copy the template to `settings.local.json` and restart. `git check-ignore .github/copilot/settings.local.json` should report the live path. |
| [Haskell LSP](../lsp.json) | CLI | The trusted CLI discovers `.github/lsp.json`. Use `/lsp list`, `/lsp test haskell`, and the [HLS check](#cli-hook-and-haskell-language-server). |
| [Repository MCP template](../mcp.json) | CLI | The empty map declares no additional servers. Use `/mcp show` or `copilot mcp list --json` and compare it with the [opt-in example](#mcp). |
| [Copilot setup workflow](../workflows/copilot-setup-steps.yml) | Actions | Copilot runs the `copilot-setup-steps` job from the default branch. Check the workflow on the PR, then check the [Actions-backed session](#github-cloud-environments) after merge. |

## Discovery and precedence

- **Instructions.** [AGENTS.md](../../AGENTS.md) points to the shared harness. Copilot CLI also discovers [CLAUDE.md](../../CLAUDE.md), [GEMINI.md](../../GEMINI.md), and scoped `.claude/rules/` files such as the [Haskell build rule](../../.claude/rules/haskell-build.md). CLI expands relative `@file` references in `copilot-instructions.md`, `AGENTS.md`, and `CLAUDE.md` and combines applicable instructions without a general precedence order. On GitHub.com, Chat prioritizes personal, repository, then organization instructions. Cloud work can also use path-scoped instructions and the nearest `AGENTS.md`. Copilot code review also supports `REVIEW.md`. [CLI instruction discovery](https://docs.github.com/en/copilot/how-tos/copilot-cli/customize-copilot/add-custom-instructions) · [Instruction support by client](https://docs.github.com/en/copilot/reference/custom-instructions-support) · [Instruction precedence](https://docs.github.com/en/copilot/concepts/prompting-and-context/custom-instructions)
- **Skills.** CLI resolves duplicate names in order beginning with `.github/skills/`, `.agents/skills/`, then `.claude/skills/`. Inherited repository skills, personal skills, installed plugins, and added skill directories can also participate. Legacy `.claude/commands/*.md` have lower priority than same-name skills. Compare the `name` fields in all three skill trees when adding a skill. The CLI list shows the winning copy and can hide a duplicate. [CLI skill locations and legacy commands](https://docs.github.com/en/copilot/reference/copilot-cli-reference/cli-command-reference#skill-locations) · [Cloud agent skills](https://docs.github.com/en/copilot/how-tos/copilot-on-github/customize-copilot/customize-cloud-agent/add-skills)
- **Hooks.** CLI can load hook entries from repository and personal `.json` files, plugin and policy sources, and inline `hooks` in Copilot settings and compatible `.claude/settings*.json` files. Entries for the same event from different sources can all run. The revision script has one registration in this checkout. [.codex/hooks.json](../../.codex/hooks.json) and [.gemini/settings.json](../../.gemini/settings.json) are their own clients' hook registrations. [Hook discovery and event reference](https://docs.github.com/en/copilot/reference/hooks-reference)
- **Settings.** Under normal CLI precedence, built-in defaults are followed by managed settings, user settings, shared repository settings, the local override, environment variables, and flags. Repository settings support a subset of keys with per-key merge rules. Managed restrictions still apply. CLI also reads compatible Claude settings such as plugin keys and hooks. [CLI settings and merge rules](https://docs.github.com/en/copilot/reference/copilot-cli-reference/cli-config-dir-reference#configuration-file-settings)
- **Agents and plugins.** Organizations can publish `agents/haskell-package-reviewer.agent.md` in their `.github` or `.github-private` repository. On GitHub, a repository agent wins a filename conflict with organization and enterprise agents. In CLI, an agent in `~/.copilot/agents/` wins a matching project agent ID derived from the filename. IntelliJ has a Personal scope in Customizations. The shared [Haskell reviewer brief](../../.agents/agents/haskell-reviewer.md) can be adapted into [provider-specific profiles](../../.agents/README.md). To distribute a bundle across projects, use a root `plugin.json` and the component paths supported by the selected plugin format, such as `skills/` and, for legacy plugins, `agents/`. A shared marketplace can use `.github/plugin/marketplace.json`. CLI also checks alternative legacy paths such as `.claude-plugin/` in its documented order. CLI and Copilot in the cloud read the repository's `enabledPlugins` and `extraKnownMarketplaces` settings. [Cloud custom agents](https://docs.github.com/en/copilot/how-tos/copilot-on-github/customize-copilot/customize-cloud-agent/create-custom-agents) · [Agent configuration and priority](https://docs.github.com/en/copilot/reference/custom-agents-configuration) · [Plugin packaging and precedence](https://docs.github.com/en/copilot/reference/copilot-cli-reference/cli-plugin-reference) · [Marketplace publishing](https://docs.github.com/en/copilot/how-tos/copilot-on-github/customize-copilot/create-and-share-plugin-marketplaces)
- **Other repository options.** `.github/allowed_models.txt` can set a CLI allowlist for built-in models with a required fallback. For code-backed customizations, experimental CLI extensions can live at `.github/extensions/<name>/extension.mjs` and require launch approval. `.vscode/mcp.json` is the VS Code workspace format and uses a `servers` map. [CLI model allowlist](https://docs.github.com/en/copilot/reference/copilot-cli-reference/cli-config-dir-reference#repository-level-models-allowlist-githuballowed_modelstxt) · [CLI extension paths](https://docs.github.com/en/copilot/tutorials/create-an-extension) · [MCP configuration paths](https://docs.github.com/en/copilot/how-tos/copilot-cli/customize-copilot/add-mcp-servers)

## IntelliJ walkthrough

Open the repository root in IntelliJ IDEA with the GitHub Copilot plugin enabled and signed in. Use plugin 1.5.64 or later for the skills preview and choose a local Copilot Chat session. The **Customizations** editor shows Workspace and Personal scopes for instructions, prompts, agents, and skills. [JetBrains custom instructions and prompts](https://docs.github.com/en/copilot/how-tos/copilot-in-your-ide/customize-copilot/configure-custom-instructions/add-repository-instructions-in-your-ide?tool=jetbrains) · [JetBrains custom agents](https://docs.github.com/en/copilot/how-tos/copilot-in-your-ide/use-copilot-agents/use-custom-agents?tool=jetbrains) · [JetBrains plugin versions](https://docs.github.com/en/copilot/reference/copilot-feature-matrix#features-by-jetbrains-version)

1. Run `/review-dependency-change` and submit “Move `servant` from the web-flagged executable dependencies to the library dependencies.” Look for the changed component and default build coverage in the response.
2. Select `haskell-package-reviewer` from the agent picker and submit the same proposal. Check the available tools and look for findings tied to the manifest and CI.
3. In Agent mode, ask “Use the `copilot-review-handoff` skill and its example to draft a handoff for that proposal. Treat all build checks as pending.” Look for the skill and reference in the session activity and verify that the draft records pending checks.

## CLI hook and Haskell Language Server

Install Git, Bash, GHC 9.10.3, Stack 3.11.1, and an HLS release with a binary for that exact GHC version. Put both `haskell-language-server-wrapper` and the matching HLS binary on `PATH`. The wrapper resolves the project's compiler through Stack. From the repository root, build the local library and executable so HLS can load the package database, and check the tools. [HLS installation](https://haskell-language-server.readthedocs.io/en/latest/installation.html) · [Copilot LSP setup](https://docs.github.com/en/copilot/how-tos/copilot-cli/set-up-copilot-cli/add-lsp-servers)

```bash
stack build
stack exec -- ghc --numeric-version
stack --version
haskell-language-server-wrapper --version
```

Open a fresh CLI session in the checkout. The hook reports the checked-out `HEAD` at each start or resume and leaves the checkout untouched. For a one-shot check with debug logs, choose an empty log directory and run:

```bash
copilot_log_dir=$(mktemp -d)
copilot --trust-folder --disable-builtin-mcps --log-level debug --log-dir "$copilot_log_dir" \
  -p 'Repeat the Git revision from session-start context. Do not use any tools.'
git rev-parse HEAD
rg -c '\[hook stdout\].*Git revision at session start is' "$copilot_log_dir"
```

The reply should match `git rev-parse HEAD`. Look for one matching hook output in the logs for that invocation. Review personal and plugin hook sources if there are extra executions.

In an interactive session, run `/lsp list` and `/lsp test haskell`, then ask for the definition of `run` referenced in [app/Main.hs](../../app/Main.hs). Check the LSP result for [src/Ollama API/CLI.hs](../../src/Ollama API/CLI.hs) or use `/lsp logs` to see HLS activity. To exercise diagnostics, build in a disposable checkout and append this intentional type error to `src/Ollama API/CLI.hs`.

```haskell
copilotDiagnosticProbe :: Int
copilotDiagnosticProbe = "not an Int"
```

Ask CLI to list document symbols with LSP on the modified file so the client opens it in HLS. Use `haskell-language-server-wrapper src/Ollama API/CLI.hs` to check directly for the expected `String` versus `Int` diagnostic. To inspect the protocol in that disposable checkout, temporarily wrap the configured command with a Bash pipeline that forwards stdout through `tee` to a trace file. Look for an error in the `textDocument/publishDiagnostics` notification for the modified file. Project LSP definitions override plugin and personal definitions with the same server name. [LSP discovery and operations](https://docs.github.com/en/copilot/concepts/customizations/lsp-servers)

Personal CLI settings live under `~/.copilot/` (or `$COPILOT_HOME`). Use `/settings` or `settings.json` for preferences, `copilot-instructions.md` and `instructions/` for personal instructions, and `lsp-config.json` for personal language servers. IntelliJ stores its personal instructions through the plugin settings. [CLI configuration directory](https://docs.github.com/en/copilot/reference/copilot-cli-reference/cli-config-dir-reference)

## MCP

CLI reads workspace `.mcp.json` and `.github/mcp.json` from the working directory up to the repository root. Closer definitions win name conflicts, and `.mcp.json` takes precedence over `.github/mcp.json` in the same directory. Workspace definitions take precedence over `~/.copilot/mcp-config.json`. The root [shared MCP file](../../.mcp.json) and [Copilot example](../mcp.json) both start with empty server maps. CLI can also supply built-in servers. [CLI MCP discovery](https://docs.github.com/en/copilot/how-tos/copilot-cli/customize-copilot/add-mcp-servers)

To opt in on one machine, merge this example into `~/.copilot/mcp-config.json` under `mcpServers`. Supply a GitHub token with read access to the intended repository via the shell environment, then launch Copilot. In `/mcp show`, look for `github-files`. Ask Copilot to read a public repository's `README.md` using its `get_file_contents` tool. Maintainers can place the same definition in the canonical workspace MCP file if they want a shared opt-in. [Remote GitHub MCP read-only configuration](https://github.com/github/github-mcp-server/blob/main/docs/remote-server.md#remote-mcp-toolsets)

```json
{
  "mcpServers": {
    "github-files": {
      "type": "http",
      "url": "https://api.githubcopilot.com/mcp/x/repos/readonly",
      "headers": {
        "Authorization": "Bearer ${COPILOT_GITHUB_READ_TOKEN}"
      },
      "tools": ["get_file_contents"]
    }
  }
}
```

- **IntelliJ.** In Agent mode, open **Configure your MCP server → Add MCP Tools**. The plugin opens its own `mcp.json` with a `servers` map. GitHub's walkthrough uses the remote GitHub server with OAuth. [IntelliJ MCP setup](https://docs.github.com/en/copilot/how-tos/copilot-in-your-ide/customize-copilot/extend-copilot-with-tools-and-context/set-up-the-github-mcp-server?tool=jetbrains)
- **Cloud and Actions.** A repository admin uses **Settings → Copilot → MCP servers**. This configuration also serves Copilot code review. Use the platform's `mcpServers` format with an explicit tool list and refer to credentials using `COPILOT_MCP_` Agents secrets. An agent profile can add its own `mcp-servers` configuration in supported clients. Cloud sandboxes also support configured connectors. [Repository MCP settings](https://docs.github.com/en/copilot/how-tos/copilot-on-github/customize-copilot/configure-mcp-servers) · [Agent-specific MCP support](https://docs.github.com/en/copilot/reference/custom-agents-configuration)

## GitHub cloud environments

- **Cloud sandbox.** Choose **Cloud** in the GitHub agent's Environment picker. GitHub provisions an isolated Linux environment. Use [personal cloud settings](https://github.com/copilot/customize) and, for example, put `.copilot/skills/<skill-name>/SKILL.md` in a selected dotfiles repository to bring a personal skill into that sandbox. Repository or organization admins manage firewall settings. Agents secrets are available, while Agents variables and the setup workflow require Actions. [Cloud sandboxes](https://docs.github.com/en/copilot/concepts/security-governance-and-network-settings/about-cloud-sandboxes) · [Dotfiles](https://docs.github.com/en/copilot/how-tos/copilot-on-github/customize-copilot/customize-cloud-agent/personalize-cloud-sessions) · [Firewall settings](https://docs.github.com/en/copilot/how-tos/copilot-on-github/customize-copilot/customize-the-firewall)
- **Actions-backed session.** Choose **Actions** in the picker. The job mirrors the [normal CI](../workflows/ci.yml) runner, pinned actions, GHC, and Stack. It installs the dependencies for the default build and test components, including the test runner. The existing CI workflow runs the tests. For a repo that needs a distinct code-review environment, GitHub also supports `.github/workflows/copilot-code-review.yml`. [GitHub session picker](https://docs.github.com/en/copilot/how-tos/use-copilot-agents/cloud-agent/use-cloud-agent-on-github) · [Actions setup reference](https://docs.github.com/en/copilot/how-tos/copilot-on-github/customize-copilot/customize-cloud-agent/customize-the-agent-environment)
- **Environment access.** Set repository or organization secrets and variables under **Settings → Secrets and variables → Agents**. A configured Linux runner or Codespace with the Copilot host is another option when a project needs its own environment. [Agents secrets and variables](https://docs.github.com/en/copilot/how-tos/copilot-on-github/customize-copilot/customize-cloud-agent/configure-secrets-and-variables) · [Custom environments](https://docs.github.com/en/copilot/how-tos/copilot-on-github/customize-copilot/customize-cloud-agent/create-a-custom-environment)

Check the workflow run on the PR. Once the workflow is on the default branch, start a Copilot session with **Environment → Actions**. Ask it to run `git rev-parse HEAD`, `ghc --numeric-version`, and `stack --version` without editing files. Capture the setup job's result and the agent's tool output in the issue or PR. Look for GHC 9.10.3 and Stack 3.11.1 and record the GitHub session link and tested revision. A workflow dispatch can check provisioning separately.

## Verification record

Headless checks used the issue #7 patch on base `4f71bd13ebf354290966ed8e82e3cf6d7b4f004b` (PR #8, which closed the dependency ticket). The customization paths and client support were compared with GitHub's documentation on 2026-12-07.

| Surface | Observed result |
| --- | --- |
| Local build | GHC 9.10.3, Stack 3.11.1 with Hpack 0.39.6. Dependency setup and `stack test --ghc-options=-Werror` passed, with 3 examples and 100 property cases. The built executable returned its usage with `--help`. |
| Copilot CLI 1.0.122 | The CLI found both manifest patterns and the project skills. The five skill names in `.github/skills/`, `.agents/skills/`, and `.claude/skills/` were unique. One trusted one-shot session produced exactly one hook output and reported the matching revision. The custom reviewer identified the effect on the executable flag and default build. The handoff skill read its example and marked all build checks pending. |
| Copilot CLI 1.0.122 with HLS 2.14.0.0 | The CLI listed symbols and resolved `run` to `src/Ollama API/CLI.hs`. In a disposable checkout, HLS published diagnostic `GHC-83865` for the intentional type error to the CLI over LSP and reported the same mismatch in its direct typecheck. The CLI's symbol and definition responses contained navigation results only. |
| IntelliJ IDEA | Pending a signed-in local Copilot Chat session. Run the prompt, reviewer, and skill walkthrough and record the IDE and plugin versions. |
| GitHub cloud sandbox | Pending a hosted sandbox session by a contributor with cloud-agent access. |
| GitHub Actions | The workflow passed actionlint 1.7.11, and its dependency setup command passed locally. The ordinary PR workflow run is pending delivery. The Actions-backed demonstration requires the setup file on the default branch and access to Copilot cloud agent. |
