#!/usr/bin/env bash
# mod/git/sync.sh — 57u44 `git sync`: fetches with --prune and safely
# updates the current branch (--ff-only by default, or --rebase).

# _git_sync_complete PREV CUR — Tab-completion for `git sync`.
_git_sync_complete() {
    printf '%s\n' --rebase --dry-run -h --help
}

# git_sync [DIR] [--rebase] [--dry-run] — runs `git fetch --prune` and
# `git pull --ff-only` (or `--rebase`) in DIR (default ".").
git_sync() {
    local dir="." rebase=0 dry_run=0 got_dir=0

    while (( $# > 0 )); do
        case "$1" in
            -h|--help)
                echo "usage: git sync [dir] [--rebase] [--dry-run]" >&2
                return 0
                ;;
            --rebase)
                rebase=1
                shift
                ;;
            --dry-run)
                dry_run=1
                shift
                ;;
            -*)
                echo "57u44: unknown option: $1" >&2
                echo "usage: git sync [dir] [--rebase] [--dry-run]" >&2
                return 1
                ;;
            *)
                if [[ "$got_dir" -eq 0 ]]; then
                    dir="$1"
                    got_dir=1
                else
                    echo "usage: git sync [dir] [--rebase] [--dry-run]" >&2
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

    local pull_flag="--ff-only"
    [[ "$rebase" -eq 1 ]] && pull_flag="--rebase"

    if [[ "$dry_run" -eq 1 ]]; then
        echo "[dry-run] git -C $dir fetch --prune"
        echo "[dry-run] git -C $dir pull $pull_flag"
        return 0
    fi

    git -C "$dir" fetch --prune || return 1
    git -C "$dir" pull "$pull_flag"
}

cmd_register "git sync" git_sync "[dir] [--rebase] [--dry-run]" "fetch --prune and pull --ff-only (or --rebase)"
cmd_complete "git sync" _git_sync_complete
