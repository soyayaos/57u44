#!/usr/bin/env bash
# mod/git/status-all.sh — 57u44 `git status-all`: summarizes branch,
# dirty state, and upstream ahead/behind counts for every git repo under DIR.

# git_status_all [DIR] — prints a status table for all git repos under DIR
# (default ".").
git_status_all() {
    local root="." repo branch dirty sync ahead behind width=4
    local -a repos=() rows=()

    if (( $# == 1 )) && [[ "$1" == "-h" || "$1" == "--help" ]]; then
        echo "usage: git status-all [dir]" >&2
        return 0
    elif (( $# == 1 )); then
        root="$1"
    elif (( $# > 1 )); then
        echo "usage: git status-all [dir]" >&2
        return 1
    fi

    if ! command -v git >/dev/null 2>&1; then
        echo "57u44: git not found" >&2
        return 1
    fi

    if [[ ! -d "$root" ]]; then
        echo "57u44: directory not found: $root" >&2
        return 1
    fi

    mapfile -t repos < <(_git_find_repos "$root")
    if (( ${#repos[@]} == 0 )); then
        echo "no git repositories found under $root"
        return 0
    fi

    for repo in "${repos[@]}"; do
        branch=$(git -C "$repo" symbolic-ref --short HEAD 2>/dev/null ||
                 git -C "$repo" rev-parse --short HEAD 2>/dev/null ||
                 echo "unborn")

        if [[ -n "$(git -C "$repo" status --porcelain 2>/dev/null)" ]]; then
            dirty="dirty"
        else
            dirty="clean"
        fi

        if git -C "$repo" rev-parse --abbrev-ref '@{u}' >/dev/null 2>&1; then
            read -r ahead behind < <(git -C "$repo" rev-list --left-right --count 'HEAD...@{u}' 2>/dev/null || echo "0 0")
            if (( ahead == 0 && behind == 0 )); then
                sync="synced"
            else
                sync="+${ahead}/-${behind}"
            fi
        else
            sync="no-upstream"
        fi

        rows+=("$repo"$'\t'"$branch"$'\t'"$dirty"$'\t'"$sync")
        (( ${#repo} > width )) && width=${#repo}
    done

    printf '%-*s  %-18s  %-6s  %s\n' "$width" "REPO" "BRANCH" "STATE" "UPSTREAM"
    local row
    for row in "${rows[@]}"; do
        IFS=$'\t' read -r repo branch dirty sync <<<"$row"
        printf '%-*s  %-18s  %-6s  %s\n' "$width" "$repo" "$branch" "$dirty" "$sync"
    done
}

cmd_register "git status-all" git_status_all "[dir]" "show branch, dirty state, and sync status for all repos under dir"
