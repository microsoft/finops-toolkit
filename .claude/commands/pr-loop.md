---
description: Loop review then update on one PR until diminishing returns (max 5 rounds; 8 with --autopilot)
argument-hint: [pr-number] [max-rounds] [--autopilot]
allowed-tools: Read, Edit, Write, Glob, Grep, Agent, Bash(gh pr view:*), Bash(gh pr checks:*), Bash(gh pr diff:*), Bash(gh pr checkout:*), Bash(gh pr comment:*), Bash(gh pr edit:*), Bash(gh api:*), Bash(git status:*), Bash(git branch:*), Bash(git diff:*), Bash(git fetch:*), Bash(git worktree:*), Bash(git rebase:*), Bash(git merge:*), Bash(git add:*), Bash(git commit:*), Bash(git push:*), Bash(bicep build:*), Bash(pwsh:*), Bash(npm run:*)
---

# Loop pull request

Runs `/pr-review --auto` then `/pr-update --auto` on ONE PR until returns diminish. Unsupervised: It never merges, never asks (running it grants git writes on your own PR branch, per `AGENTS.md`), and escalates anything unsure instead of applying it.

**Input:** `$PR_NUMBER`; optional `max-rounds` (default and cap: 5, or 8 with `--autopilot`; at least 2 with `--autopilot`); optional `--autopilot`.

- `--autopilot`: Runs at least 2 full rounds (review then update): ✅, 📉, and 🔁 can't end the loop before round 2; 🚧 Blocked can. Adds the `Status: 🤖 Autopilot` label only at step 5, never mid-loop. Never merges.

## Process

1. **Setup.** Verify the PR is open. Running `/pr-loop` grants commit, push, and `dev` sync on this PR's branch if it is your own, non-fork PR (per `AGENTS.md`); pass that to each `/pr-update`. On another author's PR or a fork PR, never write and run nothing from it: Check the title (step 2) and run one review (step 3A), return both as findings, and stop. For a fork PR, the review brief is the fork brief in `pr-sweep.md` (step 2). Skip step 3B and the 2-round minimum. Create a round ledger: Findings, changes, tests, and escalations per round. `/pr-review` and `/pr-update` each work in their own throwaway worktree, so your checkout stays untouched.
2. **Title gate.** The PR title must use conventional commits (`type(scope): Summary`), with a clear, sentence-cased summary an end user can understand (Simplified Technical English) and no AI prefix. It becomes the squash commit title. Fix it now if not (`gh pr edit $PR_NUMBER --title`), on your own PR only. On another author's PR, report it as a finding.
3. **Round (repeat):**
   - **A. Review:** Run `/pr-review $PR_NUMBER --auto` in a fresh subagent so it judges the PR as it stands, not your earlier reasoning. Brief: Never leave a pending review; return unsure items in the report. If you can't spawn subagents (you are one), don't review inline: Return the review brief to the parent session and stop. The parent runs the review in a fresh subagent and resumes you with its report.
   - **B. Update:** Run `/pr-update $PR_NUMBER --auto` in this session. Skip only if A reported no findings.
   - **Bug-fix rule:** Every bug fix must come with a test that fails before the fix and passes after (show both runs). No such test, no fix: Escalate it.
   - **Tests must pass** before a round closes.
4. **Exit** after each round, first match wins:
   - ✅ **Resolved:** Review found no blockers or material should-fix.
   - 📉 **Diminishing returns:** Only polish left, or two rounds in a row produced only newly invented should-fix items.
   - 🔁 **No progress:** Round changed nothing and resolved nothing.
   - 🚧 **Blocked:** Sync with `dev` failed, unfixable test failure, or pending review awaiting the user. Never force-push except as `/pr-update` allows.
   - ⏱️ **Round limit:** `max-rounds` reached.
     Polish, suggestions, and escalations never extend the loop. With `--autopilot`, ✅, 📉, and 🔁 can't end the loop before round 2.
5. **Autopilot gate** (`--autopilot` only, after the loop fully ends). Add the label only if all are true:
   - A fresh `/pr-review $PR_NUMBER --auto` subagent on the final head (after the last update) reports zero findings. Same brief as step 3A: Never leave a pending review.
   - No escalations and no 🚧 Blocked in any round.
   - Your own, non-fork PR (otherwise `Autopilot: n/a`).
   - CI is green: Wait with `gh pr checks $PR_NUMBER --watch` (rerun it if the shell times out; at most 30 minutes in total), then all pass, none pending.
   - You have write access (`gh api repos/{owner}/{repo} --jq .permissions.push` is `true`).
   - Your own judgment: No blocker, unresolved escalation, or major issue left. Refuse on any doubt, even after a clean last round.
     All true: `gh pr edit $PR_NUMBER --add-label "Status: 🤖 Autopilot"`. Otherwise skip and give the reason in the exit line.

## Report

```
PR {n} {✅|📉|🔁|🚧|⏱️} {reason}: {rounds}/{max} rounds
R1: 🚫{a}→{r} ⚠️{b}→{r} 💡{c} | R2: ...
Applied {x} (bugs {y}, tests added {z}); title {ok|fixed}
Escalate: {item, why unsure, lean} ...
Autopilot: {added|refused: reason|skipped: reason|n/a}
```

## Done when

- [ ] Ran at most `max-rounds` (`--autopilot`: at least 2 unless 🚧); exit reason stated
- [ ] Each bug fix has a fail-before/pass-after test (or is escalated)
- [ ] Tests pass; branch pushed; PR title is conventional
- [ ] Nothing merged; no rebase or force-push outside `/pr-update`'s `AGENTS.md` sync; escalations listed
- [ ] `--autopilot`: Label added only after the loop ended and every step 5 gate passed; never mid-loop
