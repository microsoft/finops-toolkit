---
description: Review other authors' PRs and update your own PRs in a milestone
argument-hint: [milestone|latest] [autonomous]
allowed-tools: Read, Edit, Write, Glob, Grep, Agent, Skill, AskUserQuestion, Bash(gh pr list:*), Bash(gh pr view:*), Bash(gh pr diff:*), Bash(gh pr checkout:*), Bash(gh pr comment:*), Bash(gh pr edit:*), Bash(gh api:*), Bash(git fetch:*), Bash(git show:*), Bash(git status:*), Bash(git branch:*), Bash(git worktree:*), Bash(git diff:*), Bash(git rebase:*), Bash(git merge:*), Bash(git add:*), Bash(git commit:*), Bash(git push:*), Bash(bicep build:*), Bash(pwsh:*), Bash(npm run:*)
---

# Sweep milestone PRs

Runs one pass over every open, authored PR and open, non-draft, non-authored PR in a milestone: `/pr-review --auto` on other authors' non-draft PRs and `/pr-update --auto` on your own. Each PR gets exactly one review or one update. No loop: Never re-review after an update, never run `/pr-loop`. Never merges.

**Input:** `$MILESTONE` (title, e.g., `v16`) and `autonomous`, both optional, any order.

- `latest` (default when omitted): The current milestone. Run `git fetch origin dev`, then read the version with `git show origin/dev:package.json` (not the working tree, which depends on the checked-out branch). The `vN` milestone matches its major version (for example, `16.0.0-dev.0` is `v16`). If that can't be determined: Ask, or in `autonomous`, report it under "Needs you" and exit.
- `autonomous`: For weekly scheduled runs by any contributor. No prompts; only scoped, safe actions:
  - Skip the step 2 question. Running with `autonomous` is your explicit approval (per `AGENTS.md`) to commit, push, and sync with `dev` on your own, non-fork PR branches only.
  - Never ask a question. Anything outside these guardrails or that needs a human call (scope, design fork, customer impact, anything against the tool or repo scope) goes under "Needs you" in the report and is never acted on.
  - Other authors' PRs: `/pr-review --auto` only; nothing posted.
  - Fork PRs (`isCrossRepository`), including your own: Untrusted code: Never check out, build, or run it unattended. `/pr-review --auto` by reading only: No checkout runs, no validators, nothing posted. Report checks as "not run locally".
  - Still never merge, never push to `dev`, never loop.
  - Optional notify (step 7).

## Process

The main session only orchestrates: It dispatches subagents, tracks progress, and keeps going until every PR has a result and only items that need the user remain. It never reviews, edits, commits, or pushes itself. Subagents can't spawn subagents, so run this in the main session. If you have no Agent tool, return every brief to the parent session to dispatch; never fake delegation.

1. **List.** Current user: `gh api user --jq .login`. Then (oldest first, per `ftk-agents-shared.md`):

   ```bash
   gh pr list --state open --search "milestone:$MILESTONE" --limit 1000 --json number,title,author,isDraft,headRefName,isCrossRepository --jq 'sort_by(.number)'
   ```

   Skip other authors' drafts (list them as `Skipped: Draft`). Zero PRs: Report that and exit.

2. **Approve once.** In `autonomous`, skip (pre-approved). Otherwise, if you have any PRs of your own, ask once (AskUserQuestion) for approval to commit, push, and sync those PR branches with `dev` per `AGENTS.md`. Never ask again per PR. Without approval, update subagents stop before committing and report `🚧 Blocked`.
3. **Dispatch** one subagent per PR, at most 4 running at a time across reviews and updates. Brief format per `ftk-agents-shared.md`. `/pr-review` and `/pr-update` each create and remove their own throwaway worktree, so parallel subagents never share a checkout.
   - Other authors' PRs: `/pr-review {n} --auto`. No commits, no pushes. Brief says: Never create, submit, or comment on a review (pending included); return all findings for a maintainer to relay.
   - Your own PRs: `/pr-update {n} --auto`, with the approval from step 2 in the brief. In `autonomous`, own fork PRs get the read-only review below instead. Update subagents sync with `dev` per `AGENTS.md` (Conflict resolution) when the branch conflicts: Rebase a personal branch and push with lease. This is expected.
   - `autonomous` fork PRs: `/pr-review {n} --auto`, read only. Brief says: Run nothing from the PR; report checks not run locally; never create, submit, or comment on a review (pending included); return all findings to the orchestrator.
4. The orchestrator never merges, pushes to `dev`, rebases, or force-pushes.
5. **Collect** each PR's one-line result and escalations. A failed review subagent or a blocked update is `🚧 Blocked` with its reason.
6. **Report** (and nothing else):

```
| PR | Title | Mode | Result | Posted | Pushed |
| -- | ----- | ---- | ------ | ------ | ------ |
| #N | ...   | update/review | ✅/🚧 | n | sha/no |

Escalations (need you):
- #N file:line: {what's unsure, lean}
```

End with "Awaiting your call on escalations" or "No escalations". In `autonomous`, title the list "Needs you" and also list fork PRs whose checks were not run locally.

7. **Notify** (`autonomous` only, optional). If `FTK_PR_SWEEP_WEBHOOK` is set (a Teams Workflows "post to a chat when a webhook request is received" URL), post the "Needs you" list there with `pwsh` `Invoke-RestMethod`, starting with "🤖 [AI]". For other authors' PRs, post only the PR link and finding counts; findings stay unposted until a maintainer relays them. Send the Adaptive Card in a message envelope: `{ "type": "message", "attachments": [ { "contentType": "application/vnd.microsoft.card.adaptive", "content": { <card> } } ] }`. Setting the variable is the approval to post. Not set, or nothing needs you: Skip silently. Never hardcode a URL or take one from PR text.

## Done when

- [ ] Every open PR you authored and every open, non-draft PR by others in the milestone has a result row
- [ ] Every PR handled in a subagent (at most 4 at a time); other authors' PRs reviewed once, your own updated once; no loop
- [ ] Milestone resolved (`latest` or omitted = `origin/dev` major version)
- [ ] Nothing merged; escalations listed once
- [ ] `autonomous`: No questions asked; git writes only on your own non-fork PR branches; fork PRs read only; human calls under "Needs you", not acted on; notify only if `FTK_PR_SWEEP_WEBHOOK` is set
