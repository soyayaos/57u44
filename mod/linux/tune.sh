#!/usr/bin/env bash
# mod/linux/tune.sh — 57u44 `linux tune [ws|server]`: system settings
# that depend on what the machine is for. Tells a workstation ("ws")
# from a server by whether it has a graphical desktop (see
# _linux_tune_detect), or takes the environment given on the command
# line, then applies the "common" settings, those of the environment and
# those of every program found on the machine.
#
# The settings of an environment live in mod/linux/tune/<env>.sh
# (common, ws, server), each defining one optional hook:
#
#   _linux_tune_<env> — applies the environment's settings; without it the
#                       environment has no settings yet
#
# Those of a program, in whatever environment, live in
# mod/linux/tune/app/<app>.sh, which defines two functions:
#
#   _linux_tune_app_<app>_find — prints what of the program is installed
#                                here, one line each ("LibreWolf",
#                                "Firefox (flatpak)", ...), nothing if it
#                                isn't; its presence is what makes <app>
#                                known to `linux tune`
#   _linux_tune_app_<app>      — applies the program's settings; run only
#                                when _find printed something
#
# A hook runs every command that changes something through _linux_run
# (as the current user), _linux_root (as root), _linux_root_write (writes
# a file as root) or _linux_pkg_install (mod/linux/distro.sh), so that
# --dry-run shows them instead; one that writes files itself must check
# LINUX_INIT_DRY_RUN. `linux tune` is meant to be re-run, so a hook must
# be safe to repeat (a drop-in file overwritten as a whole, ln -sf,
# mkdir -p, ...). The distro is already detected when hooks run:
# linux_distro_is and LINUX_DISTRO_* are there for distro-specific steps,
# LINUX_TUNE_ENV (ws or server) for environment-specific ones.

# The environments _linux_tune_detect chooses between; "common" is
# applied before either.
LINUX_TUNE_ENVS=(ws server)

# _linux_tune_detect — prints "ENV REASON": ws if the machine has a
# graphical desktop, server otherwise, and what showed it. A desktop is:
#
#   - an enabled display manager (the display-manager.service alias that
#     gdm, lightdm, sddm, ... set up when enabled; not when it is masked,
#     i.e. links to /dev/null, or left dangling by an uninstall), or
#   - installed desktop sessions (/usr/share/xsessions or
#     /usr/share/wayland-sessions: a desktop started with startx, or
#     before a display manager is enabled), or
#   - a running X11/Wayland session (the one 57u44 runs in).
#
# systemd's default target isn't used: Debian and Ubuntu boot into
# graphical.target even with no desktop at all.
_linux_tune_detect() {
    local dm="/etc/systemd/system/display-manager.service" target name dir file

    # -e follows the link, so a dangling one doesn't count.
    if [[ -e "$dm" ]]; then
        target=$(readlink "$dm")
        if [[ "$target" != /dev/null ]]; then
            name="${target##*/}"
            echo "ws display manager ${name%.service} is enabled"
            return 0
        fi
    fi

    for dir in /usr/share/xsessions /usr/share/wayland-sessions; do
        for file in "$dir"/*.desktop; do
            [[ -e "$file" ]] || continue
            echo "ws desktop session ${file##*/} is installed"
            return 0
        done
    done

    case "${XDG_SESSION_TYPE:-}" in
        x11|wayland)
            echo "ws running in a $XDG_SESSION_TYPE session"
            return 0
            ;;
    esac

    echo "server no display manager, desktop sessions or graphical session"
}

# _linux_tune_chassis — prints the chassis systemd reports (laptop,
# desktop, server, vm, container, ...), or nothing if it can't tell;
# shown for reference only, it doesn't decide the environment.
_linux_tune_chassis() {
    hostnamectl chassis 2>/dev/null
}

# _linux_tune_apps — prints the programs `linux tune` has settings for
# (those with a _linux_tune_app_<app>_find function), one per line, sorted.
_linux_tune_apps() {
    local fn
    while read -r _ _ fn; do
        [[ "$fn" =~ ^_linux_tune_app_(.+)_find$ ]] && printf '%s\n' "${BASH_REMATCH[1]}"
    done < <(declare -F)
}

# linux_flatpak_has ID — succeeds if the flatpak app ID (e.g.
# org.mozilla.firefox) is installed, system-wide or for the current user;
# looks at flatpak's directories, so flatpak itself needn't be on PATH.
linux_flatpak_has() {
    [[ -d "/var/lib/flatpak/app/$1" || -d "$HOME/.local/share/flatpak/app/$1" ]]
}

# _linux_tune_usage — prints the usage of `linux tune`.
_linux_tune_usage() {
    echo "usage: linux tune [ws|server] [--dry-run]" >&2
    echo "without an environment, ws or server is detected (a graphical desktop means ws)" >&2
}

# linux_tune [ENV] [--dry-run] — `linux tune`: detects the distro and the
# environment (or takes ENV), then runs the hooks of "common", of the
# environment and of each program that is installed. A failed hook
# doesn't stop the next one; the failures are listed at the end.
# --dry-run (-n) only prints what would be run.
linux_tune() {
    local arg env="" detected reason chassis p app list
    local LINUX_INIT_DRY_RUN=0 LINUX_TUNE_ENV=""
    local -a failed=() found=() apps=()

    for arg in "$@"; do
        case "$arg" in
            -n|--dry-run) LINUX_INIT_DRY_RUN=1 ;;
            -*)
                echo "57u44: unknown option: $arg" >&2
                _linux_tune_usage
                return 1
                ;;
            *)
                if [[ " ${LINUX_TUNE_ENVS[*]} " != *" $arg "* ]]; then
                    echo "57u44: unknown environment: $arg" >&2
                    _linux_tune_usage
                    return 1
                fi
                if [[ -n "$env" && "$env" != "$arg" ]]; then
                    echo "57u44: one environment at a time: $env or $arg" >&2
                    _linux_tune_usage
                    return 1
                fi
                env="$arg"
                ;;
        esac
    done

    linux_distro_detect || return 1
    chassis=$(_linux_tune_chassis)
    echo "distro: $LINUX_DISTRO_NAME (${LINUX_DISTRO_CHAIN[*]})${chassis:+, chassis: $chassis}"

    read -r detected reason < <(_linux_tune_detect)
    if [[ -z "$env" ]]; then
        env="$detected"
        echo "env: $env ($reason)"
    elif [[ "$env" == "$detected" ]]; then
        echo "env: $env (given; detected too: $reason)"
    else
        echo "env: $env (given; detected $detected: $reason)"
    fi
    # shellcheck disable=SC2034  # read by the hooks (mod/linux/tune/)
    LINUX_TUNE_ENV="$env"

    for p in common "$env"; do
        if ! declare -F "_linux_tune_$p" >/dev/null; then
            echo "$p: no settings yet"
            continue
        fi
        echo "$p: applying settings..."
        "_linux_tune_$p" || failed+=("$p")
    done

    # The list is read beforehand, not by a `while read` loop, so that a
    # hook that asks questions reads its answers from the terminal.
    mapfile -t apps < <(_linux_tune_apps)
    for app in "${apps[@]}"; do
        mapfile -t found < <("_linux_tune_app_${app}_find")
        if (( ${#found[@]} == 0 )); then
            echo "$app: not installed, skipped"
            continue
        fi
        printf -v list '%s, ' "${found[@]}"
        echo "$app: found ${list%, }, applying settings..."
        "_linux_tune_app_$app" || failed+=("$app")
    done

    if (( ${#failed[@]} > 0 )); then
        echo "57u44: settings failed for: ${failed[*]}" >&2
        return 1
    fi

    if (( LINUX_INIT_DRY_RUN )); then
        echo "linux tune $env: dry run, nothing changed"
    else
        echo "linux tune $env: done"
    fi
}

# _linux_tune_complete — Tab-completion for `linux tune`: the
# environments and the option, at any position.
_linux_tune_complete() {
    printf '%s\n' "${LINUX_TUNE_ENVS[@]}" --dry-run
}

cmd_register "linux tune" linux_tune "[ws|server] [--dry-run]" \
    "detect ws or server, apply common + its settings (--dry-run)"
cmd_complete "linux tune" _linux_tune_complete
