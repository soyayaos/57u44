# completion/57u44.zsh — Tab-completion of the `57u44` command for zsh;
# install.sh adds a line to ~/.zshrc that sources it. The candidates come
# from `57u44 __complete`, i.e. from the same command registry as in the
# REPL, so nothing here changes when a command is added.

_57u44() {
    local -a candidates
    candidates=(${(f)"$(command 57u44 __complete $(( CURRENT - 2 )) "${(@)words[2,CURRENT]}" 2>/dev/null)"})
    compadd -a candidates
}

# compdef only exists once the completion system is initialized; a ~/.zshrc
# that never calls compinit gets it initialized here.
if (( ! $+functions[compdef] )); then
    autoload -Uz compinit && compinit
fi
compdef _57u44 57u44
