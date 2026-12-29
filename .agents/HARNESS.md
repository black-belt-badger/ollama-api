# Working agreement

Follow the [workflow from issue to main](workflow-v1.md) and use the
[contributor checks](../CONTRIBUTING.md#local-verification) for this package.

## Human decisions and agent reviews

Marek is the sole human maintainer participating in the Ollama API workflow.
He holds all human approval authority. There are currently no other human
contributors or delegated approvals.

Record Marek’s decision, scope and stopping point on the owning issue. Agents
can investigate, implement, test and prepare a handoff within that authority.
Return to Marek if the requirement, risk, scope or decision owner changes.
Starting or resuming parked work, merging, running hosted checks and publishing
each need his authorization. For releases, follow the package’s separate
candidate upload, publication and tagging decisions. If Marek requests a draft
PR, stop at the draft even when all checks pass.

Independent agent reviews provide technical evidence. Follow the
[Haskell reviewer brief](agents/haskell-reviewer.md). Where both contract
and failure reviews are required, use distinct reviewers on the same candidate
and dependency pins. In the PR, link the owning decision and record the base,
head, applicable pins, each reviewer’s identity, role, verdict, commands or
evidence, findings and remaining gaps. Recheck affected evidence when inputs
change. Record integration, push CI on the landed commit, downstream acceptance
and publication as each is verified.

When a human contributor joins, record their name and role here. Marek retains
approval authority until he expressly delegates it. Date that decision on the
owning issue, naming the person, projects, permitted decisions, limits and
decisions reserved to Marek. Link the decision here and record later changes
or withdrawals in both places.

## Requirements and project history

Read [present](present.md) before changing behavior. It holds the effective product,
compatibility, tooling and release requirements, known limitations and accepted
work awaiting delivery. Update it when any of those change.

Consult relevant [future requirements](../docs/developer/requirements/future.md)
when choosing a design. They describe the general direction and are outside the
current task scope. Flag conflicts and follow the accepted scope. Implementation
of future work requires separate authorization. The [scrapbook](../docs/developer/requirements/scrapbook.md)
is optional and agents may ignore it.

Move an idea into future when its beneficiary, intended change and observable
result are clear. Move a requirement into present when the maintainer accepts it.
Mark pending delivery explicitly.

Keep proposals and owner decisions on the issue. Record consequential
decisions and their reasons in [past](past.md) so contributors can follow
them offline. Date observations and identify the revision or artifact you
checked. Preserve earlier evidence when a later result supersedes it.
Use [sync-project-state](skills/sync-project-state/SKILL.md) to
[preview corrections](../CONTRIBUTING.md#reconcile-project-state).

At handoff, distinguish the owner decision, integration on main, behavior verified
at a revision and availability on a publication channel. Each answers a different
question. Record the outcome and update the affected present claims and
[user guidance](../docs/user/README.md). Keep detailed acceptance checks in the
ticket and hand off any open decisions.
