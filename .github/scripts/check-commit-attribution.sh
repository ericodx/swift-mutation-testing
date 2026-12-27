#!/usr/bin/env bash
set -euo pipefail

range="${1:?usage: check-commit-attribution.sh <git-revision-range>}"

failures=0

while IFS= read -r commit; do
  message="$(git log -1 --format=%B "$commit")"
  identities="$(git log -1 --format='%an <%ae>%n%cn <%ce>' "$commit")"
  reasons=()

  if grep -iqE '^[[:space:]]*co-authored-by:' <<<"$message"; then
    reasons+=("a Co-Authored-By trailer")
  fi
  if grep -iqE 'noreply@anthropic\.com|generated with .*claude' <<<"$message"; then
    reasons+=("an AI attribution in the message")
  fi
  if grep -iqE 'noreply@anthropic\.com' <<<"$identities"; then
    reasons+=("an Anthropic author or committer")
  fi

  if [ "${#reasons[@]}" -gt 0 ]; then
    failures=$((failures + 1))
    joined="$(printf '%s, ' "${reasons[@]}")"
    echo "::error::$(git log -1 --format='%h %s' "$commit") has ${joined%, }"
  fi
done < <(git rev-list --no-merges "$range")

if [ "$failures" -gt 0 ]; then
  echo "$failures commit(s) carry a co-author or an AI attribution. Remove the trailer and push again, for example with"
  echo "  git rebase -i <base>   (reword each commit), or git filter-branch --msg-filter on the branch."
  exit 1
fi

echo "No co-author or AI attribution in $range."
