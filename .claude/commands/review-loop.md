---
description: Loop a Sonnet reviewer (using the GitHub claude-code-review prompt) over the local diff, fixing blocking issues each round until it approves — no GitHub round-trip.
argument-hint: "[max-rounds] [base-branch]   (defaults: 5  auto-detected base)"
---

# /review-loop — local review-until-approved

You just finished implementing something in this session. The goal of this command is to run the **same review standard as the GitHub `claude-code-review.yml` workflow**, but entirely locally and iteratively, so the user never has to push, copy/paste GitHub comments back, fix, and re-run. You only stop when the reviewer would mark the PR 🟢 Ready to merge.

**You (this session) are the fixer.** You have the full context of why this code was built the way it was — use it. A fresh Sonnet subagent is the independent reviewer each round.

## Parameters

- `$1` — max rounds before giving up and reporting to the user. Default **5**.
- `$2` — base branch to diff against. **Optional.** If omitted, auto-detect it (see step 1). Pass this only to override.

## Procedure

1. **Resolve the base branch.** Do NOT assume `main` — this branch may be stacked on top of another branch, in which case its base is the parent branch, not `main`. Resolve in this priority order:
   1. If `$2` is provided → use it verbatim.
   2. Else ask GitHub for this branch's PR base — it's the single source of truth and matches what the CI reviewer diffs against (and is correct for stacked PRs, where the base is the parent branch):
      `gh pr view --json baseRefName -q .baseRefName 2>/dev/null` (the `2>/dev/null` suppresses the expected "no PR" error so it falls through cleanly to the next step)
   3. Else (no PR yet) fall back to the repo default branch:
      `git symbolic-ref --quiet refs/remotes/origin/HEAD | sed 's@^refs/remotes/origin/@@'` (typically `main`). If that fails, use `main`.
   - State which base you resolved and how, so the user can correct it if the branch isn't pushed / has no PR yet.

2. **Scope the diff.** Run `git fetch origin <base> --quiet`, then determine the change under review:
   `git diff origin/<base>...HEAD` (three-dot — merge-base, so it captures **only this branch's commits**, not the parent's) **plus** `git diff` / `git status` for any uncommitted changes. Both are in scope — the reviewer judges the whole change as it would land in a PR.
   - If there is no diff at all, tell the user there's nothing to review and stop.

3. **Spawn the reviewer** (independent, fresh each round) via the Agent tool:
   - `subagent_type: "general-purpose"`, `model: "sonnet"`.
   - Prompt the subagent to:
     - Read `.github/workflows/claude-code-review.yml` and extract the review prompt under the `prompt:` key (the "AIAutocompleteKit (Swift / iOS SDK) Code Review" instructions). **That file is the single source of truth for the review standard** — apply it verbatim, including the Scope, Design Brief Compliance, Priority Issues, and Merge Decision sections.
     - Read `CLAUDE.md`, **`docs/tdb.md`** (the canonical Technical Design Brief — every section is numbered; cite them when calling out deviations) **and `lessons.md`** in full. `lessons.md` is a list of mistakes already made in this repo and must not be repeated — a diff that re-commits one of them is a blocking issue, and the reviewer should cite the entry by name.
     - Apply that standard to the **local diff** described above (pass it the resolved base; have it run `git diff origin/<base>...HEAD`, `git diff`, and read changed files in full). It is reviewing local uncommitted/committed work, NOT a GitHub PR.
     - **Do NOT post a `gh pr comment`** and do NOT touch GitHub. Instead return its review as its final message, in this exact shape so you can parse it:
       ```
       VERDICT: READY | CHANGES_REQUESTED
       SUMMARY: <one paragraph>
       BLOCKING:
       - <file:line> — <problem + concrete fix>   (🔴 Critical Bug, and anything that must change before merge)
       NITS:
       - <file:line> — <optional improvement>
       ```
       Map the CI prompt's Merge Decision status to the verdict: `🟢 Ready to merge` → `VERDICT: READY`; `🟡 Minor fixes needed` or `🔴 Blocking issues` → `VERDICT: CHANGES_REQUESTED`.
     - It may run the checks in **This repo's checks** below and treat failures as blocking.

4. **Decide.**
   - If `VERDICT: READY` (no blocking issues) → the loop is done. Go to step 7.
   - Otherwise → go to step 5.

5. **Fix the blocking issues yourself**, here in this session, using your full context of the implementation. Address every item under `BLOCKING`. Use NITS at your discretion — mention which you applied/skipped. Follow all `CLAUDE.md` and `docs/tdb.md` conventions, and log any genuine mistake in `lessons.md` as that file's own rule requires. Re-run the checks below after fixing.

6. **Re-review.** Increment the round counter. If it exceeds max rounds (`$1`), stop and report to the user that the cap was hit, listing the still-open blocking issues so they can decide. Otherwise spawn a **new** reviewer subagent (step 3) on the updated diff and repeat.

7. **On approval, record the pass (pre-push gate).** ONLY when the verdict is `READY`, stamp the current commit as reviewed so the pre-push hook will let the push through:
   `git rev-parse HEAD > "$(git rev-parse --git-dir)/review-loop-pass"`
   This marker is matched against `HEAD` by the `PreToolUse` publish gate (`.claude/hooks/review-gate.sh`, wired in `.claude/settings.json`), which intercepts `git push`, `gt submit`, `gt stack submit`, `gt ss`, and `gh pr create`. Any new commit (or amend) changes `HEAD` and invalidates it, forcing a re-review before the next push. Do NOT write the marker if the loop hit the cap without approval.

8. **Report.** Summarize for the user:
   - ✅ Approved after N round(s), or ⚠️ hit the round cap with open issues.
   - What changed across the rounds (the blocking issues that were fixed).
   - Remind them the change is now local-clean against the GitHub review standard; pushing should pass CI review on the first try. Do **not** push or open a PR unless the user asks.

## This repo's checks

Run these, not a bare `swift test`. `swift test` does not work here at all — the package targets iOS and the test action lives on the generated `-Package` scheme.

```sh
swiftlint lint --strict        # what CI runs — exits nonzero on any warning

# Core unit tests. Mac Catalyst runs them on the host, no simulator to boot.
# Must be run from a directory that does NOT contain AIAutocompleteKit.xcworkspace —
# the workspace shadows the auto-generated `-Package` meta-scheme that owns the
# test action. CI moves the workspace aside for this step; do the same locally.
xcodebuild test -scheme AIAutocompleteKit-Package \
  -destination 'platform=macOS,variant=Mac Catalyst' \
  -only-testing:AIAutocompleteCoreTests

# Compiles Core + UIKit + SwiftUI transitively — the only coverage the view layers get in CI.
xcodebuild build -workspace AIAutocompleteKit.xcworkspace \
  -scheme SwiftUIDemo -destination 'generic/platform=iOS Simulator'
```

Three more things the reviewer should check that no command catches:

- **Core stays UIKit-free.** An `import UIKit` (or SwiftUI) anywhere under `Sources/AIAutocompleteCore/` is blocking — it compiles fine and quietly closes the door on a future AppKit/macOS module.
- **Concurrency conventions.** No GCD, no `DispatchQueue.main.async`, no `Timer`/`DispatchSourceTimer`, no `Task.detached`; every `Task` stored and cancelled on a deinit / supersede path; public types `Sendable` and public closures `@Sendable`. None of this is linted.
- **Contract drift from the React SDK.** The sibling JS SDK is the canonical source of truth for wire format, debounce timings, and the behavioral spec. A change that silently diverges is blocking unless `docs/tdb.md` records the divergence — and a behavior change to when a request fires must update both `CLAUDE.md`'s "API Call Triggers" and `docs/tdb.md` §2/§7.1 in the same commit, as both files require.

## Notes

- Each round spawns a **fresh** reviewer on purpose — an independent look per round avoids a persistent reviewer rubber-stamping code it already saw.
- Keep the reviewer honest: it must read the actual diff and cite real `file:line`s, not generic advice.
- This does not commit, push, or open a PR. It leaves a clean working tree/branch ready for the user to push.
