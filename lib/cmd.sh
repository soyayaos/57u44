#!/usr/bin/env bash
# lib/cmd.sh — 57u44 command registry.
#
# Every REPL command is registered by the module that implements it (a
# file under mod/, see 57u44.sh), so adding a command never needs a
# change to 57u44.sh, to the REPL, or to any other module: 'help', the
# dispatching of a typed line and Tab-completion are all derived from
# what is registered here.
#
# A command is a path of space-separated words ("docker network new").
# The words before the last one are groups; groups need no registration
# of their own: a group exists while any command lives under it, and its
# subcommands are completed and listed in its "usage: docker network
# <new|list|rm> ..." message automatically.
#
# Usage, at the top level of a module file:
#   cmd_register "docker network rm" docker_network_rm "<CIDR>" "remove a docker network"
#   cmd_complete "docker network rm" cache_docker_network_subnets 1
#
# A handler gets the words typed after the command path as "$@" and is
# itself responsible for checking them (and printing its own usage).

declare -gA _CMD_HANDLER=() _CMD_ARGS=() _CMD_DESC=() _CMD_GROUP=()
declare -gA _CMD_COMPLETER=() _CMD_COMPLETE_ARGN=()
declare -ga _CMD_ORDER=()

# _cmd_norm PATH — prints PATH with runs of whitespace collapsed to
# single spaces and no leading/trailing space.
_cmd_norm() {
    local -a words
    read -r -a words <<<"$1"
    printf '%s' "${words[*]}"
}

# cmd_register PATH HANDLER [ARGS] [DESCRIPTION] — adds the command PATH
# (e.g. "docker network new"), run as `HANDLER WORD...` with the words
# typed after PATH. ARGS (e.g. "[CIDR]") and DESCRIPTION make up its
# line in 'help'; without a DESCRIPTION the command is left out of
# 'help' but still runs and completes (meant for aliases). In 'help',
# commands are grouped under the mod/ subfolder of the file that
# registered them.
cmd_register() {
    local path handler="$2" args="${3:-}" desc="${4:-}" src rel group=""
    path=$(_cmd_norm "$1")

    if [[ -z "$path" || -z "$handler" ]]; then
        echo "57u44: cmd_register: a command path and a handler are required (${BASH_SOURCE[1]:-?})" >&2
        return 1
    fi

    if [[ -n "${_CMD_HANDLER[$path]+x}" ]]; then
        echo "57u44: command '$path' is already registered, ignoring the one from ${BASH_SOURCE[1]:-?}" >&2
        return 1
    fi

    src="${BASH_SOURCE[1]:-}"
    rel="${src#"${MOD_DIR:-}/"}"
    if [[ -n "${MOD_DIR:-}" && "$rel" != "$src" ]]; then
        if [[ "$rel" == */* ]]; then
            group="${rel%%/*}"
        else
            group="${rel%.sh}"
        fi
    fi

    _CMD_HANDLER["$path"]="$handler"
    _CMD_ARGS["$path"]="$args"
    _CMD_DESC["$path"]="$desc"
    _CMD_GROUP["$path"]="$group"
    _CMD_ORDER+=("$path")
}

# cmd_complete PATH FUNC [ARGN] — Tab-completion for the arguments of the
# registered command PATH: `FUNC PREV CUR` prints the candidates, one per
# line (PREV is the word before the one being completed, CUR the partial
# word itself; most completers can ignore both, since the REPL keeps only
# the candidates that start with CUR). With ARGN (1-based), FUNC is used
# only for that argument; without it, for every argument.
cmd_complete() {
    local path
    path=$(_cmd_norm "$1")

    if [[ -z "${_CMD_HANDLER[$path]+x}" ]]; then
        echo "57u44: cmd_complete: unknown command '$path' (register it first, ${BASH_SOURCE[1]:-?})" >&2
        return 1
    fi

    _CMD_COMPLETER["$path"]="$2"
    _CMD_COMPLETE_ARGN["$path"]="${3:-}"
}

# _cmd_is_node PATH — succeeds if PATH is a registered command or a group
# (a prefix, on a word boundary, of a registered command).
_cmd_is_node() {
    local p
    for p in "${_CMD_ORDER[@]}"; do
        [[ "$p" == "$1" || "$p" == "$1 "* ]] && return 0
    done
    return 1
}

# _cmd_children PREFIX — prints, in registration order and one per line,
# the distinct words that follow PREFIX in registered command paths (the
# top-level words if PREFIX is empty).
_cmd_children() {
    local prefix="$1" p rest w
    local -A seen=()

    for p in "${_CMD_ORDER[@]}"; do
        if [[ -z "$prefix" ]]; then
            rest="$p"
        elif [[ "$p" == "$prefix "* ]]; then
            rest="${p#"$prefix "}"
        else
            continue
        fi
        w="${rest%% *}"
        [[ -n "${seen[$w]+x}" ]] && continue
        seen["$w"]=1
        printf '%s\n' "$w"
    done
}

# _cmd_resolve MAX WORD... — walks WORD... (at most MAX of them) down the
# command tree as deep as it goes and prints "<depth> <path>": how many
# words were consumed and the deepest command or group they name (empty
# path if even the first word is unknown).
_cmd_resolve() {
    local max="$1" path="" cand i=0
    shift
    local -a words=("$@")

    while (( i < max && i < ${#words[@]} )); do
        cand="${path:+$path }${words[i]}"
        _cmd_is_node "$cand" || break
        path="$cand"
        i=$((i + 1))
    done

    printf '%s %s' "$i" "$path"
}

# cmd_dispatch WORD... — runs the command named by the leading WORDs with
# the remaining ones as its arguments; for a bare or unknown group or an
# unknown command, prints a usage/error message instead. Returns the
# handler's status (1 for those messages, 0 for an empty line).
cmd_dispatch() {
    local -a words=("$@") kids
    local resolved depth path handler

    (( ${#words[@]} == 0 )) && return 0

    resolved=$(_cmd_resolve "${#words[@]}" "${words[@]}")
    depth="${resolved%% *}"
    path="${resolved#* }"

    if [[ -z "$path" ]]; then
        echo "unknown command: ${words[0]} (see 'help')" >&2
        return 1
    fi

    if [[ -n "${_CMD_HANDLER[$path]+x}" ]]; then
        handler="${_CMD_HANDLER[$path]}"
        if ! declare -F "$handler" >/dev/null; then
            echo "57u44: command '$path': handler $handler is not defined" >&2
            return 1
        fi
        "$handler" "${words[@]:depth}"
        return
    fi

    if (( depth < ${#words[@]} )); then
        echo "unknown subcommand: $path ${words[depth]}" >&2
    else
        mapfile -t kids < <(_cmd_children "$path")
        echo "usage: $path <$(IFS='|'; echo "${kids[*]}")> ..." >&2
    fi
    return 1
}

# cmd_completions CWORD WORD... — prints, one per line, the completion
# candidates for the word at index CWORD of a line made of WORD... (the
# word at CWORD, if present, is the partial one being completed):
# subcommands while the line is still inside a group, the command's own
# completer (see cmd_complete) once it is past a command's path.
cmd_completions() {
    local cword="$1" resolved depth path completer argn want prev="" cur
    shift
    local -a words=("$@")

    resolved=$(_cmd_resolve "$cword" "${words[@]}")
    depth="${resolved%% *}"
    path="${resolved#* }"

    (( depth == cword )) && _cmd_children "$path"

    [[ -n "$path" ]] || return 0
    completer="${_CMD_COMPLETER[$path]:-}"
    [[ -n "$completer" ]] || return 0

    argn=$(( cword - depth + 1 ))
    want="${_CMD_COMPLETE_ARGN[$path]:-}"
    [[ -n "$want" && "$want" != "$argn" ]] && return 0

    (( cword > 0 )) && prev="${words[cword-1]}"
    cur="${words[cword]:-}"
    "$completer" "$prev" "$cur"
}

# cmd_help — prints every registered command that has a description:
# core commands first, then one section per mod/ subfolder, each sorted
# by command path, with the descriptions aligned in one column.
cmd_help() {
    local p line group desc width=0 last=$'\x01'
    local -a rows=()

    for p in "${_CMD_ORDER[@]}"; do
        [[ -n "${_CMD_DESC[$p]}" ]] || continue
        line="$p${_CMD_ARGS[$p]:+ ${_CMD_ARGS[$p]}}"
        (( ${#line} > width )) && width=${#line}
        # \x1f (not a tab) as the separator: the core group is an empty
        # leading field, and read would swallow it if it were IFS whitespace.
        rows+=("${_CMD_GROUP[$p]}"$'\x1f'"$line"$'\x1f'"${_CMD_DESC[$p]}")
    done

    echo "Commands:"
    while IFS=$'\x1f' read -r group line desc; do
        if [[ "$group" != "$last" ]]; then
            [[ -n "$group" ]] && printf '\n%s:\n' "$group"
            last="$group"
        fi
        printf '  %-*s  %s\n' "$width" "$line" "$desc"
    done < <(printf '%s\n' "${rows[@]}" | LC_ALL=C sort -t $'\x1f' -k1,1 -k2,2)
}
