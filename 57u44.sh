#!/usr/bin/env bash
# 57u44 — entry point.
#
# On startup, initializes the settings cache in SQLite
# ($HOME/.cache/57u44/settings.db, see lib/cache.sh) and starts a
# simple REPL for viewing/editing settings while the rest of the
# service is not implemented yet.

set -uo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" >/dev/null 2>&1 && pwd -P)"
# shellcheck source=lib/cache.sh
source "$SCRIPT_DIR/lib/cache.sh"
# shellcheck source=lib/docker.sh
source "$SCRIPT_DIR/lib/docker.sh"
# shellcheck source=lib/wh_ch520.sh
source "$SCRIPT_DIR/lib/wh_ch520.sh"
# shellcheck source=lib/rust.sh
source "$SCRIPT_DIR/lib/rust.sh"

cache_init || exit 1

# Tab-completion for the REPL's command grammar.
#
# `complete -D` (bash's normal way to hook Tab) only fires for an
# *interactive* shell; this script is a plain `#!/usr/bin/env bash`
# program run non-interactively, so `read -e`'s readline never gets
# there. `bind -x` works regardless: it runs a shell function on a key
# press and lets it rewrite the line directly via READLINE_LINE /
# READLINE_POINT, which does work in a non-interactive script.

# _57u44_complete_opts CWORD WORD... — prints, one per line, the valid
# completions for position CWORD given all the words on the line so far
# (the WORD at index CWORD, if present, is the partial one being
# completed).
_57u44_complete_opts() {
    local cword="$1"
    shift
    local -a words=("$@")
    local w0="${words[0]:-}" w1="${words[1]:-}" w2="${words[2]:-}"
    local cur="${words[cword]:-}" prev=""
    (( cword > 0 )) && prev="${words[cword-1]}"

    # `rust install` takes any number of rustup-init options, so it is
    # completed by position relative to the previous word, not by CWORD.
    if [[ "$w0 $w1" == "rust install" && "$cword" -ge 2 ]]; then
        rust_install_completions "$prev" "$cur"
        return
    fi

    case "$cword" in
        0)
            printf '%s\n' help set get del list clear docker wh-ch520 rust exit quit
            ;;
        1)
            case "$w0" in
                get|del) cache_keys ;;
                docker) printf '%s\n' network install ps restart shell port ;;
                wh-ch520) printf '%s\n' rec list ;;
                rust) printf '%s\n' install ;;
            esac
            ;;
        2)
            case "$w0 $w1" in
                "docker network") printf '%s\n' new list rm ;;
                "docker install") printf '%s\n' pg forgejo mattermost postfix ;;
                "docker ps") cache_docker_network_subnets ;;
                "docker restart") cache_docker_container_names ;;
                "docker shell") cache_docker_container_names ;;
                "docker port") cache_docker_container_names ;;
            esac
            ;;
        3)
            if [[ "$w0 $w1 $w2" == "docker network rm" ]]; then
                cache_docker_network_subnets
            fi
            ;;
    esac
}

# _57u44_tab — bound to Tab; completes the word under the cursor using
# _57u44_complete_opts. A single match is filled in (with a trailing
# space); multiple matches fill in their longest common prefix and, if
# that adds nothing new, are listed below the prompt instead.
_57u44_tab() {
    local line="${READLINE_LINE:0:$READLINE_POINT}" cur
    local -a words
    read -r -a words <<<"$line"

    local cword="${#words[@]}"
    if [[ "$line" != *" " && "$line" != "" ]]; then
        cword=$((cword - 1))
        cur="${words[-1]}"
    else
        cur=""
    fi

    local -a matches=()
    local opt
    while IFS= read -r opt; do
        [[ -n "$opt" && "$opt" == "$cur"* ]] && matches+=("$opt")
    done < <(_57u44_complete_opts "$cword" "${words[@]}")

    (( ${#matches[@]} == 0 )) && return

    local common="${matches[0]}" m
    for m in "${matches[@]:1}"; do
        while [[ "$m" != "$common"* ]]; do
            common="${common%?}"
        done
    done

    local prefix="${line%"$cur"}"
    if (( ${#matches[@]} == 1 )); then
        READLINE_LINE="${READLINE_LINE:0:${#prefix}}${common} ${READLINE_LINE:$READLINE_POINT}"
        READLINE_POINT=$(( ${#prefix} + ${#common} + 1 ))
    elif [[ "$common" != "$cur" ]]; then
        READLINE_LINE="${READLINE_LINE:0:${#prefix}}${common}${READLINE_LINE:$READLINE_POINT}"
        READLINE_POINT=$(( ${#prefix} + ${#common} ))
    else
        printf '\n%s\n' "${matches[*]}"
    fi
}
bind -x '"\t": _57u44_tab' 2>/dev/null

# Command history across sessions (Up/Down in the prompt). `read -e`
# navigates bash's history list but never adds to it, and a
# non-interactive script neither loads nor saves a history file on its
# own, so all three steps are done by hand: load at startup, `history -s`
# each entered line, `history -a` it to the file right away (so a crash
# or a second concurrent REPL doesn't lose it). exit/quit aren't saved
# so that Up lands on the last real command next time.
HISTFILE="$CACHE_DIR/history"
HISTSIZE=10000
HISTFILESIZE=10000
HISTCONTROL=ignoredups
history -r "$HISTFILE" 2>/dev/null

echo "57u44: settings cache ready ($CACHE_DB)"
echo "Type 'help' for the list of commands, 'exit' to quit."

while true; do
    read -e -r -p "57u44> " line || { echo; break; }
    read -r -a args <<<"$line"
    cmd="${args[0]:-}"

    if [[ -n "$cmd" && "$cmd" != exit && "$cmd" != quit ]]; then
        history -s "$line"
        history -a "$HISTFILE"
    fi

    case "$cmd" in
        "")
            ;;
        help)
            cat <<'EOF'
Commands:
  set <key> <value...>      save a setting
  get <key>                  show a value
  del <key>                  delete a setting
  list                       show all settings
  clear                      delete all settings
  docker network new [CIDR]     create a docker network
  docker network list           list known docker networks
  docker network rm <CIDR>      remove a docker network
  docker install <service> [v]  install a service (asks which network, picks a fixed free IP)
  docker ps [CIDR]               list networks and their containers (all networks if omitted)
  docker restart <name>          recreate a docker container (picks up .env changes)
  docker shell <name>            open a shell in a docker container (auto-detects bash/sh)
  docker port <name>             list a docker container's published ports
  wh-ch520 rec [device]          record a call (mic + call audio); Ctrl+C to stop
  wh-ch520 list                  list connected audio devices (cards/sinks/sources)
  rust install [args]            install Rust via rustup (args go to rustup-init, e.g. -y)
  exit | quit                   quit
EOF
            ;;
        docker)
            case "${args[1]:-}" in
                network)
                    case "${args[2]:-}" in
                        new)
                            docker_network_new "${args[3]:-}"
                            ;;
                        list)
                            cache_docker_network_list
                            ;;
                        rm)
                            docker_network_rm "${args[3]:-}"
                            ;;
                        "")
                            echo "usage: docker network <new|list|rm> ..." >&2
                            ;;
                        *)
                            echo "unknown subcommand: docker network ${args[2]}" >&2
                            ;;
                    esac
                    ;;
                install)
                    docker_install "${args[2]:-}" "${args[3]:-}"
                    ;;
                ps)
                    docker_ps "${args[2]:-}"
                    ;;
                restart)
                    docker_restart "${args[2]:-}"
                    ;;
                shell)
                    docker_shell "${args[2]:-}"
                    ;;
                port)
                    docker_port "${args[2]:-}"
                    ;;
                "")
                    echo "usage: docker <network|install|ps|restart|shell|port> ..." >&2
                    ;;
                *)
                    echo "unknown subcommand: docker ${args[1]}" >&2
                    ;;
            esac
            ;;
        wh-ch520)
            case "${args[1]:-}" in
                rec)
                    wh_ch520_rec "${args[2]:-}"
                    ;;
                list)
                    wh_ch520_list
                    ;;
                "")
                    echo "usage: wh-ch520 <rec|list> ..." >&2
                    ;;
                *)
                    echo "unknown subcommand: wh-ch520 ${args[1]}" >&2
                    ;;
            esac
            ;;
        rust)
            case "${args[1]:-}" in
                install)
                    rust_install "${args[@]:2}"
                    ;;
                "")
                    echo "usage: rust <install> ..." >&2
                    ;;
                *)
                    echo "unknown subcommand: rust ${args[1]}" >&2
                    ;;
            esac
            ;;
        set)
            key="${args[1]:-}"
            value="${args[*]:2}"
            if [[ -z "$key" ]]; then
                echo "usage: set <key> <value...>" >&2
            else
                cache_set "$key" "$value"
            fi
            ;;
        get)
            key="${args[1]:-}"
            if [[ -z "$key" ]]; then
                echo "usage: get <key>" >&2
            else
                cache_get "$key"
            fi
            ;;
        del)
            key="${args[1]:-}"
            if [[ -z "$key" ]]; then
                echo "usage: del <key>" >&2
            else
                cache_del "$key"
            fi
            ;;
        list)
            cache_list
            ;;
        clear)
            cache_clear
            ;;
        exit|quit)
            break
            ;;
        *)
            echo "unknown command: $cmd (see 'help')" >&2
            ;;
    esac
done
