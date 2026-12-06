#!/usr/bin/env bash
# mod/ssh/check-config.sh — 57u44 `ssh check-config`: compares the active
# OpenSSH server configuration against mod/ssh/sshd_recommended.conf
# parameter by parameter and prints parameters that should be changed with
# the reason why.

_SSH_CHECK_DEFAULT_SERVER_CFG="/etc/ssh/sshd_config"
_SSH_CHECK_DEFAULT_REF_CFG="$ROOT_DIR/mod/ssh/sshd_recommended.conf"

# _ssh_check_config_usage — prints usage for `ssh check-config`.
_ssh_check_config_usage() {
    cat >&2 <<'EOF'
usage: ssh check-config [options]

Compares the active sshd configuration against the recommended baseline
parameter by parameter and reports parameters that need to be changed.

options:
  -f, --file <path>     sshd_config file to inspect (default /etc/ssh/sshd_config)
  -c, --config <path>   recommended baseline config (default mod/ssh/sshd_recommended.conf)
  -a, --all             also print parameters that already match
  -h, --help            show this help
EOF
}

# _ssh_check_config_complete PREV CUR — Tab-completion for `ssh check-config`.
_ssh_check_config_complete() {
    local prev="${1:-}"
    case "$prev" in
        -f|--file|-c|--config)
            return
            ;;
    esac
    printf '%s\n' -f --file -c --config -a --all -h --help
}

# _ssh_check_find_sshd — prints the path to the sshd binary.
_ssh_check_find_sshd() {
    PATH="$PATH:/usr/sbin:/sbin" command -v sshd 2>/dev/null
}

# _ssh_check_trim STR — trims leading/trailing whitespace and collapses
# internal runs of whitespace to single spaces.
_ssh_check_trim() {
    local -a words
    read -r -a words <<<"$1"
    printf '%s' "${words[*]}"
}

# _ssh_check_time_to_sec STR — converts an OpenSSH time value (e.g. 20s,
# 2m, 1m30s, 120) to integer seconds; returns 1 if not a valid duration.
_ssh_check_time_to_sec() {
    local s="${1,,}" total=0 num unit
    [[ -n "$s" ]] || return 1

    if [[ "$s" =~ ^[0-9]+$ ]]; then
        printf '%d' "$((10#$s))"
        return 0
    fi

    while [[ -n "$s" ]]; do
        if [[ "$s" =~ ^([0-9]+)([smhdw]?)(.*)$ ]]; then
            num="${BASH_REMATCH[1]}"
            unit="${BASH_REMATCH[2]}"
            s="${BASH_REMATCH[3]}"
            case "$unit" in
                ""|s) total=$(( total + 10#$num )) ;;
                m)    total=$(( total + 10#$num * 60 )) ;;
                h)    total=$(( total + 10#$num * 3600 )) ;;
                d)    total=$(( total + 10#$num * 86400 )) ;;
                w)    total=$(( total + 10#$num * 604800 )) ;;
            esac
        else
            return 1
        fi
    done

    printf '%d' "$total"
}

# _ssh_check_norm_rootlogin VAL — normalizes PermitRootLogin synonyms.
_ssh_check_norm_rootlogin() {
    local v="${1,,}"
    case "$v" in
        without-password) printf 'prohibit-password' ;;
        *)                printf '%s' "$v" ;;
    esac
}

# _ssh_check_collect_hostkeys CONFIG_FILE — parses HostKey directives from
# CONFIG_FILE and its Include'd files (used when non-root sshd -T needs a
# temporary -h host key). Prints one HostKey path per line.
_ssh_check_collect_hostkeys() {
    local root_cfg="$1"
    local base_dir
    base_dir=$(dirname -- "$root_cfg")
    local -A visited=()
    local -a keys=()

    _ssh_check_walk_hostkeys() {
        local file="$1" line key val pat inc
        local -a inc_pats=() inc_files=()

        [[ -r "$file" ]] || return 0
        [[ -n "${visited[$file]+x}" ]] && return 0
        visited["$file"]=1

        while IFS= read -r line || [[ -n "$line" ]]; do
            line="${line#"${line%%[![:space:]]*}"}"
            [[ -z "$line" || "$line" == \#* ]] && continue

            read -r key val <<<"$line"
            val=$(_ssh_check_trim "$val")
            case "${key,,}" in
                match)
                    break
                    ;;
                include)
                    read -r -a inc_pats <<<"$val"
                    for pat in "${inc_pats[@]}"; do
                        [[ "$pat" == /* ]] || pat="$base_dir/$pat"
                        mapfile -t inc_files < <(compgen -G "$pat" | LC_ALL=C sort)
                        for inc in "${inc_files[@]}"; do
                            _ssh_check_walk_hostkeys "$inc"
                        done
                    done
                    ;;
                hostkey)
                    [[ -n "$val" ]] && keys+=("$val")
                    ;;
            esac
        done < "$file"
    }

    _ssh_check_walk_hostkeys "$root_cfg"
    unset -f _ssh_check_walk_hostkeys

    if (( ${#keys[@]} == 0 )) && [[ "$root_cfg" == "$_SSH_CHECK_DEFAULT_SERVER_CFG" ]]; then
        local def
        for def in /etc/ssh/ssh_host_rsa_key /etc/ssh/ssh_host_ecdsa_key /etc/ssh/ssh_host_ed25519_key /etc/ssh/ssh_host_xmss_key; do
            [[ -e "$def" ]] && keys+=("$def")
        done
    fi

    (( ${#keys[@]} > 0 )) && printf '%s\n' "${keys[@]}"
    return 0
}

# _ssh_check_run_sshd_t SSHD_BIN CONFIG_FILE — prints the `sshd -T` output
# for CONFIG_FILE. When non-root, supplies a temporary Ed25519 host key so
# sshd -T does not abort on unreadable /etc/ssh/ssh_host_*_key files.
_ssh_check_run_sshd_t() {
    local sshd_bin="$1" cfg="$2"
    local tmp_dir="" err_file out rc=0
    local -a args=(-T -f "$cfg")

    tmp_dir=$(mktemp -d) || return 1
    err_file="$tmp_dir/stderr"

    if (( EUID != 0 )); then
        if ! command -v ssh-keygen >/dev/null 2>&1; then
            echo "57u44: ssh-keygen not found (needed for non-root sshd -T) — run as root or install openssh-client" >&2
            rm -rf "$tmp_dir"
            return 1
        fi
        if ! ssh-keygen -t ed25519 -f "$tmp_dir/host_key" -N "" -q >/dev/null 2>&1; then
            echo "57u44: failed to generate temporary host key for sshd -T" >&2
            rm -rf "$tmp_dir"
            return 1
        fi
        args+=(-h "$tmp_dir/host_key")
    fi

    out=$("$sshd_bin" "${args[@]}" 2>"$err_file") || rc=$?
    if (( rc != 0 )) && grep -qi 'Match' "$err_file" 2>/dev/null; then
        rc=0
        out=$("$sshd_bin" "${args[@]}" -C "user=nobody,host=localhost,addr=127.0.0.1" 2>"$err_file") || rc=$?
    fi

    if (( rc != 0 )); then
        echo "57u44: $sshd_bin -T failed for $cfg:" >&2
        cat "$err_file" >&2
        rm -rf "$tmp_dir"
        return 1
    fi

    rm -rf "$tmp_dir"
    printf '%s\n' "$out"
}

# _ssh_check_parse_ref REF_FILE — parses a recommended sshd config file
# and prints NUL-delimited records: KEY \x1f VALUE \x1f REASON \0.
# The contiguous `#` comment lines immediately above a directive (ignoring
# `# ===...` section banners) provide its REASON.
_ssh_check_parse_ref() {
    local ref_file="$1" line key val reason=""

    while IFS= read -r line || [[ -n "$line" ]]; do
        line="${line#"${line%%[![:space:]]*}"}"
        line="${line%"${line##*[![:space:]]}"}"

        if [[ -z "$line" ]]; then
            reason=""
            continue
        fi

        if [[ "$line" == \#* ]]; then
            local text="${line#\#}"
            text="${text#"${text%%[![:space:]]*}"}"
            if [[ -z "$text" || "$text" =~ ^=+$ || "$text" =~ ^[0-9]+\.[[:space:]] ]]; then
                continue
            fi
            reason+="${reason:+ }$text"
            continue
        fi

        read -r key val <<<"$line"
        val=$(_ssh_check_trim "$val")
        [[ -n "$key" && -n "$val" ]] || { reason=""; continue; }

        printf '%s\x1f%s\x1f%s\0' "$key" "$val" "${reason:-Recommended security baseline setting}"
        reason=""
    done < "$ref_file"
}

# _ssh_check_collect_used_ports — prints currently used local TCP port
# numbers (one per line) using ss or /proc/net/tcp{,6}.
_ssh_check_collect_used_ports() {
    if command -v ss >/dev/null 2>&1; then
        ss -H -ant 2>/dev/null | awk '{
            n = split($4, a, ":")
            if (n >= 2 && a[n] ~ /^[0-9]+$/) print a[n]
        }'
        return 0
    fi

    if [[ -r /proc/net/tcp || -r /proc/net/tcp6 ]]; then
        awk 'NR > 1 && $2 ~ /:/ {
            split($2, a, ":")
            hex = toupper(a[2])
            val = 0
            for (i = 1; i <= length(hex); i++) {
                c = substr(hex, i, 1)
                val = val * 16 + index("0123456789ABCDEF", c) - 1
            }
            if (val > 0) print val
        }' /proc/net/tcp /proc/net/tcp6 2>/dev/null
        return 0
    fi

    return 1
}

# _ssh_check_random_free_port [EXTRA_USED...] — picks a random TCP port
# strictly above 25000 (25001..65535) that is not currently in use and
# not listed in EXTRA_USED.
_ssh_check_random_free_port() {
    local -A used=()
    local p cand tries=0

    for p in "$@"; do
        [[ -n "$p" ]] && used["$p"]=1
    done

    if ! mapfile -t _used_list < <(_ssh_check_collect_used_ports); then
        echo "57u44: cannot verify free ports (neither ss nor /proc/net/tcp is available)" >&2
        return 1
    fi
    for p in "${_used_list[@]}"; do
        [[ -n "$p" ]] && used["$p"]=1
    done
    unset _used_list

    while (( tries < 200 )); do
        if command -v shuf >/dev/null 2>&1; then
            cand=$(shuf -i 25001-65535 -n 1)
        elif [[ -r /dev/urandom ]] && command -v od >/dev/null 2>&1; then
            cand=$(od -An -tu4 -N4 /dev/urandom | awk '{ print 25001 + ($1 % 40535) }')
        else
            cand=$(( 25001 + ( (RANDOM << 15) ^ RANDOM ) % 40535 ))
        fi

        if [[ -z "${used[$cand]+x}" ]]; then
            printf '%s\n' "$cand"
            return 0
        fi
        tries=$(( tries + 1 ))
    done

    echo "57u44: failed to find a free port above 25000 after 200 attempts" >&2
    return 1
}

# _ssh_check_report_diff KEY CUR REC REASON — prints one parameter that
# needs to be changed.
_ssh_check_report_diff() {
    printf '[!] %s\n' "$1"
    printf '    current:     %s\n' "$2"
    printf '    recommended: %s\n' "$3"
    printf '    why:         %s\n\n' "$4"
}

# ssh_check_config [OPTIONS...] — compares active sshd config against the
# recommended baseline and lists parameters that should be changed.
ssh_check_config() {
    local server_cfg="$_SSH_CHECK_DEFAULT_SERVER_CFG"
    local ref_cfg="$_SSH_CHECK_DEFAULT_REF_CFG"
    local show_all=0 sshd_bin dump line k v subsys_name subsys_cmd
    local ref_key ref_val reason ref_l cur_val ok_count=0 change_count=0 total_count=0

    while (( $# > 0 )); do
        case "$1" in
            -h|--help)
                _ssh_check_config_usage
                return 0
                ;;
            -f|--file)
                (( $# < 2 )) && { echo "57u44: $1 requires a value" >&2; return 1; }
                server_cfg="$2"
                shift 2
                ;;
            --file=*)
                server_cfg="${1#*=}"
                shift
                ;;
            -c|--config)
                (( $# < 2 )) && { echo "57u44: $1 requires a value" >&2; return 1; }
                ref_cfg="$2"
                shift 2
                ;;
            --config=*)
                ref_cfg="${1#*=}"
                shift
                ;;
            -a|--all)
                show_all=1
                shift
                ;;
            *)
                echo "57u44: unknown option: $1" >&2
                _ssh_check_config_usage
                return 1
                ;;
        esac
    done

    if [[ ! -r "$server_cfg" ]]; then
        echo "57u44: cannot read sshd config: $server_cfg" >&2
        return 1
    fi
    if [[ ! -r "$ref_cfg" ]]; then
        echo "57u44: cannot read recommended config: $ref_cfg" >&2
        return 1
    fi

    sshd_bin=$(_ssh_check_find_sshd)
    if [[ -z "$sshd_bin" ]]; then
        echo "57u44: sshd not found" >&2
        return 1
    fi

    dump=$(_ssh_check_run_sshd_t "$sshd_bin" "$server_cfg") || return 1

    local -A cur=()
    local -a ports=() hostkeys=() allow_users=() allow_groups=()

    while IFS= read -r line; do
        [[ -n "$line" ]] || continue
        read -r k v <<<"$line"
        k="${k,,}"
        v=$(_ssh_check_trim "$v")
        case "$k" in
            port)
                ports+=("$v")
                ;;
            hostkey)
                (( EUID == 0 )) && hostkeys+=("$v")
                ;;
            allowusers)
                allow_users+=("$v")
                ;;
            allowgroups)
                allow_groups+=("$v")
                ;;
            subsystem)
                read -r subsys_name subsys_cmd <<<"$v"
                cur["subsystem:${subsys_name,,}"]=$(_ssh_check_trim "$subsys_cmd")
                ;;
            *)
                cur["$k"]="$v"
                ;;
        esac
    done <<<"$dump"

    if (( EUID != 0 )); then
        mapfile -t hostkeys < <(_ssh_check_collect_hostkeys "$server_cfg")
    fi

    # OpenSSH >= 8.7 merges ChallengeResponseAuthentication into
    # KbdInteractiveAuthentication; keep both lookups working across versions.
    if [[ -z "${cur[kbdinteractiveauthentication]+x}" && -n "${cur[challengeresponseauthentication]+x}" ]]; then
        cur["kbdinteractiveauthentication"]="${cur[challengeresponseauthentication]}"
    elif [[ -z "${cur[challengeresponseauthentication]+x}" && -n "${cur[kbdinteractiveauthentication]+x}" ]]; then
        cur["challengeresponseauthentication"]="${cur[kbdinteractiveauthentication]}"
    fi

    echo "checking: $server_cfg (baseline: $ref_cfg)"
    echo

    while IFS=$'\x1f' read -r -d '' ref_key ref_val reason; do
        ref_l="${ref_key,,}"

        case "$ref_l" in
            port)
                total_count=$(( total_count + 1 ))
                local cur_ports="<not set>" port_ok=1 p rand_port
                if (( ${#ports[@]} > 0 )); then
                    printf -v cur_ports '%s, ' "${ports[@]}"
                    cur_ports="${cur_ports%, }"
                else
                    port_ok=0
                fi
                if [[ "$ref_cfg" == "$_SSH_CHECK_DEFAULT_REF_CFG" ]]; then
                    for p in "${ports[@]}"; do
                        if ! [[ "$p" =~ ^[0-9]+$ ]] || (( p <= 25000 )); then
                            port_ok=0
                            break
                        fi
                    done
                    if (( port_ok == 1 )); then
                        ok_count=$(( ok_count + 1 ))
                        (( show_all == 1 )) && printf '[ok] %s = %s\n\n' "$ref_key" "$cur_ports"
                    else
                        rand_port=$(_ssh_check_random_free_port "${ports[@]}") || return 1
                        change_count=$(( change_count + 1 ))
                        _ssh_check_report_diff "$ref_key" "$cur_ports" "$rand_port (random free port > 25000)" "$reason"
                    fi
                else
                    if [[ "$cur_ports" == "$ref_val" ]]; then
                        ok_count=$(( ok_count + 1 ))
                        (( show_all == 1 )) && printf '[ok] %s = %s\n\n' "$ref_key" "$cur_ports"
                    else
                        change_count=$(( change_count + 1 ))
                        _ssh_check_report_diff "$ref_key" "$cur_ports" "$ref_val" "$reason"
                    fi
                fi
                ;;

            hostkey)
                total_count=$(( total_count + 1 ))
                local cur_hk="<default (rsa/ecdsa/ed25519)>"
                if (( ${#hostkeys[@]} > 0 )); then
                    printf -v cur_hk '%s, ' "${hostkeys[@]}"
                    cur_hk="${cur_hk%, }"
                fi
                if (( ${#hostkeys[@]} == 1 )) && [[ "${hostkeys[0]}" == "$ref_val" ]]; then
                    ok_count=$(( ok_count + 1 ))
                    (( show_all == 1 )) && printf '[ok] %s = %s\n\n' "$ref_key" "$cur_hk"
                else
                    change_count=$(( change_count + 1 ))
                    _ssh_check_report_diff "$ref_key" "$cur_hk" "$ref_val" "$reason"
                fi
                ;;

            allowusers|allowgroups)
                total_count=$(( total_count + 1 ))
                local cur_allow=""
                if (( ${#allow_users[@]} > 0 )); then
                    printf -v cur_allow 'AllowUsers %s' "${allow_users[*]}"
                fi
                if (( ${#allow_groups[@]} > 0 )); then
                    cur_allow+="${cur_allow:+; }AllowGroups ${allow_groups[*]}"
                fi
                if [[ -n "$cur_allow" ]]; then
                    ok_count=$(( ok_count + 1 ))
                    (( show_all == 1 )) && printf '[ok] %s = %s\n\n' "$ref_key" "$cur_allow"
                else
                    change_count=$(( change_count + 1 ))
                    _ssh_check_report_diff "$ref_key" "<not set (all users allowed)>" "AllowUsers <your_user> (or AllowGroups <group>)" "$reason"
                fi
                ;;

            subsystem)
                total_count=$(( total_count + 1 ))
                read -r subsys_name subsys_cmd <<<"$ref_val"
                subsys_cmd=$(_ssh_check_trim "$subsys_cmd")
                cur_val="${cur["subsystem:${subsys_name,,}"]:-<not set>}"
                if [[ "$cur_val" == "$subsys_cmd" ]]; then
                    ok_count=$(( ok_count + 1 ))
                    (( show_all == 1 )) && printf '[ok] %s %s = %s\n\n' "$ref_key" "$subsys_name" "$cur_val"
                else
                    change_count=$(( change_count + 1 ))
                    _ssh_check_report_diff "$ref_key $subsys_name" "$cur_val" "$subsys_cmd" "$reason"
                fi
                ;;

            debianbanner)
                # DebianBanner only exists on Debian/Ubuntu patched OpenSSH.
                if [[ -z "${cur[debianbanner]+x}" ]]; then
                    continue
                fi
                total_count=$(( total_count + 1 ))
                cur_val="${cur[debianbanner]}"
                if [[ "${cur_val,,}" == "${ref_val,,}" ]]; then
                    ok_count=$(( ok_count + 1 ))
                    (( show_all == 1 )) && printf '[ok] %s = %s\n\n' "$ref_key" "$cur_val"
                else
                    change_count=$(( change_count + 1 ))
                    _ssh_check_report_diff "$ref_key" "$cur_val" "$ref_val" "$reason"
                fi
                ;;

            logingracetime)
                total_count=$(( total_count + 1 ))
                cur_val="${cur[logingracetime]:-<not set>}"
                local cur_sec ref_sec
                cur_sec=$(_ssh_check_time_to_sec "$cur_val" 2>/dev/null || printf '%s' "$cur_val")
                ref_sec=$(_ssh_check_time_to_sec "$ref_val" 2>/dev/null || printf '%s' "$ref_val")
                if [[ "$cur_sec" == "$ref_sec" ]]; then
                    ok_count=$(( ok_count + 1 ))
                    (( show_all == 1 )) && printf '[ok] %s = %ss\n\n' "$ref_key" "$cur_sec"
                else
                    change_count=$(( change_count + 1 ))
                    _ssh_check_report_diff "$ref_key" "${cur_val}s" "$ref_val" "$reason"
                fi
                ;;

            permitrootlogin)
                total_count=$(( total_count + 1 ))
                cur_val="${cur[permitrootlogin]:-<not set>}"
                if [[ "$(_ssh_check_norm_rootlogin "$cur_val")" == "$(_ssh_check_norm_rootlogin "$ref_val")" ]]; then
                    ok_count=$(( ok_count + 1 ))
                    (( show_all == 1 )) && printf '[ok] %s = %s\n\n' "$ref_key" "$cur_val"
                else
                    change_count=$(( change_count + 1 ))
                    _ssh_check_report_diff "$ref_key" "$cur_val" "$ref_val" "$reason"
                fi
                ;;

            *)
                total_count=$(( total_count + 1 ))
                if [[ -z "${cur[$ref_l]+x}" ]]; then
                    cur_val="<not set>"
                else
                    cur_val="${cur[$ref_l]}"
                fi
                if [[ "${cur_val,,}" == "${ref_val,,}" ]]; then
                    ok_count=$(( ok_count + 1 ))
                    (( show_all == 1 )) && printf '[ok] %s = %s\n\n' "$ref_key" "$cur_val"
                else
                    change_count=$(( change_count + 1 ))
                    _ssh_check_report_diff "$ref_key" "$cur_val" "$ref_val" "$reason"
                fi
                ;;
        esac
    done < <(_ssh_check_parse_ref "$ref_cfg")

    echo "summary: $change_count parameter(s) to change, $ok_count ok (checked $total_count)"
}

cmd_register "ssh check-config" ssh_check_config "[options]" "compare sshd config against recommended baseline"
cmd_complete "ssh check-config" _ssh_check_config_complete
