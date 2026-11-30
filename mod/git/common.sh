#!/usr/bin/env bash
# mod/git/common.sh — shared helpers for 57u44 `git` modules.

# _git_find_repos ROOT — prints, sorted and one per line, the paths of
# git repositories (directories containing a .git directory or file)
# under ROOT (default "."). Does not descend into .git directories.
_git_find_repos() {
    local root="${1:-.}" d
    while IFS= read -r -d '' d; do
        printf '%s\n' "$(dirname "$d")"
    done < <(find "$root" -name .git \( -type d -o -type f \) -prune -print0 2>/dev/null | LC_ALL=C sort -z)
}
