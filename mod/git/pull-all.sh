#!/usr/bin/env bash
# mod/git/pull-all.sh — 57u44 `git pull-all`: fetches or pulls every git
# repository found under DIR.

# _git_pull_all_complete PREV CUR — Tab-completion for `git pull-all`.
_git_pull_all_complete() {
    printf '%s\n' --fetch --dry-run -h --help
}

# git_pull_all [DIR] [--fetch] [--dry-run] — updates every git repository
# under DIR (default ".") using `git pull --ff-only` (or `git fetch --prune`
# when --fetch is passed). Skips dirty repos on pull.
git_pull_all() {
    local root="." fetch_only=0 dry_run=0 repo
    local -a repos=()

    while (( $# > 0 )); do
        case "$1" in
            -h|--help)
                echo "usage: git pull-all [dir] [--fetch] [--dry-run]" >&2
                return 0
                ;;
            --fetch)
                fetch_only=1
                shift
                ;;
            --dry-run)
                dry_run=1
                shift
                ;;
            -*)
                echo "57u44: unknown option: $1" >&2
                echo "usage: git pull-all [dir] [--fetch] [--dry-run]" >&2
                return 1
                ;;
            *)
                if [[ "$root" == "." ]]; then
                    root="$1"
                else
                    echo "usage: git pull-all [dir] [--fetch] [--dry-run]" >&2
                    return 1
                fi
                shift
                ;;
        esac
    done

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

    local failed=0
    for repo in "${repos[@]}"; do
        if [[ -z "$(git -C "$repo" remote 2>/dev/null)" ]]; then
            echo "$repo: no remote, skipping"
            continue
        fi

        if [[ "$fetch_only" -eq 1 ]]; then
            if [[ "$dry_run" -eq 1 ]]; then
                echo "[dry-run] git -C $repo fetch --prune"
            else
                echo "==> $repo (fetch)"
                git -C "$repo" fetch --prune || failed=1
            fi
            continue
        fi

        if [[ -n "$(git -C "$repo" status --porcelain 2>/dev/null)" ]]; then
            echo "$repo: working tree is dirty, skipping pull"
            continue
        fi

        if [[ "$dry_run" -eq 1 ]]; then
            echo "[dry-run] git -C $repo pull --ff-only"
        else
            echo "==> $repo (pull)"
            git -C "$repo" pull --ff-only || failed=1
        fi
    done

    return "$failed"
}

cmd_register "git pull-all" git_pull_all "[dir] [--fetch] [--dry-run]" "pull --ff-only (or --fetch) all git repos under dir"
cmd_complete "git pull-all" _git_pull_all_complete
