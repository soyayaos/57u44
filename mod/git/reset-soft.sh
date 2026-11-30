#!/usr/bin/env bash
# mod/git/reset-soft.sh — 57u44 `git reset-soft`: soft-resets the last
# N commits (`git reset --soft HEAD~N`), showing which commits are undone.

# _git_reset_soft_complete PREV CUR — Tab-completion for `git reset-soft`.
_git_reset_soft_complete() {
    printf '%s\n' 1 2 3 5 --dry-run -h --help
}

# git_reset_soft [N] [DIR] [--dry-run] — soft-resets N commits (default 1)
# in DIR (default "."), keeping changes staged.
git_reset_soft() {
    local num_commits="1" dir="" dry_run=0 total

    while (( $# > 0 )); do
        case "$1" in
            -h|--help)
                echo "usage: git reset-soft [n] [dir] [--dry-run]" >&2
                return 0
                ;;
            --dry-run)
                dry_run=1
                shift
                ;;
            -*)
                echo "57u44: unknown option: $1" >&2
                echo "usage: git reset-soft [n] [dir] [--dry-run]" >&2
                return 1
                ;;
            *)
                if [[ "$num_commits" == "1" && -z "$dir" && "$1" =~ ^[0-9]+$ ]]; then
                    num_commits="$1"
                elif [[ -z "$dir" ]]; then
                    dir="$1"
                else
                    echo "usage: git reset-soft [n] [dir] [--dry-run]" >&2
                    return 1
                fi
                shift
                ;;
        esac
    done

    dir="${dir:-.}"

    if ! [[ "$num_commits" =~ ^[0-9]+$ ]] || (( num_commits < 1 )); then
        echo "57u44: number of commits must be a positive integer" >&2
        return 1
    fi

    if ! command -v git >/dev/null 2>&1; then
        echo "57u44: git not found" >&2
        return 1
    fi

    if ! total=$(git -C "$dir" rev-list --count HEAD 2>/dev/null); then
        echo "57u44: not a git repository or no commits yet" >&2
        return 1
    fi

    if (( total <= num_commits )); then
        echo "57u44: cannot reset $num_commits commit(s): repository only has $total commit(s)" >&2
        return 1
    fi

    echo "commits to undo:"
    git -C "$dir" log -n "$num_commits" --oneline

    if [[ "$dry_run" -eq 1 ]]; then
        echo "[dry-run] git -C $dir reset --soft HEAD~$num_commits"
        return 0
    fi

    echo "resetting $num_commits commit(s) with soft reset"
    git -C "$dir" reset --soft "HEAD~$num_commits"
}

cmd_register "git reset-soft" git_reset_soft "[n] [dir] [--dry-run]" "soft-reset the last N commits (default 1)"
cmd_complete "git reset-soft" _git_reset_soft_complete
