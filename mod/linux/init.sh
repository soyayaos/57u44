#!/usr/bin/env bash
# mod/linux/init.sh — 57u44 `linux init <profile...>`: first-time setup
# of a Linux machine — upgrades the system and installs the profiles'
# packages with the distro's own package manager (detected automatically,
# see mod/linux/distro.sh), then applies the profiles' settings.
#
# Profiles live in mod/linux/init/<profile>.sh and combine freely
# (`linux init workstation dev`); "common" is the base, always applied
# first. A profile file defines:
#
#   _linux_init_<profile>_packages — prints the package list (format
#                                    below); its presence is what makes
#                                    <profile> known to `linux init`
#   _linux_init_<profile>_prepare  — optional: runs after the system
#                                    upgrade, before any package list is
#                                    installed; for what the rest relies
#                                    on (repositories such as EPEL,
#                                    Docker); says what it does itself,
#                                    as it may do nothing on a distro
#   _linux_init_<profile>_setup    — optional: settings applied after the
#                                    packages
#   _linux_src_<package>           — the recipe of a package built from
#                                    source (from=source in the list),
#                                    see mod/linux/build.sh
#   _linux_after_<package>         — optional, one per package that needs
#                                    it: a script run right after that
#                                    package is installed; <package> is
#                                    the NAME of its list line with every
#                                    character other than A-Z, a-z, 0-9
#                                    and _ replaced by _ (linux-perf ->
#                                    _linux_after_linux_perf)
#
# Hooks run every command that changes something through _linux_run (as
# the current user), _linux_root (as root) or _linux_pkg_install, so that
# --dry-run shows them instead. They run on every `linux init` that
# includes their profile, also when the package was installed before, so
# they must be safe to repeat (ln -sf, mkdir -p, ...).
#
# A new profile is a new file there; nothing here changes.
#
# Package list format, one package per line ("#" starts a comment):
#
#   NAME [KEY=NAME[,NAME...]]... [only=KEY[,KEY...]] [if=CONDITION]
#
# NAME is installed as-is unless a KEY matches this system, where KEY is a
# distro ID (ubuntu, linuxmint, rocky, manjaro, ...) or a family (debian,
# fedora, arch, suse, alpine); the most specific match wins (ID first,
# then the ID_LIKE distros, then the family). The replacement may list
# several packages separated by commas, or be "-" to skip the package
# there. A replacement may also be the https URL of a package file (for
# now a .deb, installed with apt-get along with its dependencies), with
# {arch} standing for this machine's architecture (amd64, arm64, ...);
# it is downloaded once into /var/cache/57u44/downloads.
#
# from=source builds the package from source by its recipe
# (_linux_src_<package>, see mod/linux/build.sh) wherever no KEY gives a
# distro package for it.
#
# only= limits the line to the given distros/families (as linux_distro_is
# matches them); if= to machines where CONDITION holds, one of the
# _linux_if_<condition> checks below (nvidia, xfce). E.g.:
#
#   curl
#   build-essential  fedora=gcc,gcc-c++,make  arch=base-devel  alpine=build-base
#   fd-find          arch=fd  alpine=fd
#   ufw              fedora=-
#   hyperfine        debian=https://example.org/hyperfine_2.0.0_{arch}.deb
#   extrepo          only=debian
#   fakesteak        from=source
#   nvtop            if=nvidia

# LINUX_PCI_DEVICES — where the PCI devices are listed (overridable for tests).
LINUX_PCI_DEVICES="${LINUX_PCI_DEVICES:-/sys/bus/pci/devices}"

# _linux_if_nvidia — an NVIDIA graphics card is present (a PCI device of
# vendor 0x10de in the display controller class 0x03xxxx); read from
# sysfs, so it works before any driver or lspci is installed.
_linux_if_nvidia() {
    local dev vendor class
    for dev in "$LINUX_PCI_DEVICES"/*; do
        [[ -r "$dev/vendor" && -r "$dev/class" ]] || continue
        read -r vendor < "$dev/vendor"
        read -r class < "$dev/class"
        [[ "$vendor" == 0x10de && "$class" == 0x03* ]] && return 0
    done
    return 1
}

# _linux_if_xfce — XFCE is in use or installed: the current session is
# XFCE, an xfce4-session is running (e.g. when run over SSH next to a
# logged-in desktop), or xfce4-session is installed (a machine set up
# before its first graphical login).
_linux_if_xfce() {
    [[ "${XDG_CURRENT_DESKTOP:-}" == *XFCE* ]] && return 0
    pgrep -x xfce4-session >/dev/null 2>&1 && return 0
    command -v xfce4-session >/dev/null 2>&1
}

# _linux_pkg_resolve LINE — prints, one per line, the packages a
# package-list LINE (comment already stripped) stands for on the detected
# distro; nothing if it is skipped there.
_linux_pkg_resolve() {
    local -a words only=()
    local -A override=()
    local name word key cond="" from=""

    read -r -a words <<<"$1"
    name="${words[0]}"

    for word in "${words[@]:1}"; do
        if [[ "$word" != ?*=?* ]]; then
            echo "57u44: ignoring '$word' in package line '$1': expected KEY=NAME" >&2
            continue
        fi
        case "${word%%=*}" in
            only) IFS=, read -r -a only <<<"${word#*=}" ;;
            if)   cond="${word#*=}" ;;
            from) from="${word#*=}" ;;
            *)    override["${word%%=*}"]="${word#*=}" ;;
        esac
    done

    (( ${#only[@]} == 0 )) || linux_distro_is "${only[@]}" || return 0

    if [[ -n "$cond" ]]; then
        if ! declare -F "_linux_if_$cond" >/dev/null; then
            echo "57u44: skipping $name: unknown condition if=$cond" >&2
            return 0
        fi
        if ! "_linux_if_$cond"; then
            echo "  skipping $name: no $cond here" >&2
            return 0
        fi
    fi

    for key in "${LINUX_DISTRO_CHAIN[@]}"; do
        if [[ -n "${override[$key]+x}" ]]; then
            name="${override[$key]}"
            from=""
            break
        fi
    done

    case "$from" in
        "")     ;;
        source) printf 'source:%s\n' "$name"; return 0 ;;
        *)      echo "57u44: ignoring from=$from for $name: only from=source is known" >&2 ;;
    esac

    [[ "$name" == "-" ]] && return 0
    [[ "$name" == *"{arch}"* ]] && name="${name//\{arch\}/$(_linux_deb_arch)}"
    tr ',' '\n' <<<"$name" | grep -v '^$'
}

# _linux_init_packages PROFILE — prints, one line per package of
# PROFILE's list that applies to the detected distro, "NAME PKG...": the
# list line's NAME (which its _linux_after_ hook is named after) and the
# packages it resolves to here.
_linux_init_packages() {
    local fn="_linux_init_${1}_packages" line name
    local -a resolved

    declare -F "$fn" >/dev/null || return 0

    while IFS= read -r line; do
        line="${line%%#*}"
        [[ "$line" =~ [^[:space:]] ]] || continue
        read -r name _ <<<"$line"
        mapfile -t resolved < <(_linux_pkg_resolve "$line")
        (( ${#resolved[@]} > 0 )) && printf '%s %s\n' "$name" "${resolved[*]}"
    done < <("$fn")
}

# _linux_init_profiles — prints the known profiles (those with a
# _linux_init_<profile>_packages function), one per line, sorted.
_linux_init_profiles() {
    local fn
    while read -r _ _ fn; do
        [[ "$fn" =~ ^_linux_init_(.+)_packages$ ]] && printf '%s\n' "${BASH_REMATCH[1]}"
    done < <(declare -F)
}

# _linux_init_usage — prints the usage of `linux init`, with the profiles.
_linux_init_usage() {
    echo "usage: linux init <profile...> [--dry-run] [--no-upgrade]" >&2
    echo "profiles: $(_linux_init_profiles | tr '\n' ' ')(common is always included)" >&2
}

# linux_init PROFILE... [--dry-run] [--no-upgrade] — `linux init`, for
# "common" and then each PROFILE in the order given:
#
#   1. detects the distro and refreshes the package index;
#   2. upgrades the whole system (a fresh install is usually months behind
#      on security fixes; --no-upgrade skips this, e.g. when re-running on
#      a live server);
#   3. runs the profiles' prepare hooks (common: EPEL, Docker);
#   4. installs the profiles' packages: from the repositories in one go
#      (each package once), then package files from URLs, then builds
#      from source;
#   5. runs the packages' post-install scripts, then the profiles' setup.
#
# If installing everything at once fails (e.g. one name doesn't exist on
# this distro), retries package by package so that the rest still gets
# installed; a failed step doesn't stop the next ones, and the failures
# are listed at the end. --dry-run (-n) only prints what would be run.
#
# On Arch, --no-upgrade also means no index refresh (packages come from
# the index as last synced), since refreshing without upgrading isn't
# supported there (see _linux_pkg_refresh).
linux_init() {
    local arg p pkg name rest fn
    local LINUX_INIT_DRY_RUN=0 upgrade=1 failed_upgrade=0
    local -a profiles=(common) requested=() list=() resolved=() names=()
    local -a repo_pkgs=() url_pkgs=() src_pkgs=()
    local LINUX_PKG_REFRESHED=0
    local -a failed_pkgs=() failed_after=() failed_setup=()
    local -A seen=() known=() pkgs_of=() failed=()

    while IFS= read -r p; do
        known["$p"]=1
    done < <(_linux_init_profiles)

    for arg in "$@"; do
        case "$arg" in
            -n|--dry-run) LINUX_INIT_DRY_RUN=1 ;;
            --no-upgrade) upgrade=0 ;;
            -*)
                echo "57u44: unknown option: $arg" >&2
                _linux_init_usage
                return 1
                ;;
            *)
                if [[ -z "${known[$arg]+x}" ]]; then
                    echo "57u44: unknown profile: $arg" >&2
                    _linux_init_usage
                    return 1
                fi
                [[ " ${requested[*]} " == *" $arg "* ]] || requested+=("$arg")
                [[ " ${profiles[*]} " == *" $arg "* ]] || profiles+=("$arg")
                ;;
        esac
    done

    if (( ${#requested[@]} == 0 )); then
        _linux_init_usage
        return 1
    fi

    linux_distro_detect || return 1
    echo "distro: $LINUX_DISTRO_NAME (${LINUX_DISTRO_CHAIN[*]}), package manager: $LINUX_PKG_MANAGER"

    if (( ! LINUX_INIT_DRY_RUN )) && ! command -v "$LINUX_PKG_MANAGER" >/dev/null 2>&1; then
        echo "57u44: $LINUX_PKG_MANAGER not found" >&2
        return 1
    fi

    for p in "${profiles[@]}"; do
        list=()
        while read -r name rest; do
            read -r -a resolved <<<"$rest"
            for pkg in "${resolved[@]}"; do
                list+=("${pkg##*/}")   # a package file URL is shown by its file name
            done
            if [[ -z "${pkgs_of[$name]+x}" ]]; then
                names+=("$name")
                pkgs_of["$name"]="$rest"
            fi
            for pkg in "${resolved[@]}"; do
                [[ -n "${seen[$pkg]+x}" ]] && continue
                seen["$pkg"]=1
                if [[ "$pkg" == source:* ]]; then
                    src_pkgs+=("$pkg")
                elif [[ "$pkg" == *://* ]]; then
                    url_pkgs+=("$pkg")
                else
                    repo_pkgs+=("$pkg")
                fi
            done
        done < <(_linux_init_packages "$p")

        if (( ${#list[@]} == 0 )); then
            echo "$p: no packages"
        else
            echo "$p: ${list[*]}"
        fi
    done

    _linux_pkg_refresh || echo "57u44: refreshing the package index failed, going on anyway" >&2
    # shellcheck disable=SC2034  # read by linux_src_build (mod/linux/build.sh)
    LINUX_PKG_REFRESHED=1

    if (( upgrade )); then
        echo "upgrading the system..."
        if ! _linux_pkg_upgrade; then
            echo "57u44: system upgrade failed, installing packages anyway" >&2
            failed_upgrade=1
        fi
    fi

    for p in "${profiles[@]}"; do
        declare -F "_linux_init_${p}_prepare" >/dev/null || continue
        "_linux_init_${p}_prepare" || failed_setup+=("$p (before its packages)")
    done

    if (( ${#repo_pkgs[@]} > 0 )); then
        echo "installing ${#repo_pkgs[@]} package(s)..."
        if ! _linux_pkg_install "${repo_pkgs[@]}"; then
            echo "57u44: installing all at once failed, retrying one by one..." >&2
            for pkg in "${repo_pkgs[@]}"; do
                _linux_pkg_install "$pkg" && continue
                failed_pkgs+=("$pkg")
                failed["$pkg"]=1
            done
        fi
    fi

    # Package files from URLs go last: they may need what the repositories
    # just provided (curl to download them, their dependencies).
    for pkg in "${url_pkgs[@]}"; do
        echo "installing ${pkg##*/} from $pkg..."
        _linux_pkg_install_url "$pkg" && continue
        failed_pkgs+=("${pkg##*/}")
        failed["$pkg"]=1
    done

    # Builds from source go after everything else: they need Docker (set
    # up by the common profile) or the build tools from the lists.
    for pkg in "${src_pkgs[@]}"; do
        linux_src_build "${pkg#source:}" && continue
        failed_pkgs+=("${pkg#source:} (from source)")
        failed["$pkg"]=1
    done

    # Post-install scripts, for the packages that are in place.
    for name in "${names[@]}"; do
        fn="_linux_after_${name//[^A-Za-z0-9_]/_}"
        declare -F "$fn" >/dev/null || continue
        read -r -a resolved <<<"${pkgs_of[$name]}"
        for pkg in "${resolved[@]}"; do
            [[ -n "${failed[$pkg]+x}" ]] && continue 2
        done
        echo "$name: running its post-install script..."
        "$fn" || failed_after+=("$name")
    done

    for p in "${profiles[@]}"; do
        declare -F "_linux_init_${p}_setup" >/dev/null || continue
        echo "$p: applying settings..."
        "_linux_init_${p}_setup" || failed_setup+=("$p")
    done

    if (( failed_upgrade + ${#failed_pkgs[@]} + ${#failed_after[@]} + ${#failed_setup[@]} > 0 )); then
        (( failed_upgrade )) && echo "57u44: the system upgrade failed (see above)" >&2
        (( ${#failed_pkgs[@]} > 0 )) && echo "57u44: failed to install: ${failed_pkgs[*]}" >&2
        (( ${#failed_after[@]} > 0 )) && echo "57u44: post-install scripts failed for: ${failed_after[*]}" >&2
        (( ${#failed_setup[@]} > 0 )) && echo "57u44: settings failed for: ${failed_setup[*]}" >&2
        return 1
    fi

    if (( LINUX_INIT_DRY_RUN )); then
        echo "linux init ${requested[*]}: dry run, nothing changed"
    else
        echo "linux init ${requested[*]}: done"
    fi
}

# _linux_init_complete — Tab-completion for `linux init`: the profiles
# (common is always applied anyway) and the options, at any position.
_linux_init_complete() {
    _linux_init_profiles | grep -vx common
    printf '%s\n' --dry-run --no-upgrade
}

cmd_register "linux init" linux_init "<profile...> [options]" \
    "upgrade, then install common + profiles (--dry-run, --no-upgrade)"
cmd_complete "linux init" _linux_init_complete
