#!/usr/bin/env bash
# mod/ssh/keygen.sh — 57u44 `ssh keygen`: generates a passwordless ed25519
# SSH key pair in ~/.ssh/.

# _ssh_keygen_usage — prints usage for `ssh keygen`.
_ssh_keygen_usage() {
    cat >&2 <<'EOF'
usage: ssh keygen [name] [options]

Generates an ed25519 SSH key pair without a passphrase in ~/.ssh/<name>
(default name: ssh_key_<uuid>).

options:
  -a, --rounds <n>       KDF rounds (default 100)
  -C, --comment <text>   key comment
      --dry-run          show what would be done without generating a key
  -h, --help             show this help
EOF
}

# _ssh_keygen_complete PREV CUR — Tab-completion for `ssh keygen`.
_ssh_keygen_complete() {
    local prev="${1:-}"
    case "$prev" in
        -a|--rounds|-C|--comment)
            return
            ;;
    esac
    printf '%s\n' -a --rounds -C --comment --dry-run -h --help
}

# _ssh_keygen_uuid — prints a random UUID using uuidgen or the Linux
# kernel procfs fallback.
_ssh_keygen_uuid() {
    if command -v uuidgen >/dev/null 2>&1; then
        uuidgen
    elif [[ -r /proc/sys/kernel/random/uuid ]]; then
        cat /proc/sys/kernel/random/uuid
    else
        echo "57u44: uuidgen not found" >&2
        return 1
    fi
}

# ssh_keygen [NAME] [OPTIONS...] — generates a passwordless ed25519 SSH
# key pair under ~/.ssh/.
ssh_keygen() {
    local name="" name_set=0 rounds="100" comment="" has_comment=0 dry_run=0
    local ssh_dir key_path uuid
    local -a cmd

    while (( $# > 0 )); do
        case "$1" in
            -h|--help)
                _ssh_keygen_usage
                return 0
                ;;
            -a|--rounds)
                (( $# < 2 )) && { echo "57u44: $1 requires a value" >&2; return 1; }
                rounds="$2"
                shift 2
                ;;
            --rounds=*)
                rounds="${1#*=}"
                shift
                ;;
            -C|--comment)
                (( $# < 2 )) && { echo "57u44: $1 requires a value" >&2; return 1; }
                comment="$2"
                has_comment=1
                shift 2
                ;;
            --comment=*)
                comment="${1#*=}"
                has_comment=1
                shift
                ;;
            --dry-run)
                dry_run=1
                shift
                ;;
            -*)
                echo "57u44: unknown option: $1" >&2
                _ssh_keygen_usage
                return 1
                ;;
            *)
                if (( name_set == 0 )); then
                    name="$1"
                    name_set=1
                else
                    _ssh_keygen_usage
                    return 1
                fi
                shift
                ;;
        esac
    done

    if ! [[ "$rounds" =~ ^[0-9]+$ ]] || (( rounds < 1 )); then
        echo "57u44: rounds must be a positive integer: $rounds" >&2
        return 1
    fi

    if [[ -z "${HOME:-}" ]]; then
        echo "57u44: HOME is not set" >&2
        return 1
    fi

    if (( name_set == 1 )); then
        if [[ -z "$name" || "$name" == "." || "$name" == ".." || "$name" == */* ]]; then
            echo "57u44: invalid key name '$name' (expected a filename under ~/.ssh)" >&2
            return 1
        fi
    else
        uuid=$(_ssh_keygen_uuid) || return 1
        name="ssh_key_${uuid}"
    fi

    ssh_dir="$HOME/.ssh"
    key_path="$ssh_dir/$name"

    if [[ -e "$key_path" || -e "${key_path}.pub" ]]; then
        echo "57u44: key file already exists: $key_path" >&2
        return 1
    fi

    cmd=(ssh-keygen -t ed25519 -a "$rounds" -b 4096 -f "$key_path" -N "")
    (( has_comment == 1 )) && cmd+=(-C "$comment")

    if (( dry_run == 1 )); then
        [[ -d "$ssh_dir" ]] || echo "[dry-run] mkdir -p $ssh_dir && chmod 700 $ssh_dir"
        if (( has_comment == 1 )); then
            echo "[dry-run] ssh-keygen -t ed25519 -a $rounds -b 4096 -f $key_path -N \"\" -C \"$comment\""
        else
            echo "[dry-run] ssh-keygen -t ed25519 -a $rounds -b 4096 -f $key_path -N \"\""
        fi
        return 0
    fi

    if ! command -v ssh-keygen >/dev/null 2>&1; then
        echo "57u44: ssh-keygen not found" >&2
        return 1
    fi

    if [[ ! -d "$ssh_dir" ]]; then
        mkdir -p "$ssh_dir" && chmod 700 "$ssh_dir" || return 1
    fi

    echo "generating key: $key_path"
    "${cmd[@]}" || return 1
    echo "$key_path"
}

cmd_register "ssh keygen" ssh_keygen "[name] [options]" "generate an ed25519 SSH key pair in ~/.ssh"
cmd_complete "ssh keygen" _ssh_keygen_complete
