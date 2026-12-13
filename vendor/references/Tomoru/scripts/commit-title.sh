#!/bin/sh
set -eu

if [ $# -eq 0 ] || [ "$1" = --help ]; then
    echo "Usage: scripts/commit-title.sh <title>..."
    echo "Each title must be a Conventional Commit in English: type(scope): summary,"
    echo "scope a package or directory (asr, ui/settings, engine/windows, site)."
    [ $# -eq 0 ] && exit 2
    exit 0
fi
types='feat|fix|docs|refactor|perf|test|build|ci|chore|style|revert'
status=0
for title in "$@"; do
    if ! printf '%s\n' "$title" | grep -Eq "^($types)(\([a-z0-9_./-]+(, ?[a-z0-9_./-]+)*\))?!?: [^ ].*[^.]$"; then
        echo "Not a Conventional Commit (type(scope): summary, no final period): $title" >&2
        status=1
    elif printf '%s\n' "$title" | LC_ALL=C grep -q '[^ -~]'; then
        echo "Write titles in English, ASCII only: $title" >&2
        status=1
    fi
done
exit $status
