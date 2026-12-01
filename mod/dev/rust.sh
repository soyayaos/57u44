#!/usr/bin/env bash
# mod/dev/rust.sh — 57u44 Rust toolchain installation via rustup.
#
# Requires curl. The rustup installer is interactive (it asks to confirm
# or customize the installation) and reads its answers from /dev/tty when
# piped into sh, so it works fine from inside the REPL.

RUSTUP_INIT_URL="${RUSTUP_INIT_URL:-https://sh.rustup.rs}"

# rust_install [ARGS...] — installs Rust the official way:
#   curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh
# Any ARGS are passed on to rustup-init (e.g. -y for a non-interactive
# install with defaults). The current process's PATH is not touched, so
# cargo/rustc become available in new terminals (or after
# `source ~/.cargo/env`).
rust_install() {
    local cargo_bin="${CARGO_HOME:-$HOME/.cargo}/bin"

    if ! command -v curl >/dev/null 2>&1; then
        echo "57u44: curl not found" >&2
        return 1
    fi

    echo "downloading and running the rustup installer from $RUSTUP_INIT_URL..."
    if ! curl --proto '=https' --tlsv1.2 -sSf "$RUSTUP_INIT_URL" | sh -s -- "$@"; then
        echo "57u44: rustup installation failed" >&2
        return 1
    fi

    if [[ -x "$cargo_bin/rustc" && -x "$cargo_bin/cargo" ]]; then
        echo "installed: $("$cargo_bin/rustc" --version), $("$cargo_bin/cargo" --version)"
        echo "to use it in the current shell: source \"\$HOME/.cargo/env\""
    fi
}

# Command-line options of rustup-init (the binary that sh.rustup.rs
# downloads and runs), per its --help as of rustup-init 1.29.1. Used for
# REPL tab-completion of `dev rust install ...`. The value lists are the
# well-known names, not everything rustup accepts.
RUSTUP_INIT_OPTS=(
    -v --verbose -q --quiet -y --yes
    --default-host --default-toolchain --profile
    -c --component -t --target
    --no-update-default-toolchain --no-modify-path
    -h --help -V --version
)
RUSTUP_INIT_PROFILES=(minimal default complete)
RUSTUP_INIT_TOOLCHAINS=(stable beta nightly none)
RUSTUP_INIT_COMPONENTS=(
    rustfmt clippy rust-src rust-docs rust-analyzer llvm-tools miri
    rust-std cargo rustc
)
RUSTUP_INIT_TARGETS=(
    x86_64-unknown-linux-gnu aarch64-unknown-linux-gnu
    x86_64-unknown-linux-musl aarch64-unknown-linux-musl
    armv7-unknown-linux-gnueabihf riscv64gc-unknown-linux-gnu
    x86_64-apple-darwin aarch64-apple-darwin
    x86_64-pc-windows-gnu x86_64-pc-windows-msvc
    wasm32-unknown-unknown wasm32-wasip1
)

# _rust_install_values OPT — prints the values to offer after rustup-init
# option OPT, one per line; nothing if OPT doesn't take a value.
_rust_install_values() {
    case "$1" in
        --profile)           printf '%s\n' "${RUSTUP_INIT_PROFILES[@]}" ;;
        --default-toolchain) printf '%s\n' "${RUSTUP_INIT_TOOLCHAINS[@]}" ;;
        --default-host)      printf '%s\n' "${RUSTUP_INIT_TARGETS[@]}" ;;
        -c|--component)      printf '%s\n' "${RUSTUP_INIT_COMPONENTS[@]}" ;;
        -t|--target)         printf '%s\n' "${RUSTUP_INIT_TARGETS[@]}" ;;
    esac
}

# rust_install_completions PREV CUR — prints, one per line, the
# completions for the word CUR of a `dev rust install ...` line whose previous
# word is PREV: values when PREV is an option that takes one (or CUR is
# in --opt=value form; a comma-separated list like -c a,b completes its
# last item), rustup-init's options otherwise.
rust_install_completions() {
    local prev="${1:-}" cur="${2:-}" opt prefix="" values v

    if [[ "$cur" == --*=* ]]; then
        opt="${cur%%=*}"
        prefix="$opt="
        cur="${cur#*=}"
    else
        opt="$prev"
    fi

    values=$(_rust_install_values "$opt")
    if [[ -z "$values" ]]; then
        printf '%s\n' "${RUSTUP_INIT_OPTS[@]}"
        return
    fi

    [[ "$cur" == *,* ]] && prefix+="${cur%,*},"
    while IFS= read -r v; do
        printf '%s%s\n' "$prefix" "$v"
    done <<<"$values"
}

cmd_register "dev rust install" rust_install "[args]" "install Rust via rustup (args go to rustup-init, e.g. -y)"
cmd_complete "dev rust install" rust_install_completions
