#!/bin/bash
# check-public.sh: fails if tracked files (text, pictures and their metadata) or the built app carry
# strings that must not be published. The list is Local/deny.txt, one string per line; the file
# itself is not in git. Run from the repository root before every push.
set -u
cd "$(git rev-parse --show-toplevel)" || exit 2
status=0
files=$(git ls-files --cached --others --exclude-standard | grep -v -E '^tools/check-public\.sh$')
if [ ! -f Local/deny.txt ]; then echo "note: no Local/deny.txt, personal strings not checked"; exit 0; fi
while IFS= read -r word; do
  [ -z "$word" ] && continue
  found=$(echo "$files" | tr '\n' '\0' | xargs -0 grep -a -l -F -- "$word" 2>/dev/null)
  if [ -n "$found" ]; then echo "personal string #$(grep -n -x -F -- "$word" Local/deny.txt | cut -d: -f1) found in:"; echo "$found" | sed 's/^/  /'; status=1; fi
  for bin in build/Thrum.app/Contents/MacOS/Thrum build/release/Thrum.app/Contents/MacOS/Thrum; do
    [ -f "$bin" ] || continue
    # The team ID is part of the code signature by design; check only the code and strings.
    if LC_ALL=C strings -a "$bin" | grep -q -F -- "$word" && ! codesign -dv "$bin" 2>&1 | grep -q -F -- "$word"; then
      echo "personal string #$(grep -n -x -F -- "$word" Local/deny.txt | cut -d: -f1) found in $bin"; status=1
    fi
  done
done < Local/deny.txt
big=$(echo "$files" | while read -r f; do [ -f "$f" ] && [ "$(stat -f %z "$f")" -gt 10000000 ] && echo "$f"; done)
if [ -n "$big" ]; then echo "files over 10 MB:"; echo "$big" | sed 's/^/  /'; status=1; fi
[ $status -eq 0 ] && echo "check-public: clean"
exit $status
