#!/usr/bin/env bash
# mod/dev/go.sh — 57u44 `dev go install`: downloads, verifies SHA-256, and
# installs an official Go tarball into /usr/local/go on Linux.

_DEV_GO_BASE_URL="${DEV_GO_BASE_URL:-https://dl.google.com/go}"

# _dev_go_install_usage — prints usage for `dev go install`.
_dev_go_install_usage() {
    cat >&2 <<'EOF'
usage: dev go install <version> [--dry-run]

Example: dev go install 1.26.5

options:
      --dry-run   show download and install steps without modifying anything
  -h, --help      show this help
EOF
}

# _dev_go_install_complete PREV CUR — Tab-completion for `dev go install`.
_dev_go_install_complete() {
    printf '%s\n' --dry-run -h --help
}

# _dev_go_arch MACHINE — maps `uname -m` to Go's GOARCH name.
_dev_go_arch() {
    case "$1" in
        x86_64|amd64)          echo "amd64" ;;
        aarch64|arm64)         echo "arm64" ;;
        armv6l|armv7l)         echo "armv6l" ;;
        i386|i486|i586|i686)   echo "386" ;;
        riscv64)               echo "riscv64" ;;
        s390x)                 echo "s390x" ;;
        ppc64le)               echo "ppc64le" ;;
        *)                     return 1 ;;
    esac
}

# _dev_go_download URL DEST — downloads URL to DEST using wget or curl.
_dev_go_download() {
    local url="$1" dest="$2"
    if command -v wget >/dev/null 2>&1; then
        wget -q -O "$dest" "$url"
    elif command -v curl >/dev/null 2>&1; then
        curl -fsSL -o "$dest" "$url"
    else
        echo "57u44: neither wget nor curl found" >&2
        return 1
    fi
}

# _dev_go_install_run TMP_DIR ARCHIVE_NAME ROOT_CMD... — downloads, verifies,
# and extracts ARCHIVE_NAME into /usr/local/go using TMP_DIR.
_dev_go_install_run() {
    local tmp_dir="$1" archive_name="$2"
    shift 2
    local -a root=("$@")
    local expected_sha256 actual_sha256

    echo "downloading: $_DEV_GO_BASE_URL/$archive_name"
    if ! _dev_go_download "$_DEV_GO_BASE_URL/$archive_name" "$tmp_dir/$archive_name"; then
        echo "57u44: failed to download $_DEV_GO_BASE_URL/$archive_name" >&2
        return 1
    fi

    echo "downloading checksum: $_DEV_GO_BASE_URL/$archive_name.sha256"
    if ! _dev_go_download "$_DEV_GO_BASE_URL/$archive_name.sha256" "$tmp_dir/$archive_name.sha256"; then
        echo "57u44: failed to download checksum file" >&2
        return 1
    fi

    # go.dev .sha256 files contain only the hex digest, no filename.
    expected_sha256=$(tr -d '[:space:]' < "$tmp_dir/$archive_name.sha256")
    if [[ ! "$expected_sha256" =~ ^[0-9a-f]{64}$ ]]; then
        echo "57u44: invalid sha256 digest in checksum file (got: ${expected_sha256:0:80})" >&2
        return 1
    fi

    actual_sha256=$(sha256sum "$tmp_dir/$archive_name" | awk '{print $1}')
    if [[ "$expected_sha256" != "$actual_sha256" ]]; then
        echo "57u44: checksum mismatch for $archive_name" >&2
        echo "  expected: $expected_sha256" >&2
        echo "  actual:   $actual_sha256" >&2
        return 1
    fi
    echo "checksum ok"

    echo "removing existing /usr/local/go"
    "${root[@]}" rm -rf /usr/local/go || return 1

    echo "extracting $archive_name to /usr/local"
    "${root[@]}" tar -C /usr/local -xzf "$tmp_dir/$archive_name" || return 1
}

# dev_go_install <VERSION> [--dry-run] — installs Go VERSION into /usr/local/go.
dev_go_install() {
    local version="" dry_run=0 os machine arch archive_name tmp_dir tool rc=0
    local -a root=()

    while (( $# > 0 )); do
        case "$1" in
            -h|--help)
                _dev_go_install_usage
                return 0
                ;;
            --dry-run)
                dry_run=1
                shift
                ;;
            -*)
                echo "57u44: unknown option: $1" >&2
                _dev_go_install_usage
                return 1
                ;;
            *)
                if [[ -z "$version" ]]; then
                    version="$1"
                else
                    _dev_go_install_usage
                    return 1
                fi
                shift
                ;;
        esac
    done

    if [[ -z "$version" ]]; then
        _dev_go_install_usage
        return 1
    fi

    if [[ ! "$version" =~ ^[0-9][0-9A-Za-z.]*$ ]]; then
        echo "57u44: invalid version format: $version" >&2
        return 1
    fi

    os=$(uname -s)
    if [[ "$os" != "Linux" ]]; then
        echo "57u44: unsupported OS: $os (only Linux is supported)" >&2
        return 1
    fi

    machine=$(uname -m)
    if ! arch=$(_dev_go_arch "$machine"); then
        echo "57u44: unsupported architecture: $machine" >&2
        return 1
    fi

    archive_name="go${version}.linux-${arch}.tar.gz"
    (( EUID != 0 )) && root=(sudo)

    if [[ "$dry_run" -eq 1 ]]; then
        echo "[dry-run] download $_DEV_GO_BASE_URL/$archive_name"
        echo "[dry-run] verify sha256 from $_DEV_GO_BASE_URL/$archive_name.sha256"
        echo "[dry-run] ${root[*]:+${root[*]} }rm -rf /usr/local/go"
        echo "[dry-run] ${root[*]:+${root[*]} }tar -C /usr/local -xzf $archive_name"
        return 0
    fi

    for tool in sha256sum tar mktemp uname; do
        if ! command -v "$tool" >/dev/null 2>&1; then
            echo "57u44: $tool not found" >&2
            return 1
        fi
    done

    if ! command -v wget >/dev/null 2>&1 && ! command -v curl >/dev/null 2>&1; then
        echo "57u44: wget or curl is required" >&2
        return 1
    fi

    if (( EUID != 0 )) && ! command -v sudo >/dev/null 2>&1; then
        echo "57u44: root rights needed to install to /usr/local/go: run as root or install sudo" >&2
        return 1
    fi

    tmp_dir=$(mktemp -d) || return 1
    _dev_go_install_run "$tmp_dir" "$archive_name" "${root[@]}" || rc=$?
    rm -rf "$tmp_dir"
    (( rc != 0 )) && return "$rc"

    echo "/usr/local/go"
    if [[ -x /usr/local/go/bin/go ]]; then
        /usr/local/go/bin/go version
    fi
}

cmd_register "dev go install" dev_go_install "<version> [--dry-run]" "download, verify, and install Go into /usr/local/go"
cmd_complete "dev go install" _dev_go_install_complete
