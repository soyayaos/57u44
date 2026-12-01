#!/usr/bin/env bash
# mod/dev/zig.sh — 57u44 `dev zig install-zvm`: installs zvm (Zig Version
# Manager) via https://www.zvm.app/install.sh.

_DEV_ZVM_INSTALL_URL="${DEV_ZVM_INSTALL_URL:-https://www.zvm.app/install.sh}"

# _dev_zig_install_zvm_complete PREV CUR — Tab-completion for `dev zig install-zvm`.
_dev_zig_install_zvm_complete() {
    printf '%s\n' --dry-run -h --help
}

# dev_zig_install_zvm [--dry-run] — downloads and runs zvm's install.sh.
dev_zig_install_zvm() {
    local dry_run=0

    while (( $# > 0 )); do
        case "$1" in
            -h|--help)
                echo "usage: dev zig install-zvm [--dry-run]" >&2
                return 0
                ;;
            --dry-run)
                dry_run=1
                shift
                ;;
            *)
                echo "57u44: unknown option: $1" >&2
                echo "usage: dev zig install-zvm [--dry-run]" >&2
                return 1
                ;;
        esac
    done

    if [[ "$dry_run" -eq 1 ]]; then
        echo "[dry-run] curl -fsSL --max-time 60 $_DEV_ZVM_INSTALL_URL | bash"
        return 0
    fi

    if ! command -v curl >/dev/null 2>&1; then
        echo "57u44: curl not found" >&2
        return 1
    fi

    echo "downloading and running: $_DEV_ZVM_INSTALL_URL"
    if ! curl -fsSL --max-time 60 "$_DEV_ZVM_INSTALL_URL" | bash; then
        echo "57u44: zvm installation failed" >&2
        return 1
    fi
}

cmd_register "dev zig install-zvm" dev_zig_install_zvm "[--dry-run]" "install zvm (Zig Version Manager) via zvm.app"
cmd_complete "dev zig install-zvm" _dev_zig_install_zvm_complete
