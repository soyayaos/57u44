#!/usr/bin/env bash
# mod/git/stat.sh — 57u44 `git stat`: per-author commit and line counts
# over the last N days (default 30).

_GIT_STAT_OPTS=(--since --author --branch --sort --no-locks -h --help)
_GIT_STAT_SORTS=(lines commits name)

# _git_stat_usage — prints usage for `git stat`.
_git_stat_usage() {
    cat >&2 <<'EOF'
usage: git stat [days] [dir] [options]

options:
      --since <date>     start date (e.g. 2026-01-01; overrides [days])
      --author <name>    filter commits by author
      --branch <ref>     inspect specific branch/ref (default HEAD)
      --sort <key>       sort by: lines (default), commits, name
      --no-locks         exclude common lock files from line counts
  -h, --help             show this help
EOF
}

# _git_stat_complete PREV CUR — Tab-completion for `git stat`.
_git_stat_complete() {
    local prev="${1:-}" cur="${2:-}" opt prefix=""

    if [[ "$cur" == --*=* ]]; then
        opt="${cur%%=*}"
        prefix="$opt="
    else
        opt="$prev"
    fi

    case "$opt" in
        --sort)
            printf "${prefix}%s\n" "${_GIT_STAT_SORTS[@]}"
            return
            ;;
        --since|--author|--branch)
            return
            ;;
    esac

    printf '%s\n' 7 14 30 90 365 "${_GIT_STAT_OPTS[@]}"
}

# git_stat [DAYS] [DIR] [OPTIONS...] — prints per-author commit count,
# added/deleted lines, and a TOTAL row.
git_stat() {
    local days="30" dir="" since="" author="" branch="" sort_by="lines" no_locks=0
    local got_days=0
    local -a git_args=() path_excludes=()

    while (( $# > 0 )); do
        case "$1" in
            -h|--help)
                _git_stat_usage
                return 0
                ;;
            --since)
                (( $# < 2 )) && { echo "57u44: --since requires a value" >&2; return 1; }
                since="$2"
                shift 2
                ;;
            --since=*)
                since="${1#*=}"
                shift
                ;;
            --author)
                (( $# < 2 )) && { echo "57u44: --author requires a value" >&2; return 1; }
                author="$2"
                shift 2
                ;;
            --author=*)
                author="${1#*=}"
                shift
                ;;
            --branch)
                (( $# < 2 )) && { echo "57u44: --branch requires a value" >&2; return 1; }
                branch="$2"
                shift 2
                ;;
            --branch=*)
                branch="${1#*=}"
                shift
                ;;
            --sort)
                (( $# < 2 )) && { echo "57u44: --sort requires a value" >&2; return 1; }
                sort_by="$2"
                shift 2
                ;;
            --sort=*)
                sort_by="${1#*=}"
                shift
                ;;
            --no-locks)
                no_locks=1
                shift
                ;;
            -*)
                echo "57u44: unknown option: $1" >&2
                _git_stat_usage
                return 1
                ;;
            *)
                if [[ "$got_days" -eq 0 && -z "$dir" && "$1" =~ ^[0-9]+$ ]]; then
                    days="$1"
                    got_days=1
                elif [[ -z "$dir" ]]; then
                    dir="$1"
                else
                    _git_stat_usage
                    return 1
                fi
                shift
                ;;
        esac
    done

    dir="${dir:-.}"

    case "$sort_by" in
        lines|commits|name) ;;
        *)
            echo "57u44: invalid --sort '$sort_by' (expected: ${_GIT_STAT_SORTS[*]})" >&2
            return 1
            ;;
    esac

    if ! [[ "$days" =~ ^[0-9]+$ ]] || (( days < 1 )); then
        echo "57u44: days must be a positive integer" >&2
        return 1
    fi

    if ! command -v git >/dev/null 2>&1; then
        echo "57u44: git not found" >&2
        return 1
    fi

    if [[ -z "$since" ]]; then
        since=$(date -d "$days days ago" +%Y-%m-%d 2>/dev/null || date -v-"${days}d" +%Y-%m-%d) || return 1
    fi

    git_args=(log --since="$since" --format="__COMMIT__%aN" --numstat)
    [[ -n "$author" ]] && git_args+=(--author="$author")
    [[ -n "$branch" ]] && git_args+=("$branch")

    if [[ "$no_locks" -eq 1 ]]; then
        path_excludes=(
            -- .
            ':(exclude)*package-lock.json'
            ':(exclude)*yarn.lock'
            ':(exclude)*pnpm-lock.yaml'
            ':(exclude)*uv.lock'
            ':(exclude)*poetry.lock'
            ':(exclude)*Cargo.lock'
            ':(exclude)*pdm.lock'
            ':(exclude)*Pipfile.lock'
            ':(exclude)*go.sum'
        )
        git_args+=("${path_excludes[@]}")
    fi

    git -C "$dir" "${git_args[@]}" |
    awk '
      /^__COMMIT__/ {
        au = substr($0, 11)
        c[au]++
        tc++
        next
      }
      /^[0-9]/ {
        a[au] += $1
        d[au] += $2
        ta += $1
        td += $2
      }
      END {
        if (tc == 0) exit 0
        for (au in c) {
          adds = a[au] + 0
          dels = d[au] + 0
          printf "%d\t%d\t%s\t%-25s  %7d commits  +%-8d  -%d\n", (adds + dels), c[au], au, au, c[au], adds, dels
        }
        printf "-1\t-1\t\x7f\t------------------------------------------------------------------\n"
        printf "-2\t-2\t\x7f\t%-25s  %7d commits  +%-8d  -%d\n", "TOTAL", tc, ta + 0, td + 0
      }
    ' | {
        case "$sort_by" in
            lines)   sort -t $'\t' -k1,1nr ;;
            commits) sort -t $'\t' -k2,2nr ;;
            name)    LC_ALL=C sort -t $'\t' -k3,3 ;;
        esac
    } | cut -f4-
}

cmd_register "git stat" git_stat "[days] [dir] [options]" "show per-author git stats for the last N days (default 30)"
cmd_complete "git stat" _git_stat_complete
