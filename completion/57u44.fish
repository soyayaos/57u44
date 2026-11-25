# completion/57u44.fish — Tab-completion of the `57u44` command for fish;
# install.sh links it into ~/.config/fish/completions/, where fish loads it
# on the first Tab after `57u44`. The candidates come from
# `57u44 __complete`, i.e. from the same command registry as in the REPL,
# so nothing here changes when a command is added.

function __57u44_complete
    # Words before the one being completed, without "57u44" itself
    # (-x is fish 4's name for -o, which older fish only knows).
    set -l words (commandline -xpc 2>/dev/null; or commandline -opc)
    set -e words[1]
    command 57u44 __complete (count $words) $words (commandline -ct) 2>/dev/null
end

complete -c 57u44 -f -a '(__57u44_complete)'
