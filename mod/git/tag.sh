#!/usr/bin/env bash
# mod/git/tag.sh — 57u44 `git tag`: prints the latest tag, lists all tags,
# or computes the next semver tag.

_GIT_TAG_OPTS=(--list --next -h --help)
_GIT_TAG_BUMPS=(patch minor major)

# _git_tag_usage — prints usage for `git tag`.
_git_tag_usage() {
    cat >&2 <<'EOF'
usage: git tag [dir] [options]

options:
      --list                   list all tags sorted by version
      --next [patch|minor|major]  compute next semver tag (default: patch)
  -h, --help                   show this help
EOF
}

# _git_tag_complete PREV CUR — Tab-completion for `git tag`.
_git_tag_complete() {
    local prev="${1:-}" cur="${2:-}"
    case "$prev" in
        --next)
            printf '%s\n' "${_GIT_TAG_BUMPS[@]}"
            return
            ;;
    esac
    printf '%s\n' "${_GIT_TAG_OPTS[@]}"
}

# _git_tag_next LATEST BUMP — prints the next semver tag after LATEST
# (defaulting to v0.1.0 if LATEST is empty).
_git_tag_next() {
    local latest="$1" bump="$2" prefix="" maj min pat

    if [[ -z "$latest" ]]; then
        case "$bump" in
            major) echo "v1.0.0" ;;
            minor) echo "v0.1.0" ;;
            patch) echo "v0.0.1" ;;
        esac
        return 0
    fi

    if [[ "$latest" =~ ^(v?)([0-9]+)\.([0-9]+)\.([0-9]+) ]]; then
        prefix="${BASH_REMATCH[1]}"
        maj="${BASH_REMATCH[2]}"
        min="${BASH_REMATCH[3]}"
        pat="${BASH_REMATCH[4]}"
    else
        echo "57u44: latest tag '$latest' is not semver (expected [v]MAJOR.MINOR.PATCH)" >&2
        return 1
    fi

    case "$bump" in
        major) maj=$(( maj + 1 )); min=0; pat=0 ;;
        minor) min=$(( min + 1 )); pat=0 ;;
        patch) pat=$(( pat + 1 )) ;;
    esac

    printf '%s%d.%d.%d\n' "$prefix" "$maj" "$min" "$pat"
}

# git_tag [DIR] [OPTIONS...] — shows latest tag, lists tags, or suggests next tag.
git_tag() {
    local dir="" mode="latest" bump="patch" latest

    while (( $# > 0 )); do
        case "$1" in
            -h|--help)
                _git_tag_usage
                return 0
                ;;
            --list)
                mode="list"
                shift
                ;;
            --next)
                mode="next"
                if (( $# >= 2 )) && [[ "$2" == "patch" || "$2" == "minor" || "$2" == "major" ]]; then
                    bump="$2"
                    shift 2
                else
                    shift
                fi
                ;;
            --next=*)
                mode="next"
                bump="${1#*=}"
                shift
                ;;
            -*)
                echo "57u44: unknown option: $1" >&2
                _git_tag_usage
                return 1
                ;;
            *)
                if [[ -z "$dir" ]]; then
                    dir="$1"
                else
                    _git_tag_usage
                    return 1
                fi
                shift
                ;;
        esac
    done

    dir="${dir:-.}"

    case "$bump" in
        patch|minor|major) ;;
        *)
            echo "57u44: invalid bump '$bump' (expected: ${_GIT_TAG_BUMPS[*]})" >&2
            return 1
            ;;
    esac

    if ! command -v git >/dev/null 2>&1; then
        echo "57u44: git not found" >&2
        return 1
    fi

    case "$mode" in
        list)
            local tags
            tags=$(git -C "$dir" tag --sort=-v:refname) || return 1
            if [[ -z "$tags" ]]; then
                echo "no tags found"
            else
                printf '%s\n' "$tags"
            fi
            ;;
        latest)
            if latest=$(git -C "$dir" describe --tags --abbrev=0 2>/dev/null); then
                printf '%s\n' "$latest"
            else
                echo "no tags found"
                return 1
            fi
            ;;
        next)
            latest=$(git -C "$dir" describe --tags --abbrev=0 2>/dev/null || true)
            _git_tag_next "$latest" "$bump"
            ;;
    esac
}

cmd_register "git tag" git_tag "[dir] [--list|--next [patch|minor|major]]" "show latest tag, list tags, or suggest next semver tag"
cmd_complete "git tag" _git_tag_complete
