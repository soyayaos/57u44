#!/usr/bin/env bash
# mod/git/clean-branches.sh — 57u44 `git clean-branches`: deletes local
# branches whose upstream is gone (and optionally merged branches).

# _git_clean_branches_complete PREV CUR — Tab-completion for `git clean-branches`.
_git_clean_branches_complete() {
    printf '%s\n' --merged --force --no-fetch --dry-run -h --help
}

# git_clean_branches [DIR] [OPTIONS...] — removes local branches with
# deleted upstreams (`[gone]`), or merged into HEAD when `--merged` is set.
git_clean_branches() {
    local dir="." merged=0 force=0 no_fetch=0 dry_run=0
    local got_dir=0 current br del_flag="-d"
    local -a candidates=()
    local -A seen=()

    while (( $# > 0 )); do
        case "$1" in
            -h|--help)
                echo "usage: git clean-branches [dir] [--merged] [--force] [--no-fetch] [--dry-run]" >&2
                return 0
                ;;
            --merged)
                merged=1
                shift
                ;;
            --force)
                force=1
                shift
                ;;
            --no-fetch)
                no_fetch=1
                shift
                ;;
            --dry-run)
                dry_run=1
                shift
                ;;
            -*)
                echo "57u44: unknown option: $1" >&2
                echo "usage: git clean-branches [dir] [--merged] [--force] [--no-fetch] [--dry-run]" >&2
                return 1
                ;;
            *)
                if [[ "$got_dir" -eq 0 ]]; then
                    dir="$1"
                    got_dir=1
                else
                    echo "usage: git clean-branches [dir] [--merged] [--force] [--no-fetch] [--dry-run]" >&2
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

    [[ "$force" -eq 1 ]] && del_flag="-D"

    if [[ "$no_fetch" -eq 0 ]]; then
        if [[ "$dry_run" -eq 1 ]]; then
            echo "[dry-run] git -C $dir fetch --prune"
        else
            git -C "$dir" fetch --prune || return 1
        fi
    fi

    current=$(git -C "$dir" symbolic-ref --short HEAD 2>/dev/null || true)

    while IFS= read -r br; do
        [[ -n "$br" ]] || continue
        [[ "$br" == "$current" || "$br" == "main" || "$br" == "master" || "$br" == "dev" ]] && continue
        [[ -n "${seen[$br]+x}" ]] && continue
        seen["$br"]=1
        candidates+=("$br")
    done < <(git -C "$dir" for-each-ref --format='%(refname:short) %(upstream:track)' refs/heads |
             awk '$2 == "[gone]" {print $1}')

    if [[ "$merged" -eq 1 ]]; then
        while IFS= read -r br; do
            br="${br#\* }"
            br="${br#"${br%%[![:space:]]*}"}"
            [[ -n "$br" ]] || continue
            [[ "$br" == "$current" || "$br" == "main" || "$br" == "master" || "$br" == "dev" ]] && continue
            [[ -n "${seen[$br]+x}" ]] && continue
            seen["$br"]=1
            candidates+=("$br")
        done < <(git -C "$dir" branch --merged HEAD)
    fi

    if (( ${#candidates[@]} == 0 )); then
        echo "no stale branches to clean"
        return 0
    fi

    for br in "${candidates[@]}"; do
        if [[ "$dry_run" -eq 1 ]]; then
            echo "[dry-run] git -C $dir branch $del_flag $br"
        else
            git -C "$dir" branch "$del_flag" "$br"
        fi
    done
}

cmd_register "git clean-branches" git_clean_branches "[dir] [options]" "delete local branches whose upstream is gone (or --merged)"
cmd_complete "git clean-branches" _git_clean_branches_complete
