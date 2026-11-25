#!/usr/bin/env bash
# lib/repl.sh — 57u44 interactive prompt: reads command lines and runs
# them through the command registry (lib/cmd.sh), with Tab-completion and
# persistent history. Registers the built-in commands help and exit/quit;
# every other command comes from a module under mod/.
#
# Requires lib/cache.sh (CACHE_DIR, for the history file) and lib/cmd.sh.

_REPL_EXIT=0

# _repl_exit — handler of exit/quit: ends the loop in repl_run.
_repl_exit() {
    _REPL_EXIT=1
}

cmd_register help cmd_help "" "show this list"
# exit/quit are registered by repl_run: outside the prompt (a one-shot
# `57u44 <command>` from the shell) they mean nothing, so they're kept
# out of 'help' and of the shell's Tab-completion there.

# Tab-completion for the REPL's command grammar.
#
# `complete -D` (bash's normal way to hook Tab) only fires for an
# *interactive* shell; 57u44.sh is a plain `#!/usr/bin/env bash` program
# run non-interactively, so `read -e`'s readline never gets there.
# `bind -x` works regardless: it runs a shell function on a key press and
# lets it rewrite the line directly via READLINE_LINE / READLINE_POINT,
# which does work in a non-interactive script.

# _repl_tab — bound to Tab; completes the word under the cursor using
# cmd_completions. A single match is filled in (with a trailing space);
# multiple matches fill in their longest common prefix and, if that adds
# nothing new, are listed below the prompt instead.
_repl_tab() {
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
    done < <(cmd_completions "$cword" "${words[@]}")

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

# repl_run — runs the prompt until exit/quit or end of input.
repl_run() {
    local line cmd
    local -a args

    cmd_register exit _repl_exit "" "quit (same as 'quit')"
    cmd_register quit _repl_exit

    bind -x '"\t": _repl_tab' 2>/dev/null

    # Command history across sessions (Up/Down in the prompt). `read -e`
    # navigates bash's history list but never adds to it, and a
    # non-interactive script neither loads nor saves a history file on
    # its own, so all three steps are done by hand: load at startup,
    # `history -s` each entered line, `history -a` it to the file right
    # away (so a crash or a second concurrent REPL doesn't lose it).
    # exit/quit aren't saved so that Up lands on the last real command
    # next time.
    HISTFILE="$CACHE_DIR/history"
    HISTSIZE=10000
    HISTFILESIZE=10000
    HISTCONTROL=ignoredups
    history -r "$HISTFILE" 2>/dev/null

    echo "57u44: settings cache ready ($CACHE_DB)"
    echo "Type 'help' for the list of commands, 'exit' to quit."

    while (( ! _REPL_EXIT )); do
        read -e -r -p "57u44> " line || { echo; break; }
        read -r -a args <<<"$line"
        cmd="${args[0]:-}"

        if [[ -n "$cmd" && "$cmd" != exit && "$cmd" != quit ]]; then
            history -s "$line"
            history -a "$HISTFILE"
        fi

        cmd_dispatch "${args[@]}"
    done
}
