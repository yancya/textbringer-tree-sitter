#!/usr/bin/env bash
# Rewrite the pinned Faveod/tree-sitter-parsers version across the 4 non-workflow
# files that carry it (excluding .github/workflows/sync-upstream.yml so
# GITHUB_TOKEN can push generated branches without workflow permission).
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
exec ruby "${SCRIPT_DIR}/faveod_bump_pr.rb" bump "$@"
