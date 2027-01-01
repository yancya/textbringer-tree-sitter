#!/usr/bin/env bash
# Appends suggestions for the nodes listed in tmp/grammars/<lang>-new-nodes.txt
# to the node maps and opens a PR. Called from sync-upstream.yml.
#
# While a sync PR is open, new suggestions are added on top of its branch with
# a normal push, so commits made during review are never overwritten.
set -euo pipefail

PREFIX="auto/node-map-sync"
BASE_BRANCH="${BASE_BRANCH:-main}"
LABEL="$(date +%Y-%m-%d)"

if [[ "${DRY_RUN:-}" != true ]]; then
  branch="$(gh pr list --base "$BASE_BRANCH" --state open --limit 100 --json headRefName,isCrossRepository \
    --jq "[.[] | select(.isCrossRepository | not) | .headRefName | select(startswith(\"$PREFIX\"))][0] // \"\"")"
  existing="$branch"

  if [[ -n "$existing" ]]; then
    git fetch --depth 1 origin "$branch"
    git checkout -B "$branch" FETCH_HEAD
  else
    branch="${PREFIX}-${GITHUB_RUN_ID:-$(date +%s)}"
    git checkout -b "$branch"
  fi
fi

while IFS= read -r lang; do
  file="tmp/grammars/${lang}-new-nodes.txt"
  nodes=()
  while IFS= read -r node; do nodes+=("$node"); done < "$file"
  ruby scripts/append_node_map_suggestions.rb "$lang" "$LABEL" "${nodes[@]}"
done < tmp/grammars/changed.txt

if [[ "${DRY_RUN:-}" == true ]]; then
  git --no-pager diff -- lib/textbringer/tree_sitter/node_maps
  bundle exec rake test
  echo "Dry run: not pushing"
  exit 0
fi

git add lib/textbringer/tree_sitter/node_maps
if git diff --cached --quiet; then
  echo "Every new node is already mapped or suggested"
  exit 0
fi
git --no-pager diff --cached

bundle exec rake test

git config user.name "github-actions[bot]"
git config user.email "github-actions[bot]@users.noreply.github.com"
git commit -m "chore: Suggest node-map updates for new upstream node types (${LABEL})"
git push origin "HEAD:refs/heads/${branch}"

if [[ -z "$existing" ]]; then
  gh pr create --base "$BASE_BRANCH" --head "$branch" \
    --title "chore: New upstream node types (${LABEL})" \
    --body "New node types were found in the upstream grammars. Every suggestion is commented out: move the ones you want into a face, and leave the rest as comments so they are not suggested again. Check that the node exists in the parser version we ship, since upstream can be ahead of it. The tests ran before this branch was pushed."
fi
