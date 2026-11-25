# completion/57u44.bash — Tab-completion of the `57u44` command for bash.
# install.sh links it into bash-completion's user directory (loaded on the
# first Tab after `57u44`), or sources it from ~/.bashrc when bash-completion
# isn't installed. The candidates come from `57u44 __complete`, i.e. from
# the same command registry as in the REPL, so nothing here changes when a
# command is added.

_57u44() {
    local line="${COMP_LINE:0:COMP_POINT}" token="${COMP_WORDS[COMP_CWORD]}"
    local cur="" prefix="" cand
    local -a words
    COMPREPLY=()

    # The words are split from the line itself, as the REPL does, not
    # taken from COMP_WORDS: bash cuts words at "=" and ":" (COMP_WORDBREAKS),
    # which would break completers that see "--profile=mi" as one word.
    read -r -a words <<<"$line"
    local cword="${#words[@]}"
    if [[ -n "$line" && "$line" != *[[:space:]] ]]; then
        cword=$((cword - 1))
        cur="${words[cword]}"
    fi
    (( cword > 0 )) || return 0

    # bash replaces only its own last word (the text after the last "=" or
    # ":"), so that part is all that goes back into COMPREPLY.
    [[ "$cur" == *"$token" ]] && prefix="${cur%"$token"}"

    while IFS= read -r cand; do
        [[ -n "$cand" && "$cand" == "$cur"* ]] && COMPREPLY+=("${cand#"$prefix"}")
    done < <(command 57u44 __complete "$((cword - 1))" "${words[@]:1}" 2>/dev/null)
}

complete -F _57u44 57u44
