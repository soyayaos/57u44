#!/usr/bin/env bash
# install.sh — installs the `57u44` command for the current user (no root
# needed); safe to re-run, e.g. after moving the repo:
#
#   ~/.local/bin/57u44 -> <repo>/bin/57u44
#       a symlink, so the command always runs this checkout: a `git pull`
#       updates it, and its data (tmp/, .env) stays in the repo
#   Tab-completion, for each of these shells that is installed:
#     bash  linked into bash-completion's user directory (loaded on the
#           first Tab, nothing to edit); without bash-completion, sourced
#           from ~/.bashrc instead
#     zsh   sourced from ~/.zshrc
#     fish  linked into ~/.config/fish/completions/
#
# Lines added to an rc file sit between "# >>> 57u44 >>>" and
# "# <<< 57u44 <<<" and are replaced, not duplicated, on the next run.

set -euo pipefail

ROOT_DIR="$(dirname -- "$(readlink -f -- "${BASH_SOURCE[0]}")")"
BIN_DIR="$HOME/.local/bin"
DATA_HOME="${XDG_DATA_HOME:-$HOME/.local/share}"
CONFIG_HOME="${XDG_CONFIG_HOME:-$HOME/.config}"

RC_BEGIN="# >>> 57u44 >>>"
RC_END="# <<< 57u44 <<<"

# _link SRC DST — makes DST a symlink to SRC, creating DST's directory. An
# existing symlink is replaced; a real file at DST is left alone (it isn't
# ours to overwrite) and the install fails.
_link() {
    local src="$1" dst="$2"

    if [[ -e "$dst" && ! -L "$dst" ]]; then
        echo "install.sh: $dst already exists and is not a symlink; remove it and re-run" >&2
        return 1
    fi

    mkdir -p "$(dirname -- "$dst")"
    ln -sfn "$src" "$dst"
    echo "linked $dst -> $src"
}

# _rc_block FILE LINE — makes FILE end with LINE wrapped in the 57u44
# markers, replacing an earlier 57u44 block. FILE isn't touched if the
# block is already there as is; it's created if missing. A symlinked rc
# file (dotfiles repo) is edited in place, not replaced by a copy.
_rc_block() {
    local rc="$1" line="$2" current=""

    if [[ -f "$rc" ]]; then
        current=$(sed -n "/^$RC_BEGIN\$/,/^$RC_END\$/p" "$rc")
        if [[ "$current" == "$RC_BEGIN"$'\n'"$line"$'\n'"$RC_END" ]]; then
            echo "$rc: already set up"
            return 0
        fi
        [[ -n "$current" ]] && sed -i --follow-symlinks "/^$RC_BEGIN\$/,/^$RC_END\$/d" "$rc"
    fi

    printf '\n%s\n%s\n%s\n' "$RC_BEGIN" "$line" "$RC_END" >> "$rc"
    echo "$rc: added completion for 57u44"
}

# _source_line FILE — an rc line that sources FILE if it still exists (so
# a moved or deleted repo doesn't break the shell's startup).
_source_line() {
    printf '[ -f %q ] && . %q' "$1" "$1"
}

_install_bash() {
    local bash_completion="" f

    for f in /usr/share/bash-completion/bash_completion /etc/bash_completion; do
        [[ -f "$f" ]] && { bash_completion="$f"; break; }
    done

    if [[ -n "$bash_completion" ]]; then
        _link "$ROOT_DIR/completion/57u44.bash" \
            "${BASH_COMPLETION_USER_DIR:-$DATA_HOME/bash-completion}/completions/57u44"
    else
        _rc_block "$HOME/.bashrc" "$(_source_line "$ROOT_DIR/completion/57u44.bash")"
    fi
}

_install_zsh() {
    _rc_block "${ZDOTDIR:-$HOME}/.zshrc" "$(_source_line "$ROOT_DIR/completion/57u44.zsh")"
}

_install_fish() {
    _link "$ROOT_DIR/completion/57u44.fish" "$CONFIG_HOME/fish/completions/57u44.fish"
}

main() {
    local shell installed=()

    _link "$ROOT_DIR/bin/57u44" "$BIN_DIR/57u44"

    for shell in bash zsh fish; do
        command -v "$shell" >/dev/null 2>&1 || continue
        "_install_$shell"
        installed+=("$shell")
    done

    echo
    echo "57u44 installed; Tab-completion for: ${installed[*]:-none}"

    if [[ ":$PATH:" != *":$BIN_DIR:"* ]]; then
        echo "note: $BIN_DIR is not in PATH yet; on most distros ~/.profile adds it"
        echo "      at the next login, or add it yourself: export PATH=\"\$HOME/.local/bin:\$PATH\""
    fi

    echo "Open a new shell (or re-read its rc file) for Tab-completion to take effect."
}

main "$@"
