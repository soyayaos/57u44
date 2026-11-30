#!/usr/bin/env bash
# mod/git/commit-auto.sh — 57u44 `git commit-auto`: stages all changes
# (`git add .`) and commits with message "auto" (or a smart/custom message).

_GIT_COMMIT_AUTO_OPTS=(-m --message --smart --amend --push --dry-run -h --help)

# _git_commit_auto_usage — prints usage for `git commit-auto`.
_git_commit_auto_usage() {
    cat >&2 <<'EOF'
usage: git commit-auto [dir] [options]

options:
  -m, --message <msg>   commit message (default "auto")
      --smart           build message from changed files ("auto: f1, f2")
      --amend           amend the previous commit
      --push            push after committing
      --dry-run         show what would be done without modifying anything
  -h, --help            show this help
EOF
}

# _git_commit_auto_complete PREV CUR — Tab-completion for `git commit-auto`.
_git_commit_auto_complete() {
    printf '%s\n' "${_GIT_COMMIT_AUTO_OPTS[@]}"
}

# _git_commit_auto_smart_msg DIR — builds "auto: f1, f2 (+N more)" from
# staged/working-tree changed files in DIR.
_git_commit_auto_smart_msg() {
    local dir="$1" f count=0
    local -a files=()

    while IFS= read -r f; do
        [[ -n "$f" ]] || continue
        files+=("$f")
    done < <(git -C "$dir" status --porcelain | awk '{print $NF}')

    count="${#files[@]}"
    if (( count == 0 )); then
        echo "auto"
    elif (( count <= 3 )); then
        local IFS=', '
        echo "auto: ${files[*]}"
    else
        echo "auto: ${files[0]}, ${files[1]}, ${files[2]} (+$((count - 3)) more)"
    fi
}

# git_commit_auto [DIR] [OPTIONS...] — stages all changes in DIR (default ".")
# and commits; exits cleanly if there is nothing to commit.
git_commit_auto() {
    local dir="" msg="" custom_msg=0 smart=0 amend=0 push=0 dry_run=0

    while (( $# > 0 )); do
        case "$1" in
            -h|--help)
                _git_commit_auto_usage
                return 0
                ;;
            -m|--message)
                (( $# < 2 )) && { echo "57u44: $1 requires a value" >&2; return 1; }
                msg="$2"
                custom_msg=1
                shift 2
                ;;
            --message=*)
                msg="${1#*=}"
                custom_msg=1
                shift
                ;;
            --smart)
                smart=1
                shift
                ;;
            --amend)
                amend=1
                shift
                ;;
            --push)
                push=1
                shift
                ;;
            --dry-run)
                dry_run=1
                shift
                ;;
            -*)
                echo "57u44: unknown option: $1" >&2
                _git_commit_auto_usage
                return 1
                ;;
            *)
                if [[ -z "$dir" ]]; then
                    dir="$1"
                else
                    _git_commit_auto_usage
                    return 1
                fi
                shift
                ;;
        esac
    done

    dir="${dir:-.}"

    if ! command -v git >/dev/null 2>&1; then
        echo "57u44: git not found" >&2
        return 1
    fi

    if [[ -z "$(git -C "$dir" status --porcelain)" && "$amend" -eq 0 ]]; then
        echo "nothing to commit"
        return 0
    fi

    if [[ "$custom_msg" -eq 0 ]]; then
        if [[ "$smart" -eq 1 ]]; then
            msg=$(_git_commit_auto_smart_msg "$dir")
        else
            msg="auto"
        fi
    fi

    local -a commit_args=()
    if [[ "$amend" -eq 1 ]]; then
        commit_args+=(--amend)
        if [[ "$custom_msg" -eq 0 && "$smart" -eq 0 ]]; then
            commit_args+=(--no-edit)
        else
            commit_args+=(-m "$msg")
        fi
    else
        commit_args+=(-m "$msg")
    fi

    if [[ "$dry_run" -eq 1 ]]; then
        echo "[dry-run] git -C $dir add ."
        echo "[dry-run] git -C $dir commit ${commit_args[*]}"
        [[ "$push" -eq 1 ]] && echo "[dry-run] git -C $dir push"
        return 0
    fi

    git -C "$dir" add . || return 1
    git -C "$dir" commit "${commit_args[@]}" || return 1
    if [[ "$push" -eq 1 ]]; then
        git -C "$dir" push || return 1
    fi
}

cmd_register "git commit-auto" git_commit_auto "[dir] [options]" "stage all changes and commit (default 'auto')"
cmd_complete "git commit-auto" _git_commit_auto_complete
