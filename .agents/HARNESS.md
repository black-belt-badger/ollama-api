# AI for software engineering

Humans and agents share a delivery agreement. Choose the tools, intermediate steps, and review methods appropriate to the task. The [shared setup](README.md) and the [Codex](../.codex/README.md), [Claude](../.claude/README.md), [Gemini](../.gemini/README.md), and [GitHub Copilot](../.github/copilot/README.md) guides describe available configuration.

## Contributor memory

The contributor-facing record takes inspiration from Event Sourcing and CQRS. Append meaningful decisions, verified outcomes, releases, corrections, and reversals to [events.md](memory/events.md). Identify the revision or release and point to evidence. Preserve past entries and append a correction when evidence changes. Derive [current-state.md](memory/current-state.md) from those events and update it when a capability changes. Routine edits can finish with the patch and its verification.

## Product documentation

The public documentation serves product readers. Contributor memory serves maintainers and agents. These are audience boundaries in an open-source repository.

[Requirements](../docs/requirements/README.md) capture high-level commitments, architecture decisions and their rationale, technical designs, GUI mockups, CLI contracts, and technology choices as applicable. Humans and agents may refine future proposals. Preserve accepted decisions at their revisions and record later decisions that supersede them. The present requirements summarize effective commitments, including any awaiting delivery.

The [user manual](../docs/user-manual/README.md) describes verified behavior for the application user or downstream library developer. Derive its behavioral claims from project memory and the implementation evidence it references. Identify the revision for checkout instructions or the release for published documentation. Release tags preserve earlier snapshots.

## Complete a ticket

Keep detailed acceptance criteria and unfinished work in the issue tracker or review thread. When handing work over, identify the revision, verified findings, and remaining question so another contributor can resume independently of a chat or provider.

Verify the change against its acceptance criteria. Record meaningful outcomes and update affected views in the same delivery. Distinguish acceptance, implementation on the main branch, and availability in a release. A maintainer can supply these updates when reviewing an outside contribution.

Use [sync-project-state](skills/sync-project-state/SKILL.md) to compare the ticket, board, and documentation at closeout. It previews discrepancies by default and can apply scoped updates on request.
