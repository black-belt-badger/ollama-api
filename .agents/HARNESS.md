# Working agreement

Follow the [workflow from issue to main](workflow-v1.md) and use the
[contributor checks](../CONTRIBUTING.md#local-verification) for this package.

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
