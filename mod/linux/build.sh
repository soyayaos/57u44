#!/usr/bin/env bash
# mod/linux/build.sh — 57u44 building packages from source: for list lines
# marked from=source (see mod/linux/init.sh) and `linux build <package>`.
#
# A package built from source has a recipe in its profile file: a function
# _linux_src_<package> (<package> mangled like in _linux_after_ hooks)
# that sets
#
#   SRC_GIT    the git repository (https)
#   SRC_REF    the commit or tag to build: pinned, never a branch, so that
#              every machine builds exactly the code that was reviewed
#   SRC_DEPS   build dependencies, as package-list lines (the profiles'
#              list format, so per-distro names work); git and
#              ca-certificates for fetching the source are added by itself
#   SRC_BUILD  the build command, run by POSIX sh in the source tree
#   SRC_BINS   the executables it produces, relative to the source tree;
#              installed into ~/.local/bin
#
# (shellcheck can't see that linux_src_build reads these variables: mark a
# recipe with `# shellcheck disable=SC2034,SC2016`, as in
# mod/linux/init/workstation.sh.)
#
# Where it is built: in a throwaway Docker container of the same distro and
# release as this machine (debian:13 on Debian 13, ...) when Docker is
# usable — the host gets no compilers or -dev packages and runs no foreign
# makefiles, while the result still fits the host's libraries; otherwise
# on this machine, as the current user, with the build dependencies
# installed here. Either way it builds a fresh checkout in a temporary
# directory that is removed afterwards, and only SRC_BINS come out.
#
# A package already built from the same SRC_GIT and SRC_REF (recorded in
# ~/.local/share/57u44/src/<package>) is skipped by `linux init`;
# `linux build` always rebuilds.

LINUX_SRC_BINDIR="${LINUX_SRC_BINDIR:-$HOME/.local/bin}"
LINUX_SRC_STAMPS="${LINUX_SRC_STAMPS:-${XDG_DATA_HOME:-$HOME/.local/share}/57u44/src}"

# _linux_build_image — prints the Docker image of this machine's distro
# and release; nothing when there is none to match it exactly (then the
# build runs on the host). Rolling releases (Arch, Tumbleweed) map to
# their latest image, which matches a host that is kept upgraded.
_linux_build_image() {
    local id="${LINUX_DISTRO_CHAIN[0]:-}" ver="$LINUX_DISTRO_VERSION" codename=""
    local major="${LINUX_DISTRO_VERSION%%.*}"

    case "$id" in
        debian|ubuntu|fedora) [[ -n "$ver" ]] && echo "$id:$ver" ;;
        rocky)               [[ -n "$major" ]] && echo "rockylinux/rockylinux:$major" ;;
        almalinux)           [[ -n "$major" ]] && echo "almalinux:$major" ;;
        centos)              [[ -n "$major" ]] && echo "quay.io/centos/centos:stream$major" ;;
        rhel)                [[ -n "$major" ]] && echo "registry.access.redhat.com/ubi$major/ubi" ;;
        arch)                echo "archlinux:latest" ;;
        opensuse-tumbleweed) echo "opensuse/tumbleweed:latest" ;;
        opensuse-leap)       [[ -n "$ver" ]] && echo "opensuse/leap:$ver" ;;
        alpine)              [[ -n "$ver" ]] && echo "alpine:${ver%.*}" ;;   # 3.24.1 -> 3.24
        *)
            # Derivatives (Mint, Pop!_OS, LMDE, ...) whose os-release
            # names the release they are based on.
            [[ -r "$LINUX_OS_RELEASE" ]] || return 0
            codename=$(_linux_os_release_get UBUNTU_CODENAME)
            if [[ -n "$codename" ]]; then
                echo "ubuntu:$codename"
                return
            fi
            codename=$(_linux_os_release_get DEBIAN_CODENAME)
            [[ -n "$codename" ]] && echo "debian:$codename"
            ;;
    esac
    return 0
}

# _linux_build_container_deps PKG... — prints the command that installs
# PKG... inside a fresh container of this distro (as root, quietly).
_linux_build_container_deps() {
    local pkgs
    printf -v pkgs ' %q' "$@"

    case "$LINUX_PKG_MANAGER" in
        apt-get) printf 'apt-get update -qq && DEBIAN_FRONTEND=noninteractive apt-get install -y -qq --no-install-recommends%s >/dev/null\n' "$pkgs" ;;
        dnf|yum) printf '%s install -y -q%s >/dev/null\n' "$LINUX_PKG_MANAGER" "$pkgs" ;;
        pacman)  printf 'pacman -Sy --noconfirm --needed%s >/dev/null\n' "$pkgs" ;;
        zypper)  printf 'zypper -n -q install --no-recommends%s >/dev/null\n' "$pkgs" ;;
        apk)     printf 'apk add -q --no-cache%s >/dev/null\n' "$pkgs" ;;
    esac
}

# _linux_build_script OUT — prints the POSIX sh script that fetches SRC_GIT
# at SRC_REF into a temporary directory, builds it with SRC_BUILD and
# copies SRC_BINS into OUT. The same script runs on the host and in a
# container. Fetching the one pinned commit (rather than cloning a
# branch) gets exactly that code, verified by git against its hash.
# shellcheck disable=SC2016  # the $src in these lines is the script's own
_linux_build_script() {
    local out="$1" bin

    printf '%s\n' \
        'set -eu' \
        'src=$(mktemp -d)' \
        'trap '\''rm -rf "$src"'\'' EXIT' \
        'git init -q "$src"'
    printf 'git -C "$src" fetch -q --depth=1 %q %q\n' "$SRC_GIT" "$SRC_REF"
    printf '%s\n' \
        'git -C "$src" -c advice.detachedHead=false checkout -q FETCH_HEAD' \
        'cd "$src"' \
        "$SRC_BUILD"
    for bin in "${SRC_BINS[@]}"; do
        printf 'install -Dm755 %q %q\n' "$bin" "$out/${bin##*/}"
    done
}

# linux_src_build PACKAGE [--host] [--force] — builds PACKAGE from its
# recipe (in a container, or with --host on this machine) and installs its
# executables into ~/.local/bin. Without --force, a package already built
# from the same source is left alone. Needs linux_distro_detect.
linux_src_build() {
    local name="$1" arg fn image="" out stamp dep bin mode=host rc=0
    local force=0 host=0
    local SRC_GIT="" SRC_REF="" SRC_BUILD=""
    local -a SRC_DEPS=() SRC_BINS=() deps=() resolved=() docker=()
    shift

    for arg in "$@"; do
        case "$arg" in
            --host)  host=1 ;;
            --force) force=1 ;;
        esac
    done

    fn="_linux_src_${name//[^A-Za-z0-9_]/_}"
    if ! declare -F "$fn" >/dev/null; then
        echo "57u44: no recipe to build $name from source (a $fn function)" >&2
        return 1
    fi
    "$fn"
    if [[ -z "$SRC_GIT" || -z "$SRC_REF" || -z "$SRC_BUILD" ]] || (( ${#SRC_BINS[@]} == 0 )); then
        echo "57u44: recipe $fn must set SRC_GIT, SRC_REF, SRC_BUILD and SRC_BINS" >&2
        return 1
    fi

    stamp="$LINUX_SRC_STAMPS/$name"
    if (( ! force )) && [[ "$(cat "$stamp" 2>/dev/null)" == "$SRC_GIT $SRC_REF" ]]; then
        for bin in "${SRC_BINS[@]}"; do
            [[ -x "$LINUX_SRC_BINDIR/${bin##*/}" ]] || force=1
        done
        if (( ! force )); then
            echo "$name: already built from $SRC_REF"
            return 0
        fi
    fi

    for dep in git ca-certificates "${SRC_DEPS[@]}"; do
        mapfile -t resolved < <(_linux_pkg_resolve "$dep")
        deps+=("${resolved[@]}")
    done

    if (( ! host )); then
        image=$(_linux_build_image)
        read -r -a docker <<<"$(_linux_docker_cmd)"
        if [[ -n "$image" && ${#docker[@]} -gt 0 ]]; then
            mode=docker
        elif [[ -z "$image" ]]; then
            echo "$name: no Docker image matches $LINUX_DISTRO_NAME, building on this machine"
        else
            echo "$name: Docker isn't usable here, building on this machine"
        fi
    fi

    if (( ${LINUX_INIT_DRY_RUN:-0} )); then
        out="<temporary directory>"
    else
        out=$(mktemp -d) || return 1
    fi

    if [[ "$mode" == docker ]]; then
        echo "$name: building $SRC_REF in a throwaway $image container..."
        {
            _linux_build_container_deps "${deps[@]}"
            _linux_build_script /out
            printf 'chown -R %q:%q /out\n' "$(id -u)" "$(id -g)"
        } | _linux_run_stdin "${docker[@]}" run --rm -i -v "$out:/out:Z" "$image" sh -s || rc=1
    else
        echo "$name: building $SRC_REF on this machine..."
        (( ${LINUX_PKG_REFRESHED:-0} )) || _linux_pkg_refresh
        if _linux_pkg_install "${deps[@]}"; then
            _linux_build_script "$out" | _linux_run_stdin sh -s || rc=1
        else
            rc=1
        fi
    fi

    if (( rc == 0 )); then
        for bin in "${SRC_BINS[@]}"; do
            _linux_run install -Dm755 "$out/${bin##*/}" "$LINUX_SRC_BINDIR/${bin##*/}" || rc=1
        done
    fi
    (( ${LINUX_INIT_DRY_RUN:-0} )) || rm -rf "$out"

    if (( rc != 0 )); then
        echo "57u44: building $name from source failed" >&2
        return 1
    fi

    if (( ! ${LINUX_INIT_DRY_RUN:-0} )); then
        mkdir -p "$LINUX_SRC_STAMPS" && printf '%s\n' "$SRC_GIT $SRC_REF" > "$stamp"
    fi
    (( ${LINUX_INIT_DRY_RUN:-0} )) || echo "$name: installed into $LINUX_SRC_BINDIR"
}

# _linux_build_recipes — prints the packages that have a source recipe.
_linux_build_recipes() {
    local fn
    while read -r _ _ fn; do
        [[ "$fn" =~ ^_linux_src_(.+)$ ]] && printf '%s\n' "${BASH_REMATCH[1]}"
    done < <(declare -F)
}

# linux_build PACKAGE [--host] [--dry-run] — `linux build`: (re)builds one
# package from its source recipe, outside of `linux init`; --host builds
# on this machine even when Docker is usable.
linux_build() {
    local arg name="" bad=0
    local LINUX_INIT_DRY_RUN=0
    local -a opts=()

    for arg in "$@"; do
        case "$arg" in
            -n|--dry-run) LINUX_INIT_DRY_RUN=1 ;;
            --host)       opts+=(--host) ;;
            -*)           bad=1 ;;
            *)
                [[ -n "$name" ]] && bad=1
                name="$arg"
                ;;
        esac
    done

    if [[ -z "$name" ]] || (( bad )); then
        echo "usage: linux build <package> [--host] [--dry-run]" >&2
        echo "packages: $(_linux_build_recipes | tr '\n' ' ')" >&2
        return 1
    fi

    linux_distro_detect || return 1
    linux_src_build "$name" --force "${opts[@]}"
}

# _linux_build_complete — Tab-completion for `linux build`.
_linux_build_complete() {
    _linux_build_recipes
    printf '%s\n' --host --dry-run
}

cmd_register "linux build" linux_build "<package> [options]" \
    "build a package from source (--host, --dry-run)"
cmd_complete "linux build" _linux_build_complete
