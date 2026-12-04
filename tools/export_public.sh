#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-only
# Export the public state (decision docs/decisions/2026-12-04-public-release.md):
# tree of a commit (default main) without the internal paths, as a new commit on
# the local branch `public`. The first export has no parent (fresh state without
# history), every further one hangs on the previous export.
#
#   tools/export_public.sh [<ref>] [<commit message>]   (default: main, "fireface-uc-linux <date>")
#
# Works only with Git objects (own index in a temp file): checkout and main stay
# as they are. Does not push — the maintainer publishes `public`
# (`git push <github> public:main`).
#
# README.md: the block between the lines `<!-- internal:start -->` and
# `<!-- internal:end -->` is removed in the export.
#
# Aborts if the exported tree still contains an excluded path, the internal
# marker, an absolute path into the own home ($HOME/) or a string from the deny
# list tools/export_public.deny (one string per line, case-insensitive; the list
# itself is not in the export). Without a change to the tree compared to the
# last export, no commit is created.
set -euo pipefail

# Internal, never in the public state
EXCLUDE=(
    todos                           # agent logs, session IDs, private paths
    AGENTS.md                       # internal working rules of the agents
    systemd                         # services of the maintainer's machine
    tools/export_public.deny        # deny list of this script
)
MARK_START='<!-- internal:start -->'
MARK_END='<!-- internal:end -->'

ref="${1:-main}"
message="${2:-fireface-uc-linux $(date +%F)}"
repo="$(cd "$(dirname "$0")/.." && pwd)"
cd "$repo"
commit="$(git rev-parse --verify "$ref^{commit}")"

index="$(mktemp)"
trap 'rm -f "$index"' EXIT
export GIT_INDEX_FILE="$index"
git read-tree "$commit"
git rm -r -q -f --cached --ignore-unmatch -- "${EXCLUDE[@]}"
if git cat-file -e "$commit:README.md" 2>/dev/null; then
    readme="$(git show "$commit:README.md")"
    if [ "$(grep -c -x -F "$MARK_START" <<<"$readme")" != "$(grep -c -x -F "$MARK_END" <<<"$readme")" ]; then
        echo "export_public: README.md: every $MARK_START needs its own $MARK_END line" >&2
        exit 1
    fi
    blob="$(git show "$commit:README.md" | sed "\#^$MARK_START\$#,\#^$MARK_END\$#d" | git hash-object -w --stdin)"
    git update-index --cacheinfo "100644,$blob,README.md"
fi
tree="$(git write-tree)"
unset GIT_INDEX_FILE

fail=0
for p in "${EXCLUDE[@]}"; do
    if git cat-file -e "$tree:$p" 2>/dev/null; then
        echo "export_public: $p is still in the tree" >&2
        fail=1
    fi
done
if git grep -q -F -e "$MARK_START" -e "$MARK_END" "$tree" -- README.md 2>/dev/null; then
    echo "export_public: internal marker left in README.md (start/end lines must match exactly)" >&2
    fail=1
fi
if hits="$(git grep -I -l -F "$HOME/" "$tree" -- . 2>/dev/null)"; then
    echo "export_public: absolute paths into the home ($HOME/) in:" >&2
    echo "${hits//$tree:/  }" >&2
    fail=1
fi
deny="$repo/tools/export_public.deny"
if [ -f "$deny" ] && hits="$(git grep -I -n -i -F -f "$deny" "$tree" -- . 2>/dev/null)"; then
    echo "export_public: internal strings (deny list tools/export_public.deny) in:" >&2
    echo "${hits//$tree:/  }" >&2
    echo "export_public: rewrite the text or add the file to EXCLUDE" >&2
    fail=1
fi
[ "$fail" = 0 ] || exit 1

parent=()
last=""
if last="$(git rev-parse -q --verify refs/heads/public)"; then
    if [ "$(git rev-parse "$last^{tree}")" = "$tree" ]; then
        echo "export_public: public ($(git rev-parse --short "$last")) already has this state"
        exit 0
    fi
    parent=(-p "$last")
fi

new="$(git commit-tree "$tree" "${parent[@]}" -m "$message")"
git update-ref -m "export_public: $ref" refs/heads/public "$new" ${last:+"$last"}
echo "export_public: public = $(git rev-parse --short "$new") ($message, from $ref $(git rev-parse --short "$commit"))"
