#!/usr/bin/env bash
# Pre-push / pre-submit review gate.
#
# Wired as a PreToolUse hook on the Bash tool in .claude/settings.json. It runs
# on every Bash tool call and self-filters: it gates ONLY commands that actually
# publish code / open a PR — i.e. a command segment that *starts with* one of:
#     git push | gt submit | gt stack submit | gt ss | gh pr create
# Merely mentioning those words (commit messages, echo, other git subcommands
# like `git rev-parse`) is ignored, so it never wrongly blocks an unrelated
# command. For a real publish it blocks unless /review-loop has approved the
# current HEAD by writing its SHA to <git-dir>/review-loop-pass.
#
# The repo checked is the one the *segment* targets — the payload's cwd, moved
# by a preceding `cd`, or overridden by `git -C` — not wherever the hook ran.
#
# Approval is bound to HEAD. A publish that pushes some other ref — `git push
# origin <branch>`, `HEAD~3:main`, or `gh pr create` against a branch already on
# the remote — is still checked against HEAD, so an approval for HEAD can wave
# it through. Reading the refspec a publish would really push is the fix if that
# ever bites; the gate raises the cost of an accidental unreviewed push, and an
# accidental push is the current branch.
#
# Exit 0 (no output) = allow. Emitting the deny JSON = block + tell the model to
# run /review-loop.

input=$(cat)
cmd=$(printf '%s' "$input" | jq -r '.tool_input.command // empty' 2>/dev/null)
[ -z "$cmd" ] && exit 0  # no command / jq missing — nothing to gate, fail open

cwd=$(printf '%s' "$input" | jq -r '.cwd // empty' 2>/dev/null)
dir=${cwd:-.}

while IFS= read -r seg; do
	# A `cd` retargets every segment after it.
	if [[ $seg =~ ^[[:space:]]*cd[[:space:]]+([^[:space:]]+) ]]; then
		next=${BASH_REMATCH[1]}
		[[ $next == /* ]] && dir=$next || dir=$dir/$next
		continue
	fi
	[[ $seg =~ ^[[:space:]]*(git[[:space:]]+(-C[[:space:]]+([^[:space:]]+)[[:space:]]+)?push|gt[[:space:]]+(submit|ss|stack[[:space:]]+submit)|gh[[:space:]]+pr[[:space:]]+create)([[:space:]]|$) ]] || continue

	target=${BASH_REMATCH[3]:-$dir}
	[[ $target == /* ]] || target=$dir/$target
	sha=$(git -C "$target" rev-parse HEAD 2>/dev/null)
	[ -z "$sha" ] && continue  # not a git repo / no commit — fail open

	marker="$(git -C "$target" rev-parse --absolute-git-dir 2>/dev/null)/review-loop-pass"
	[ "$(cat "$marker" 2>/dev/null)" = "$sha" ] && continue  # this exact commit was reviewed

	printf '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","permissionDecisionReason":"Pre-push gate: /review-loop has not passed for HEAD %s in %s. Run /review-loop; when it returns READY it records approval for this commit, then re-run the command."}}' "$sha" "$target"
	exit 0
done < <(printf '%s\n' "$cmd" | sed -E 's/[;&|]+/\n/g')
