#!/bin/bash
# Checks release notes before publishing:
# - no "arrives automatically" style lines
# - the layout in docs/releasing.md: a summary, the standard sections in order, and one bullet per change
# - every issue/PR link resolves, and #numbers are full links (Sparkle needs them)
# - every @handle exists and links to its own profile
# With --pr N, also checks that the PR body uses no closing keywords.
#   scripts/check-notes.sh 1.6.0 [--pr 26]
set -euo pipefail
cd "$(dirname "$0")/.."
repo=stuible/disbar
version=${1:?usage: $0 <version> [--pr N]}
pr=${3:-}
[[ ${2:-} == --pr && -n $pr ]] || pr=
file=scripts/notes/$version.md
[[ -f $file ]] || { echo "No notes at $file" >&2; exit 1; }
fail=0
problem() { echo "✗ $*"; fail=1; }

if grep -niE 'automatic(ally)?[^.]*update|update[^.]*automatic|arrives automatically' "$file"; then
  problem "mentions the update arriving automatically"
fi
if ! python3 - "$file" <<'PY'
import re, sys
order = ["New", "Improved", "Fixed", "Known issues", "Thank you"]
found, wrong, bullets, summary = [], [], {}, False
for number, line in enumerate(open(sys.argv[1], encoding="utf-8").read().splitlines(), 1):
    def bad(why): wrong.append(f"  line {number}: {why}: {line.strip()[:70]}")
    if not line.strip(): continue
    if line.startswith("#"):
        name = line.removeprefix("## ")
        if name not in order: bad("not one of the standard sections")
        else: found.append(name)
        bullets[name] = 0
    elif re.match(r"\s*\d+[.)]\s|\s+[-*+]\s|\s*\||\s*!\[", line): bad("Sparkle can't show this list, table or image")
    elif not bullets: summary = True
    elif not line.startswith("- "): bad("only bullets go in a section")
    else:
        section = list(bullets)[-1]
        bullets[section] += 1
        if section == "Thank you":
            if not line.startswith("- [@"): bad("start with a linked handle")
        elif not line.startswith("- **"): bad("start with a short bold name")
if not summary: wrong.append("  no summary before the first section")
if "Thank you" not in found: wrong.append("  no Thank you section")
if found != [name for name in order if name in found]: wrong.append(f"  sections repeated or out of order: {', '.join(found)}")
wrong += [f"  {name} is empty" for name, count in bullets.items() if not count]
print("\n".join(wrong), end="\n" if wrong else "")
sys.exit(bool(wrong))
PY
then problem "layout doesn't follow docs/releasing.md"; fi

# Bare #123 not inside a Markdown link
if sed -E 's/\[#[0-9]+\]\([^)]*\)//g' "$file" | grep -nE '(^|[^/&])#[0-9]+'; then
  problem "issue numbers above aren't full links"
fi
for n in $(grep -oE "github\.com/$repo/(issues|pull)/[0-9]+" "$file" | grep -oE '[0-9]+$' | sort -un); do
  gh api "repos/$repo/issues/$n" --silent 2>/dev/null || problem "#$n doesn't exist"
done
# Link text must match its number
while IFS= read -r m; do
  t=$(sed -E 's/^\[#([0-9]+)\].*/\1/' <<<"$m"); u=$(grep -oE '[0-9]+\)$' <<<"$m" | tr -d ')')
  [[ $t == "$u" ]] || problem "link text #$t points to #$u"
done < <(grep -oE "\[#[0-9]+\]\(https://github\.com/$repo/(issues|pull)/[0-9]+\)" "$file")

for h in $(grep -oE '@[A-Za-z0-9-]+' "$file" | tr -d @ | sort -u); do
  gh api "users/$h" --silent 2>/dev/null || { problem "@$h isn't a GitHub user"; continue; }
  grep -qiE "\[@$h\]\(https://github\.com/$h\)" "$file" || problem "@$h isn't linked to https://github.com/$h"
done

if [[ -n $pr ]]; then
  if ! body=$(gh pr view "$pr" --repo "$repo" --json body --jq .body); then
    problem "couldn't read PR #$pr"
  elif grep -niE '\b(close[sd]?|fix(e[sd])?|resolve[sd]?)\b:? +(https://github\.com/[^ ]+/)?#?[0-9]+' <<<"$body"; then
    problem "PR #$pr body uses a closing keyword"
  fi
fi

[[ $fail -eq 0 ]] && echo "✓ $file looks good" || exit 1
