#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-only
# Test of tools/export_public.sh in a throwaway repo (no device needed):
# first export without parent and without internal paths and README block;
# same state = no new commit; new state hangs on the previous export; a deny
# string or a $HOME/ path aborts, also in a nested file, but not in an
# excluded one.
#
#   tools/test_export_public.sh
set -euo pipefail

src="$(cd "$(dirname "$0")" && pwd)"
d="$(mktemp -d)"
trap 'rm -rf "$d"' EXIT
cd "$d"
git init -q -b main
git config user.email test@example.invalid
git config user.name test
mkdir -p tools todos systemd docs
cp "$src/export_public.sh" tools/
printf 'secretword\n' > tools/export_public.deny
printf '# Title\n\npublic text\n\n<!-- internal:start -->\n## Export\ninternal text\n<!-- internal:end -->\n\nmore public text\n' > README.md
printf 'log with secretword\n' > todos/a.md
printf 'unit with secretword\n' > systemd/machine.service
printf 'doc\n' > docs/a.md
git add -A && git commit -q -m one

ok=0
fail() { echo "FAIL: $*"; ok=1; }
export_() { bash tools/export_public.sh "$@" >"$d/out" 2>&1; }

# 1. first export, from a checkout whose HEAD differs from main in an excluded file
git checkout -q -b other && printf 'changed\n' > todos/a.md && git commit -q -am other
export_ || fail "first export aborted: $(cat "$d/out")"
git checkout -q main
files="$(git ls-tree -r --name-only public)"
[ "$(git rev-list --count public)" = 1 ] || fail "first export has a parent"
[ "$files" = "$(printf 'README.md\ndocs/a.md\ntools/export_public.sh')" ] || fail "wrong files: $files"
readme="$(git show public:README.md)"
case "$readme" in *internal*) fail "internal README block exported";; esac
case "$readme" in *"public text"*"more public text"*) ;; *) fail "public README text lost";; esac
[ "$(git show main:README.md | grep -c internal)" = 3 ] || fail "main README changed"

# 2. same state: no new commit
first="$(git rev-parse public)"
export_ || fail "second export aborted"
[ "$(git rev-parse public)" = "$first" ] || fail "new commit without change"

# 3. new state hangs on the previous export
printf 'doc 2\n' > docs/a.md && git commit -q -am two
export_ "main" "release 2" || fail "third export aborted"
[ "$(git rev-parse public~1)" = "$first" ] || fail "export does not hang on the previous one"
[ "$(git log -1 --format=%s public)" = "release 2" ] || fail "commit message not taken"
second="$(git rev-parse public)"

# 4. deny string in a nested exported file aborts with file and line
mkdir -p docs/sub && printf 'ok\nSecretWord here\n' > docs/sub/leak.md && git add -A && git commit -q -m leak
if export_; then fail "deny string did not abort"; fi
grep -q 'docs/sub/leak.md:2:' "$d/out" || fail "abort does not name file and line: $(cat "$d/out")"
grep -q 'todos/a.md\|systemd' "$d/out" && fail "excluded files reported"
[ "$(git rev-parse public)" = "$second" ] || fail "public moved despite abort"
git rm -q docs/sub/leak.md && git commit -q -m unleak

# 5. $HOME/ path aborts
printf 'see %s/x\n' "$HOME" > docs/home.md && git add -A && git commit -q -m home
if export_; then fail "\$HOME/ path did not abort"; fi
grep -q 'docs/home.md' "$d/out" || fail "abort does not name the file"
git rm -q docs/home.md && git commit -q -m unhome

# 6. unclosed or indented marker aborts
printf '<!-- internal:start -->\nopen block\n' >> README.md && git commit -q -am marker
if export_; then fail "unclosed marker did not abort"; fi
git checkout -q HEAD~1 -- README.md && printf ' <!-- internal:end -->\n' >> README.md && git commit -q -am indented
if export_; then fail "indented marker did not abort"; fi

[ "$ok" = 0 ] && echo "test_export_public: ok"
exit "$ok"
