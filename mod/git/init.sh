#!/usr/bin/env bash
# mod/git/init.sh — 57u44 `git init`: initializes a git repository with
# sensible local git config, standard repo files (.gitignore, .gitattributes,
# .editorconfig, .env, .env.example, tmp/), and optional remote / initial commit.

_GIT_INIT_OPTS=(
    -b --branch
    --remote
    --lang
    --license
    --readme
    --hook
    --force
    --commit
    --dry-run
    -h --help
)
_GIT_INIT_LANGS=(python node go rust docker)
_GIT_INIT_BRANCHES=(main master dev)
_GIT_INIT_LICENSES=(mit apache2)

# _git_init_usage — prints usage for `git init`.
_git_init_usage() {
    cat >&2 <<'EOF'
usage: git init [dir] [options]

options:
  -b, --branch <name>       initial branch name (e.g. main)
      --remote <url>        add or update 'origin' remote URL
      --lang <list>         extra .gitignore profiles (comma-separated: python,node,go,rust,docker)
      --license <type>      create LICENSE (mit or apache2) if missing
      --readme              create README.md if missing
      --hook                install pre-commit hook blocking secrets and >5MB files
      --force               overwrite existing generated files
      --commit              create initial commit ('chore: init') with generated repo files
      --dry-run             show what would be done without modifying anything
  -h, --help                show this help
EOF
}

# _git_init_gitignore_base — prints the base .gitignore content.
_git_init_gitignore_base() {
    cat <<'EOF'
#
# dirs
#
build/
.data/
dist/
.idea/
logs/
node_modules/
__pycache__/
.ssh/
tmp/
unsloth_compiled_cache/
.vendor/
vendor/
.zig-cache/
zig-out/
.abstra/
activemq-data/
cover/
cython_debug/
develop-eggs/
docs/_build/
downloads/
*.egg-info/
.eggs/
eggs/
ENV/
env/
env.bak/
htmlcov/
.hypothesis/
instance/
lib/
lib64/
__marimo__/
marimo/_lsp/
marimo/_static/
mnesia/
.mypy_cache/
.nox/
parts/
.pdm-build/
profile_default/
.pybuilder/
__pypackages__/
.pytest_cache/
.pyre/
.pytype/
rabbitmq/
rabbitmq-data/
.ruff_cache/
sdist/
share/python-wheels/
target/
.tox/
.vscode/
var/
venv/
venv.bak/
wheels/
/site
.next/
.nuxt/
.svelte-kit/
.turbo/
.parcel-cache/
coverage/
.pnpm-store/
cmake-build-*/
.terraform/
#
# files
#
*.a
*.bin
*.crt
*.db-shm
*.db-wal
.DS_Store
*.elf
.env
.env.*
!.env.example
!.env.template
*.key
*.log
*.o
*.out
*.pdf
*.pem
*.pkl
*.pkl.gz
*.prof
*.pt
*.pth
qq.mk
*.safetensors
*.so
*.tar
*.tar.gz
Thumbs.db
*.tmp
*.wasm
*.py[codz]
*$py.class
.Python
.installed.cfg
*.egg
MANIFEST
*.manifest
*.spec
pip-log.txt
pip-delete-this-directory.txt
.coverage
.coverage.*
.cache
nosetests.xml
coverage.xml
*.cover
*.py.cover
*.mo
*.pot
local_settings.py
db.sqlite3
db.sqlite3-journal
.webassets-cache
.scrapy
.ipynb_checkpoints
ipython_config.py
.python-version
Pipfile.lock
uv.lock
poetry.lock
poetry.toml
pdm.lock
pdm.toml
.pdm-python
pixi.lock
.pixi
celerybeat-schedule
celerybeat.pid
*.pid
*.rdb
*.aof
*.sage.py
.envrc
.venv
.spyderproject
.spyproject
.ropeproject
.dmypy.json
dmypy.json
tempCodeRunnerFile.py
.pypirc
.streamlit/secrets.toml
*.local
*.bak
*.swp
*.swo
*~
*.tsbuildinfo
*.exe
*.test
coverage.out
*.tfstate
*.tfstate.*
override.tf
EOF
}

# _git_init_gitignore_lang PROFILE — prints extra .gitignore rules for PROFILE.
_git_init_gitignore_lang() {
    case "$1" in
        python)
            cat <<'EOF'
# python extra
.venv/
*.py,cover
.pydeps/
EOF
            ;;
        node)
            cat <<'EOF'
# node extra
.eslintcache
.stylelintcache
.yarn/*
!.yarn/patches
!.yarn/plugins
!.yarn/releases
!.yarn/versions
EOF
            ;;
        go)
            cat <<'EOF'
# go extra
bin/
*.prof
go.work.sum
EOF
            ;;
        rust)
            cat <<'EOF'
# rust extra
**/*.rs.bk
*.pdb
EOF
            ;;
        docker)
            cat <<'EOF'
# docker extra
docker-compose.override.yml
.docker/
EOF
            ;;
        *)
            return 1
            ;;
    esac
}

# _git_init_gitignore [LANG...] — prints the full .gitignore with optional
# language profile sections and custom placeholders.
_git_init_gitignore() {
    local lang
    _git_init_gitignore_base
    for lang in "$@"; do
        _git_init_gitignore_lang "$lang" || return 1
    done
    cat <<'EOF'
#
# custom dirs
#

#
# custom files
#
EOF
}

# _git_init_gitattributes — prints default .gitattributes.
_git_init_gitattributes() {
    cat <<'EOF'
* text=auto eol=lf

*.png binary
*.jpg binary
*.jpeg binary
*.gif binary
*.webp binary
*.ico binary
*.pdf binary
*.woff binary
*.woff2 binary
*.ttf binary
*.eot binary
*.zip binary
*.tar binary
*.tar.gz binary
*.gz binary
*.wasm binary
EOF
}

# _git_init_editorconfig — prints default .editorconfig.
_git_init_editorconfig() {
    cat <<'EOF'
root = true

[*]
charset = utf-8
end_of_line = lf
insert_final_newline = true
trim_trailing_whitespace = true
indent_style = space
indent_size = 4

[*.{js,jsx,ts,tsx,mjs,cjs,json,yml,yaml,css,scss,html,svelte,vue}]
indent_size = 2

[Makefile]
indent_style = tab

[*.md]
trim_trailing_whitespace = false
EOF
}

# _git_init_license TYPE — prints MIT or Apache-2.0 LICENSE text.
_git_init_license() {
    local year owner
    year=$(date +%Y)
    owner=$(git config user.name 2>/dev/null)
    owner="${owner:-$(id -un)}"

    case "$1" in
        mit)
            cat <<EOF
MIT License

Copyright (c) $year $owner

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
EOF
            ;;
        apache2)
            cat <<EOF
Copyright $year $owner

Licensed under the Apache License, Version 2.0 (the "License");
you may not use this file except in compliance with the License.
You may obtain a copy of the License at

    http://www.apache.org/licenses/LICENSE-2.0

Unless required by applicable law or agreed to in writing, software
distributed under the License is distributed on an "AS IS" BASIS,
WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
See the License for the specific language governing permissions and
limitations under the License.
EOF
            ;;
        *)
            return 1
            ;;
    esac
}

# _git_init_readme NAME — prints a minimal README.md for NAME.
_git_init_readme() {
    printf '# %s\n' "$1"
}

# _git_init_pre_commit_hook — prints a pre-commit hook blocking secrets and >5MB files.
_git_init_pre_commit_hook() {
    cat <<'EOF'
#!/usr/bin/env bash
set -euo pipefail

max_bytes=$((5 * 1024 * 1024))
fail=0

while IFS= read -r -d '' f; do
    case "$f" in
        .env|.env.*|*.pem|*.key|*.p12|*.pfx|id_rsa|id_ed25519)
            case "$f" in
                .env.example|.env.template) ;;
                *)
                    echo "pre-commit: refusing to commit potential secret: $f" >&2
                    fail=1
                    ;;
            esac
            ;;
    esac

    if [[ -f "$f" ]]; then
        size=$(wc -c < "$f")
        if (( size > max_bytes )); then
            echo "pre-commit: file exceeds 5MB ($size bytes): $f" >&2
            fail=1
        fi
    fi
done < <(git diff --cached --name-only --diff-filter=ACM -z)

exit "$fail"
EOF
}

# _git_init_write_file DRY_RUN FORCE PATH GENERATOR [ARGS...] — writes
# PATH using GENERATOR unless PATH already exists and FORCE is 0.
_git_init_write_file() {
    local dry_run="$1" force="$2" path="$3" gen="$4"
    shift 4

    if [[ -f "$path" && "$force" -eq 0 ]]; then
        echo "$path already exists, skipping"
        return 0
    fi

    if [[ "$dry_run" -eq 1 ]]; then
        echo "[dry-run] write $path"
        return 0
    fi

    if [[ -f "$path" ]]; then
        echo "overwriting $path"
    else
        echo "creating $path"
    fi
    "$gen" "$@" > "$path"
}

# _git_init_apply_config DRY_RUN — applies standard local git config.
_git_init_apply_config() {
    local dry_run="$1" k v
    local -a pairs=(
        "pull.rebase=false"
        "fetch.prune=true"
        "push.autoSetupRemote=true"
        "diff.algorithm=histogram"
        "merge.conflictstyle=zdiff3"
        "rerere.enabled=true"
    )
    local kv
    for kv in "${pairs[@]}"; do
        k="${kv%%=*}"
        v="${kv#*=}"
        if [[ "$dry_run" -eq 1 ]]; then
            echo "[dry-run] git config $k $v"
        else
            git config "$k" "$v" || return 1
        fi
    done
}

# _git_init_complete PREV CUR — Tab-completion for `git init`.
_git_init_complete() {
    local prev="${1:-}" cur="${2:-}" opt prefix="" item

    if [[ "$cur" == --*=* ]]; then
        opt="${cur%%=*}"
        prefix="$opt="
        cur="${cur#*=}"
    else
        opt="$prev"
    fi

    case "$opt" in
        --lang)
            [[ "$cur" == *,* ]] && prefix+="${cur%,*},"
            for item in "${_GIT_INIT_LANGS[@]}"; do
                printf '%s%s\n' "$prefix" "$item"
            done
            return
            ;;
        -b|--branch)
            for item in "${_GIT_INIT_BRANCHES[@]}"; do
                printf '%s%s\n' "$prefix" "$item"
            done
            return
            ;;
        --license)
            for item in "${_GIT_INIT_LICENSES[@]}"; do
                printf '%s%s\n' "$prefix" "$item"
            done
            return
            ;;
        --remote)
            return
            ;;
    esac

    printf '%s\n' "${_GIT_INIT_OPTS[@]}"
}

# git_init [DIR] [OPTIONS...] — initializes a git repository in DIR
# (default ".") with standard local config, .gitignore, .gitattributes,
# .editorconfig, tmp/, .env, .env.example, and optional remote / commit.
git_init() {
    local dir="" branch="" remote="" lang_arg="" license=""
    local force=0 commit=0 dry_run=0 readme=0 hook=0
    local -a langs=()
    local -A seen_lang=()
    local l

    while (( $# > 0 )); do
        case "$1" in
            -h|--help)
                _git_init_usage
                return 0
                ;;
            -b|--branch)
                (( $# < 2 )) && { echo "57u44: $1 requires a value" >&2; return 1; }
                branch="$2"
                shift 2
                ;;
            --branch=*)
                branch="${1#*=}"
                shift
                ;;
            --remote)
                (( $# < 2 )) && { echo "57u44: $1 requires a value" >&2; return 1; }
                remote="$2"
                shift 2
                ;;
            --remote=*)
                remote="${1#*=}"
                shift
                ;;
            --lang)
                (( $# < 2 )) && { echo "57u44: $1 requires a value" >&2; return 1; }
                lang_arg+="${lang_arg:+,}$2"
                shift 2
                ;;
            --lang=*)
                lang_arg+="${lang_arg:+,}${1#*=}"
                shift
                ;;
            --license)
                (( $# < 2 )) && { echo "57u44: $1 requires a value" >&2; return 1; }
                license="$2"
                shift 2
                ;;
            --license=*)
                license="${1#*=}"
                shift
                ;;
            --readme)
                readme=1
                shift
                ;;
            --hook)
                hook=1
                shift
                ;;
            --force)
                force=1
                shift
                ;;
            --commit)
                commit=1
                shift
                ;;
            --dry-run)
                dry_run=1
                shift
                ;;
            -*)
                echo "57u44: unknown option: $1" >&2
                _git_init_usage
                return 1
                ;;
            *)
                if [[ -n "$dir" ]]; then
                    _git_init_usage
                    return 1
                fi
                dir="$1"
                shift
                ;;
        esac
    done

    dir="${dir:-.}"

    if [[ -n "$lang_arg" ]]; then
        IFS=',' read -ra _raw_langs <<<"$lang_arg"
        for l in "${_raw_langs[@]}"; do
            [[ -z "$l" ]] && continue
            if ! _git_init_gitignore_lang "$l" >/dev/null 2>&1; then
                echo "57u44: unknown --lang profile '$l' (expected: ${_GIT_INIT_LANGS[*]})" >&2
                return 1
            fi
            [[ -n "${seen_lang[$l]+x}" ]] && continue
            seen_lang["$l"]=1
            langs+=("$l")
        done
    fi

    if [[ -n "$license" ]] && [[ "$license" != "mit" && "$license" != "apache2" ]]; then
        echo "57u44: unknown --license '$license' (expected: ${_GIT_INIT_LICENSES[*]})" >&2
        return 1
    fi

    if ! command -v git >/dev/null 2>&1; then
        echo "57u44: git not found" >&2
        return 1
    fi

    if [[ "$dir" != "." ]]; then
        if [[ "$dry_run" -eq 1 ]]; then
            [[ -d "$dir" ]] || echo "[dry-run] mkdir -p $dir"
        else
            mkdir -p "$dir" || return 1
        fi
    fi

    local dir_exists=1
    [[ -d "$dir" ]] || dir_exists=0

    (
        if [[ "$dry_run" -eq 0 ]]; then
            cd "$dir" || exit 1
        elif [[ "$dir_exists" -eq 1 ]]; then
            cd "$dir" || exit 1
        fi

        if [[ "$dry_run" -eq 1 ]]; then
            echo "[dry-run] git init${branch:+ -b $branch} (in $dir)"
        else
            if [[ -n "$branch" ]]; then
                git init -b "$branch" || exit 1
            else
                git init || exit 1
            fi
        fi

        _git_init_apply_config "$dry_run" || exit 1

        if [[ -n "$remote" ]]; then
            if [[ "$dry_run" -eq 1 ]]; then
                echo "[dry-run] set remote origin -> $remote"
            elif git remote get-url origin >/dev/null 2>&1; then
                git remote set-url origin "$remote" || exit 1
            else
                git remote add origin "$remote" || exit 1
            fi
        fi

        if [[ "$dry_run" -eq 1 ]]; then
            [[ "$dir_exists" -eq 1 && -d tmp ]] || echo "[dry-run] mkdir -p tmp/"
            [[ "$dir_exists" -eq 1 && -f .env ]] || echo "[dry-run] touch .env"
            [[ "$dir_exists" -eq 1 && -f .env.example ]] || echo "[dry-run] touch .env.example"
        else
            mkdir -p tmp/ || exit 1
            touch .env .env.example || exit 1
        fi

        if [[ "$dry_run" -eq 1 && "$dir_exists" -eq 0 ]]; then
            echo "[dry-run] write .gitignore"
            echo "[dry-run] write .gitattributes"
            echo "[dry-run] write .editorconfig"
            [[ -n "$license" ]] && echo "[dry-run] write LICENSE"
            [[ "$readme" -eq 1 ]] && echo "[dry-run] write README.md"
        else
            _git_init_write_file "$dry_run" "$force" .gitignore _git_init_gitignore "${langs[@]}" || exit 1
            _git_init_write_file "$dry_run" "$force" .gitattributes _git_init_gitattributes || exit 1
            _git_init_write_file "$dry_run" "$force" .editorconfig _git_init_editorconfig || exit 1
            if [[ -n "$license" ]]; then
                _git_init_write_file "$dry_run" "$force" LICENSE _git_init_license "$license" || exit 1
            fi
            if [[ "$readme" -eq 1 ]]; then
                _git_init_write_file "$dry_run" "$force" README.md _git_init_readme "$(basename "$PWD")" || exit 1
            fi
        fi

        if [[ "$hook" -eq 1 ]]; then
            if [[ "$dry_run" -eq 1 && "$dir_exists" -eq 0 ]]; then
                echo "[dry-run] write .git/hooks/pre-commit"
            else
                _git_init_write_file "$dry_run" "$force" .git/hooks/pre-commit _git_init_pre_commit_hook || exit 1
                [[ "$dry_run" -eq 0 ]] && chmod +x .git/hooks/pre-commit
            fi
        fi

        if [[ "$commit" -eq 1 ]]; then
            local -a to_add=(.gitignore .gitattributes .editorconfig .env.example)
            [[ -n "$license" ]] && to_add+=(LICENSE)
            [[ "$readme" -eq 1 ]] && to_add+=(README.md)
            if [[ "$dry_run" -eq 1 ]]; then
                echo "[dry-run] git add ${to_add[*]} && git commit -m 'chore: init'"
            else
                git add -- "${to_add[@]}" || exit 1
                if git diff --cached --quiet; then
                    echo "nothing to commit, skipping initial commit"
                else
                    git commit -m "chore: init" || exit 1
                fi
            fi
        fi
    )
}

cmd_register "git init" git_init "[dir] [options]" "initialize a git repo with config, .gitignore, .gitattributes, and .editorconfig"
cmd_complete "git init" _git_init_complete
