#!/usr/bin/env bash
# mod/git/clone-into-subfolder.sh — 57u44 `git clone-into-subfolder`:
# clones a repository into <domain>/<user>/<repo> (or <base>/<domain>/<user>/<repo>).

# _git_clone_into_subfolder_usage — prints usage for `git clone-into-subfolder`.
_git_clone_into_subfolder_usage() {
    cat >&2 <<'EOF'
usage: git clone-into-subfolder <git-url|user/repo> [options] [git-clone-args...]

Clones into ./<domain>/<user>/<repo> (or <base>/<domain>/<user>/<repo>).
Supports HTTPS, git@host:path, ssh:// URLs, and short user/repo (uses
settings 'git.host', default github.com).

options:
      --base <dir>   base directory for cloning (default ".")
      --batch <n>    shallow clone and deepen batch size (default 50)
      --pull         if target exists, run `git pull --ff-only`
      --fetch        if target exists, run `git fetch --prune`
      --dry-run      show what would be done without modifying anything
  -h, --help         show this help
EOF
}

# _git_clone_into_subfolder_expand URL — expands short `user/repo` using
# settings key `git.host` (default github.com), and strips web-UI suffixes
# (e.g. /tree/main, /blob/..., /-/..., ?query, #fragment) from HTTP(S) URLs.
_git_clone_into_subfolder_expand() {
    local url="$1" host origin path
    if [[ "$url" != *"://"* && "$url" != git@* && "$url" =~ ^[^/]+/[^/]+$ ]]; then
        host=$(cache_get "git.host" 2>/dev/null)
        host="${host:-github.com}"
        printf 'https://%s/%s.git\n' "$host" "${url%.git}"
        return 0
    fi

    if [[ "$url" =~ ^https?:// ]]; then
        url="${url%%#*}"
        url="${url%%\?*}"
        while [[ "$url" == */ ]]; do
            url="${url%/}"
        done

        if [[ "$url" =~ ^(https?://([^@/]+@)?([^/]+))/(.+)$ ]]; then
            origin="${BASH_REMATCH[1]}"
            host="${BASH_REMATCH[3]}"
            path="${BASH_REMATCH[4]}"

            path="${path%%/-/*}"
            path="${path%/-}"

            case "$host" in
                github.com|bitbucket.org|codeberg.org|git.sr.ht)
                    if [[ "$path" =~ ^([^/]+/[^/]+)/.*$ ]]; then
                        path="${BASH_REMATCH[1]}"
                    fi
                    ;;
                gitlab.com)
                    ;;
                *)
                    if [[ "$path" =~ ^(.+/[^/]+)/(tree|blob|src|raw|commit|commits|pull|pulls|issues|releases|tags|branches|compare|actions|wiki|settings|archive|blame|edit|find)(/.*)?$ ]]; then
                        path="${BASH_REMATCH[1]}"
                    fi
                    ;;
            esac

            url="${origin}/${path}"
        fi
    fi

    printf '%s\n' "$url"
}

# _git_clone_into_subfolder_parse URL — prints "<domain>/<user>/<repo>"
# extracted from URL, or returns 1 if URL cannot be parsed.
_git_clone_into_subfolder_parse() {
    local url="$1" domain user repo

    url="${url%/}"
    url="${url%.git}"

    if [[ "$url" =~ ^https?://([^@/]+@)?([^/]+)/(.+)/([^/]+)$ ]]; then
        domain="${BASH_REMATCH[2]}"
        user="${BASH_REMATCH[3]}"
        repo="${BASH_REMATCH[4]}"
    elif [[ "$url" =~ ^ssh://([^@/]+@)?([^/:]+)(:[0-9]+)?/(.+)/([^/]+)$ ]]; then
        domain="${BASH_REMATCH[2]}"
        user="${BASH_REMATCH[4]}"
        repo="${BASH_REMATCH[5]}"
    elif [[ "$url" =~ ^git@([^:]+):(.+)/([^/]+)$ ]]; then
        domain="${BASH_REMATCH[1]}"
        user="${BASH_REMATCH[2]}"
        repo="${BASH_REMATCH[3]}"
    else
        return 1
    fi

    printf '%s/%s/%s\n' "$domain" "$user" "$repo"
}

# _git_clone_into_subfolder_complete PREV CUR — Tab-completion.
_git_clone_into_subfolder_complete() {
    printf '%s\n' --base --batch --pull --fetch --dry-run -h --help
}

# git_clone_into_subfolder <git-url|user/repo> [options] [git-clone-args...] —
# clones into <base>/<domain>/<user>/<repo>, or updates if --pull/--fetch is set.
git_clone_into_subfolder() {
    local git_url="" base="." batch=50 mode="skip" dry_run=0 rel_dir target_dir
    local explicit_shallow=0 has_branch_mode=0 arg
    local shallow_file before after
    local -a clone_args=() init_clone_args=()

    while (( $# > 0 )); do
        case "$1" in
            -h|--help)
                _git_clone_into_subfolder_usage
                return 0
                ;;
            --base)
                (( $# < 2 )) && { echo "57u44: --base requires a value" >&2; return 1; }
                base="$2"
                shift 2
                ;;
            --base=*)
                base="${1#*=}"
                shift
                ;;
            --batch)
                (( $# < 2 )) && { echo "57u44: --batch requires a value" >&2; return 1; }
                batch="$2"
                shift 2
                ;;
            --batch=*)
                batch="${1#*=}"
                shift
                ;;
            --pull)
                mode="pull"
                shift
                ;;
            --fetch)
                mode="fetch"
                shift
                ;;
            --dry-run)
                dry_run=1
                shift
                ;;
            --)
                shift
                clone_args+=("$@")
                break
                ;;
            *)
                if [[ -z "$git_url" && "$1" != -* ]]; then
                    git_url="$1"
                else
                    clone_args+=("$1")
                fi
                shift
                ;;
        esac
    done

    if [[ -z "$git_url" ]]; then
        _git_clone_into_subfolder_usage
        return 1
    fi

    if [[ ! "$batch" =~ ^[1-9][0-9]*$ ]]; then
        echo "57u44: --batch must be a positive integer: $batch" >&2
        return 1
    fi

    if ! command -v git >/dev/null 2>&1; then
        echo "57u44: git not found" >&2
        return 1
    fi

    git_url=$(_git_clone_into_subfolder_expand "$git_url")

    if ! rel_dir=$(_git_clone_into_subfolder_parse "$git_url"); then
        echo "57u44: unable to parse git URL: $git_url" >&2
        return 1
    fi

    base="${base%/}"
    if [[ "$base" == "." ]]; then
        target_dir="$rel_dir"
    else
        target_dir="$base/$rel_dir"
    fi

    if [[ -d "$target_dir" ]]; then
        case "$mode" in
            pull)
                if [[ "$dry_run" -eq 1 ]]; then
                    echo "[dry-run] git -C $target_dir pull --ff-only"
                else
                    echo "updating (pull --ff-only): $target_dir"
                    git -C "$target_dir" pull --ff-only
                fi
                ;;
            fetch)
                if [[ "$dry_run" -eq 1 ]]; then
                    echo "[dry-run] git -C $target_dir fetch --prune"
                else
                    echo "updating (fetch --prune): $target_dir"
                    git -C "$target_dir" fetch --prune
                fi
                ;;
            skip)
                echo "directory already exists: $target_dir"
                ;;
        esac
        return
    fi

    for arg in "${clone_args[@]}"; do
        case "$arg" in
            --depth|--depth=*|--shallow-since|--shallow-since=*|--shallow-exclude|--shallow-exclude=*)
                explicit_shallow=1
                ;;
            --single-branch|--no-single-branch)
                has_branch_mode=1
                ;;
        esac
    done

    if [[ "$explicit_shallow" -eq 0 ]]; then
        init_clone_args=(--depth="$batch")
        [[ "$has_branch_mode" -eq 0 ]] && init_clone_args+=(--no-single-branch)
    fi

    if [[ "$dry_run" -eq 1 ]]; then
        echo "[dry-run] mkdir -p $(dirname "$target_dir")"
        if [[ "$explicit_shallow" -eq 1 ]]; then
            echo "[dry-run] git clone ${clone_args[*]:+${clone_args[*]} }$git_url $target_dir"
        else
            echo "[dry-run] git clone ${init_clone_args[*]} ${clone_args[*]:+${clone_args[*]} }$git_url $target_dir"
            echo "[dry-run] while shallow file in $target_dir changes: git -C $target_dir fetch --deepen=$batch"
            echo "[dry-run] if still shallow: git -C $target_dir fetch --unshallow"
        fi
        return 0
    fi

    echo "cloning into: $target_dir"
    mkdir -p "$(dirname "$target_dir")" || return 1
    git clone "${init_clone_args[@]}" "${clone_args[@]}" "$git_url" "$target_dir" || return $?

    if [[ "$explicit_shallow" -eq 0 ]]; then
        shallow_file=$(git -C "$target_dir" rev-parse --git-path shallow 2>/dev/null)
        [[ -n "$shallow_file" && "$shallow_file" != /* ]] && shallow_file="$target_dir/$shallow_file"

        while [[ -n "$shallow_file" && -f "$shallow_file" ]]; do
            before=$(<"$shallow_file")
            echo "deepening (+$batch): $target_dir"
            git -C "$target_dir" fetch --deepen="$batch" || {
                echo "57u44: deepen failed for $target_dir" >&2
                return 1
            }
            [[ -f "$shallow_file" ]] || break
            after=$(<"$shallow_file")
            if [[ "$before" == "$after" ]]; then
                echo "unshallowing: $target_dir"
                git -C "$target_dir" fetch --unshallow || {
                    echo "57u44: unshallow failed for $target_dir" >&2
                    return 1
                }
                break
            fi
        done
    fi
}

cmd_register "git clone-into-subfolder" git_clone_into_subfolder "<url|user/repo> [options]" "clone a git repo into <domain>/<user>/<repo>"
cmd_complete "git clone-into-subfolder" _git_clone_into_subfolder_complete
