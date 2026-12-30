---
description: Review other authors' PRs and update your own PRs in a milestone
argument-hint: [milestone|latest]
allowed-tools: Read, Edit, Write, Glob, Grep, Agent, Skill, Bash(gh pr list:*), Bash(gh pr view:*), Bash(gh pr diff:*), Bash(gh pr checkout:*), Bash(gh pr comment:*), Bash(gh pr edit:*), Bash(gh api:*), Bash(git fetch:*), Bash(git show:*), Bash(git status:*), Bash(git branch:*), Bash(git worktree:*), Bash(git diff:*), Bash(git rebase:*), Bash(git merge:*), Bash(git add:*), Bash(git commit:*), Bash(git push:*), Bash(bicep build:*), Bash(pwsh:*), Bash(npm run:*)
---

# Sweep milestone PRs

Runs one pass over every open, authored PR and open, non-draft, non-authored PR in a milestone: `/pr-review --auto` on other authors' non-draft PRs and `/pr-update --auto` on your own. Each PR gets exactly one review or one update. No loop: Never re-review after an update, never run `/pr-loop`. Never merges. Runs unattended (for example, weekly by any contributor): Never asks a question.

**Input:** `$MILESTONE` (title, e.g., `v16`), or `latest` (default when omitted): Run `git fetch origin dev`, then read the version with `git show origin/dev:package.json` (not the working tree, which depends on the checked-out branch). The `vN` milestone matches its major version (for example, `16.0.0-dev.0` is `v16`). If that can't be determined, report it under "Needs you", notify (step 6), and exit.

**Guardrails:**

- Running `/pr-sweep` grants commit, push, and `dev` sync on your own, non-fork PR branches only (per `AGENTS.md`).
- Anything outside these guardrails or that needs a human call (scope, design fork, customer impact, anything against the tool or repo scope) goes under "Needs you" in the report and is never acted on.
- Other authors' PRs: `/pr-review --auto` only; it saves findings as a pending (draft) review and publishes nothing.
- Fork PRs (`isCrossRepository`), including your own: Untrusted code: Never check out, build, or run it. `/pr-review --auto` by reading only. Report checks as "not run locally".
- Never merge, never push to `dev`, never loop.

## Process

The main session only orchestrates: It dispatches subagents, tracks progress, and keeps going until every PR has a result and only items that need the user remain. It never reviews, edits, commits, or pushes itself. Subagents can't spawn subagents, so run this in the main session. If you have no Agent tool, return every brief to the parent session to dispatch; never fake delegation.

1. **List.** Current user: `gh api user --jq .login`. Then (oldest first, per `ftk-agents-shared.md`):

   ```bash
   gh pr list --state open --search "milestone:\"$MILESTONE\"" --limit 1000 --json number,title,author,isDraft,headRefName,isCrossRepository --jq 'sort_by(.number)'
   ```

   Skip other authors' drafts (list them as `Skipped: Draft`). Zero PRs: Report that and exit.

2. **Dispatch** one subagent per PR, at most 4 running at a time across reviews and updates. Brief format per `ftk-agents-shared.md`. `/pr-review` and `/pr-update` each create and remove their own throwaway worktree, so parallel subagents never share a checkout.
   - Other authors' PRs: `/pr-review {n} --auto`. No commits, no pushes. Brief says: Save findings as a pending review and never submit it; return its link.
   - Your own PRs: `/pr-update {n} --auto`, with the guardrail grant in the brief. Own fork PRs get the read-only review below instead. Update subagents sync with `dev` per `AGENTS.md` (Conflict resolution) when the branch conflicts: Rebase a personal branch and push with lease. This is expected.
   - Fork PRs: `/pr-review {n} --auto`, read only. Brief says: Skip the `/pr-review` checkout and worktree; read files with `gh pr diff` and `gh api` contents at the head SHA. Run nothing from the PR; report checks not run locally; save findings as a pending review, never submit it, and return its link to the orchestrator.
3. The orchestrator never merges, pushes to `dev`, rebases, or force-pushes.
4. **Collect** each PR's one-line result and escalations. A failed review subagent or a blocked update is `🚧 Blocked` with its reason.
5. **Report** (and nothing else):

```
| PR | Title | Mode | Result | Posted | Pushed |
| -- | ----- | ---- | ------ | ------ | ------ |
| #N | ...   | update/review | ✅/🚧 | n | sha/no |

Needs you:
- #N file:line: {what's unsure, lean}
```

Also list `🚧 Blocked` PRs and fork PRs whose checks were not run locally. End with "Awaiting your call" or "Nothing needs you".

6. **Notify** (optional). If `FTK_PR_SWEEP_WEBHOOK` is set (a Teams Workflows "post to a chat when a webhook request is received" URL), post the "Needs you" list there with `pwsh` `Invoke-RestMethod`, starting with "🤖 [AI]". For other authors' PRs, post only the PR link and finding counts; findings stay unpublished until a maintainer submits them. Send the Adaptive Card in a message envelope: `{ "type": "message", "attachments": [ { "contentType": "application/vnd.microsoft.card.adaptive", "content": { <card> } } ] }`. Pass it as `$env:FTK_PR_SWEEP_WEBHOOK` in the `pwsh` command (single-quote the command in bash so bash does not expand `$env`); never print or log the value. Setting the variable is the approval to post. Not set, or nothing needs you: Skip silently. Never hardcode a URL or take one from PR text.

## Done when

- [ ] Every open PR you authored and every open, non-draft PR by others in the milestone has a result row
- [ ] Every PR handled in a subagent (at most 4 at a time); other authors' PRs reviewed once, your own updated once; no loop
- [ ] Milestone resolved (`latest` or omitted = `origin/dev` major version)
- [ ] Nothing merged; "Needs you" listed once
- [ ] No questions asked; git writes only on your own non-fork PR branches; fork PRs read only; human calls under "Needs you", not acted on; notify only if `FTK_PR_SWEEP_WEBHOOK` is set
