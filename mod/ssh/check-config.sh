#!/usr/bin/env bash
# mod/ssh/check-config.sh — 57u44 `ssh check-config`: compares the active
# OpenSSH server configuration against mod/ssh/sshd_recommended.conf
# parameter by parameter and prints the parameters that should be changed
# with the reason why. It also reports Match overrides, AcceptEnv, settings
# outside the baseline that differ from the sshd default, unsafe config file
# permissions and, for the system config, settings and listeners the running
# sshd gets from outside that file.
# The baseline describes the full level (OpenSSH 10.6+): every recommendation
# is first tried on the installed sshd, so an older server is advised only
# what it supports, and what it lacks is listed separately.
# Refuses to run (status 1) on OpenSSH older than 9.0 and advises upgrading.

_SSH_CHECK_DEFAULT_SERVER_CFG="/etc/ssh/sshd_config"
_SSH_CHECK_DEFAULT_REF_CFG="$ROOT_DIR/mod/ssh/sshd_recommended.conf"

# Oldest OpenSSH major version `ssh check-config` accepts: older servers lack
# most of the directives and algorithms the recommended baseline relies on.
_SSH_CHECK_MIN_MAJOR=9

# Host key algorithm a server must offer whenever its sshd supports it: the
# hybrid post-quantum signature added in OpenSSH 10.6.
_SSH_CHECK_PQ_HOSTKEY_ALG="ssh-mldsa44-ed25519"

# Baseline directives that hold a comma-separated algorithm list: names the
# installed sshd does not know are dropped from the recommendation, and a
# list narrower than the recommended one is accepted.
_SSH_CHECK_ALG_KEYS=" kexalgorithms ciphers macs pubkeyacceptedalgorithms hostkeyalgorithms casignaturealgorithms "

# Baseline directives only some builds have (vendor patches, compile-time
# features): where sshd lacks one, there is nothing to switch off.
_SSH_CHECK_OPTIONAL_KEYS=" debianbanner gssapikeyexchange gssapiauthentication kerberosauthentication usepam printlastlog "

# Channel types a ChannelTimeout pattern can apply to (sshd_config(5); sshd
# labels a session session:shell, session:command or session:subsystem:NAME
# once it knows what runs in it), plus the `global` timeout.
_SSH_CHECK_CHANNEL_TYPES=(
    global session session:shell session:command session:subsystem:sftp
    agent-connection direct-tcpip direct-streamlocal@openssh.com
    forwarded-tcpip forwarded-streamlocal@openssh.com tun-connection x11-connection
)

# Settings outside the baseline that may differ from the sshd default without
# weakening the server: host-specific values, pure restrictions, and knobs of
# features the baseline switches off as a whole (whole families of those are
# skipped by prefix in _ssh_check_sweep_ignored).
_SSH_CHECK_SWEEP_IGNORE=" \
port listenaddress hostkey hostcertificate hostkeyagent pidfile rdomain \
allowusers allowgroups denyusers denygroups subsystem acceptenv \
chrootdirectory forcecommand revokedkeys permitopen permitlisten permittty \
refuseconnection requiredrsasize persourcenetblocksize \
ipqos logverbose warnweakcrypto modulifile xauthlocation agentsocketpath \
authorizedkeyscommanduser authorizedprincipalscommanduser \
ignoreuserknownhosts challengeresponseauthentication "

# _ssh_check_config_usage — prints usage for `ssh check-config`.
_ssh_check_config_usage() {
    cat >&2 <<'EOF'
usage: ssh check-config [options]

Compares the active sshd configuration against the recommended baseline
parameter by parameter and reports parameters that need to be changed.
A value stricter than the baseline (a lower limit, a shorter timeout, a
narrower algorithm list) counts as ok.

Requires OpenSSH 9.0 or newer: on an older server it exits with status 1
and advises upgrading first. The baseline is the full level of OpenSSH
10.6+; on an older server the advice is narrowed to what its sshd
supports and what needs an upgrade is listed separately.

options:
  -f, --file <path>     sshd_config file to inspect (default /etc/ssh/sshd_config)
  -c, --config <path>   recommended baseline config (default mod/ssh/sshd_recommended.conf)
  -a, --all             also print parameters that already match
  -s, --strict          exit with status 1 if any parameter needs changes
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
    printf '%s\n' -f --file -c --config -a --all -s --strict -h --help
}

# _ssh_check_find_sshd — prints the path to the sshd binary.
_ssh_check_find_sshd() {
    PATH="$PATH:/usr/sbin:/sbin" command -v sshd 2>/dev/null
}

# _ssh_check_sshd_version SSHD_BIN — prints the OpenSSH version of SSHD_BIN
# as "MAJOR MINOR" (e.g. "10 0"); returns 1 if it cannot be determined.
# `sshd -V` exists since OpenSSH 9.2; older servers reject the flag but
# print the same version line above their usage text, so one parse fits both.
_ssh_check_sshd_version() {
    local sshd_bin="$1" out re='OpenSSH_[A-Za-z_]*([0-9]+)\.([0-9]+)'

    out=$("$sshd_bin" -V 2>&1) || true
    [[ "$out" =~ $re ]] || return 1
    printf '%d %d' "$((10#${BASH_REMATCH[1]}))" "$((10#${BASH_REMATCH[2]}))"
}

# _ssh_check_trim STR — trims leading/trailing whitespace and collapses
# internal runs of whitespace to single spaces.
_ssh_check_trim() {
    local -a words
    read -r -a words <<<"$1"
    printf '%s' "${words[*]}"
}

# _ssh_check_split_kv LINE KEY_OUT VAL_OUT — splits an sshd_config line into
# keyword and argument, supporting both whitespace and `=` separators and
# stripping surrounding double quotes on a single quoted value.
_ssh_check_split_kv() {
    local line="$1"
    local -n _k_out="$2"
    local -n _v_out="$3"
    local k="" v="" quoted_kw_re='^([^[:space:]"=]*)"([^"]*)"(.*)$'

    line="${line#"${line%%[![:space:]]*}"}"
    line="${line%"${line##*[![:space:]]}"}"

    # sshd drops one pair of double quotes from the keyword itself, so
    # `"Match" User x` and `Ma"tch" User x` both open a Match block.
    if [[ "$line" =~ $quoted_kw_re ]]; then
        line="${BASH_REMATCH[1]}${BASH_REMATCH[2]} ${BASH_REMATCH[3]}"
    fi

    if [[ "$line" =~ ^([A-Za-z][A-Za-z0-9]*)[[:space:]]*=[[:space:]]*(.*)$ ]]; then
        k="${BASH_REMATCH[1]}"
        v="${BASH_REMATCH[2]}"
    elif [[ "$line" =~ ^([A-Za-z][A-Za-z0-9]*)[[:space:]]+(.*)$ ]]; then
        k="${BASH_REMATCH[1]}"
        v="${BASH_REMATCH[2]}"
    else
        k="$line"
        v=""
    fi

    v=$(_ssh_check_trim "$v")
    if [[ "$v" == \"*\" && "$v" != *\"*\"*\"* ]]; then
        v="${v#\"}"
        v="${v%\"}"
    fi

    _k_out="$k"
    _v_out="$v"
}

# _ssh_check_time_to_sec STR — converts an OpenSSH time value (e.g. 20s,
# 5m, 1h, 1m30s, 120) to integer seconds; returns 1 if not a valid duration.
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

# _ssh_check_bytes_to_int STR — converts OpenSSH RekeyLimit byte size
# (`default`, `0`, `<N>[KMG]`) to integer bytes (0 for `default`).
_ssh_check_bytes_to_int() {
    local s="${1,,}" num unit
    case "$s" in
        default|0)
            printf '0'
            return 0
            ;;
    esac
    if [[ "$s" =~ ^([0-9]+)([kmg]?)$ ]]; then
        num="${BASH_REMATCH[1]}"
        unit="${BASH_REMATCH[2]}"
        case "$unit" in
            "") printf '%d' "$((10#$num))" ;;
            k)  printf '%d' "$((10#$num * 1024))" ;;
            m)  printf '%d' "$((10#$num * 1048576))" ;;
            g)  printf '%d' "$((10#$num * 1073741824))" ;;
        esac
        return 0
    fi
    return 1
}

# _ssh_check_norm_rekey VAL — normalizes `RekeyLimit <bytes> [time]` into
# `<bytes_int> <seconds_int>` (matching `sshd -T` output format).
_ssh_check_norm_rekey() {
    local b_tok="" t_tok="none" b_int t_int
    read -r b_tok t_tok <<<"$1"
    t_tok="${t_tok:-none}"

    b_int=$(_ssh_check_bytes_to_int "$b_tok") || return 1
    if [[ "${t_tok,,}" == "none" || "$t_tok" == "0" ]]; then
        t_int=0
    else
        t_int=$(_ssh_check_time_to_sec "$t_tok") || return 1
    fi
    printf '%s %s' "$b_int" "$t_int"
}

# _ssh_check_fmt_rekey VAL — formats raw `sshd -T` RekeyLimit (`0 0`,
# `0 3600`) into readable `default none` / `default 3600s`.
_ssh_check_fmt_rekey() {
    local b="" t="" b_str t_str
    read -r b t <<<"$1"
    [[ "$b" == "0" ]] && b_str="default" || b_str="$b"
    [[ -z "$t" || "$t" == "0" ]] && t_str="none" || t_str="${t}s"
    printf '%s %s' "$b_str" "$t_str"
}

# _ssh_check_norm_rootlogin VAL — normalizes PermitRootLogin synonyms.
_ssh_check_norm_rootlogin() {
    local v="${1,,}"
    case "$v" in
        without-password) printf 'prohibit-password' ;;
        *)                printf '%s' "$v" ;;
    esac
}

# _ssh_check_norm_bool VAL — lowercases VAL and folds the two spellings of a
# flag into yes/no (OpenSSH 10.6 prints some flags as true/false).
_ssh_check_norm_bool() {
    local v="${1,,}"
    case "$v" in
        true)  printf 'yes' ;;
        false) printf 'no' ;;
        *)     printf '%s' "$v" ;;
    esac
}

# _ssh_check_display KEY VAL — formats the raw `sshd -T` value VAL of the
# lowercase directive KEY for the report (seconds get their unit, RekeyLimit
# its `default`/`none` words).
_ssh_check_display() {
    case "$1" in
        logingracetime|unusedconnectiontimeout)
            if [[ "$2" =~ ^[0-9]+$ ]]; then
                printf '%ss' "$2"
                return 0
            fi
            ;;
        rekeylimit)
            if [[ "$2" =~ ^[0-9]+([[:space:]]+[0-9]+)?$ ]]; then
                _ssh_check_fmt_rekey "$2"
                return 0
            fi
            ;;
    esac
    printf '%s' "$2"
}

# _ssh_check_list_within CUR REF — succeeds when the comma-separated list CUR
# is not empty and names nothing outside the comma-separated list REF.
_ssh_check_list_within() {
    local ref=",${2,,}," item
    local -a items=()

    IFS=',' read -r -a items <<<"${1,,}"
    (( ${#items[@]} > 0 )) || return 1
    for item in "${items[@]}"; do
        [[ -n "$item" && "$ref" == *",$item,"* ]] || return 1
    done
    return 0
}

# _ssh_check_int_within VAL MIN MAX — succeeds when VAL is an integer in
# MIN..MAX.
_ssh_check_int_within() {
    [[ "$1" =~ ^[0-9]+$ ]] && (( 10#$1 >= 10#$2 && 10#$1 <= 10#$3 ))
}

# _ssh_check_channel_match TYPE PATTERN — succeeds when the ChannelTimeout
# PATTERN applies to the channel TYPE the way sshd decides it: `*` and `?`
# are wildcards, and the `global` timeout answers only to its own name.
_ssh_check_channel_match() {
    local type="$1" pat="$2"

    if [[ "$type" == "global" || "$pat" == "global" ]]; then
        [[ "$type" == "$pat" ]]
        return
    fi
    pat="${pat//\\/\\\\}"
    pat="${pat//[/\\[}"
    pat="${pat//]/\\]}"
    # shellcheck disable=SC2053  # unquoted on purpose: PATTERN is a glob
    [[ "$type" == $pat ]]
}

# _ssh_check_value_ok KEY CUR REF — succeeds when the current value CUR of
# the lowercase directive KEY is at least as strict as the recommended REF:
# equal to it, or tighter where "tighter" has one clear meaning (a lower
# limit, a shorter timeout, a narrower algorithm list). Advising to loosen
# such a value back to the baseline would weaken the server. A value that
# switches the limit off (0, none) never counts as tighter.
_ssh_check_value_ok() {
    local key="$1" cur="$2" ref="$3"
    local a b c x y z tok type found
    local re_startups='^([0-9]+):([0-9]+):([0-9]+)$' re_timeout='^([^=[:space:]]+)=([^[:space:]]+)$'
    local -a toks=()

    case "$key" in
        kexalgorithms|ciphers|macs|pubkeyacceptedalgorithms|casignaturealgorithms)
            _ssh_check_list_within "$cur" "$ref"
            return
            ;;

        hostkeyalgorithms)
            _ssh_check_list_within "$cur" "$ref" || return 1
            # Narrowing the list must not drop the post-quantum signature.
            [[ ",${ref,,}," != *",$_SSH_CHECK_PQ_HOSTKEY_ALG,"* || ",${cur,,}," == *",$_SSH_CHECK_PQ_HOSTKEY_ALG,"* ]]
            return
            ;;

        maxauthtries|clientaliveinterval|clientalivecountmax|persourcemaxstartups)
            if [[ "$ref" =~ ^[0-9]+$ ]] && (( 10#$ref >= 1 )); then
                _ssh_check_int_within "$cur" 1 "$ref"
                return
            fi
            ;;

        maxsessions)
            if [[ "$ref" =~ ^[0-9]+$ ]]; then
                _ssh_check_int_within "$cur" 0 "$ref"
                return
            fi
            ;;

        logingracetime|unusedconnectiontimeout)
            x=$(_ssh_check_time_to_sec "$ref") || x="${ref,,}"
            a=$(_ssh_check_time_to_sec "$cur") || a="${cur,,}"
            if [[ "$x" =~ ^[0-9]+$ ]] && (( x >= 1 )); then
                [[ "$a" =~ ^[0-9]+$ ]] && (( a >= 1 && a <= x ))
            else
                [[ "$a" == "$x" ]]
            fi
            return
            ;;

        maxstartups)
            # start:rate:full — refuse earlier (lower start/full) and harder (higher rate).
            if [[ "$ref" =~ $re_startups ]]; then
                x="${BASH_REMATCH[1]}" y="${BASH_REMATCH[2]}" z="${BASH_REMATCH[3]}"
                [[ "$cur" =~ $re_startups ]] || return 1
                a="${BASH_REMATCH[1]}" b="${BASH_REMATCH[2]}" c="${BASH_REMATCH[3]}"
                (( 10#$a >= 1 && 10#$a <= 10#$x && 10#$b >= 10#$y && 10#$c >= 10#$a && 10#$c <= 10#$z ))
                return
            fi
            ;;

        rekeylimit)
            if tok=$(_ssh_check_norm_rekey "$ref"); then
                read -r x y <<<"$tok"
                tok=$(_ssh_check_norm_rekey "$cur") || return 1
                read -r a b <<<"$tok"
                # 0 bytes is the cipher's own limit, which an explicit size can
                # only lower; 0 seconds is no time-based rekeying at all.
                (( x == 0 || (a >= 1 && a <= x) )) && (( y == 0 || (b >= 1 && b <= y) ))
                return
            fi
            ;;

        pubkeyauthoptions)
            read -r -a toks <<<"${ref,,}"
            for tok in "${toks[@]}"; do
                [[ "$tok" == "none" || " ${cur,,} " == *" $tok "* ]] || return 1
            done
            read -r -a toks <<<"${cur,,}"
            for tok in "${toks[@]}"; do
                case "$tok" in
                    touch-required|verify-required|max-pk-ok:0) ;;
                    *) [[ " ${ref,,} " == *" $tok "* ]] || return 1 ;;
                esac
            done
            return 0
            ;;

        channeltimeout)
            # sshd gives a channel the interval of the first `type=interval`
            # pair whose pattern matches its type. So every channel type the
            # recommended pair covers must get an interval that is set and no
            # longer than recommended; a longer pair in front would shadow it.
            if [[ "$ref" =~ $re_timeout ]] && x=$(_ssh_check_time_to_sec "${BASH_REMATCH[2]}") && (( x >= 1 )); then
                y="${BASH_REMATCH[1]}"
                read -r -a toks <<<"$cur"
                for type in "${_SSH_CHECK_CHANNEL_TYPES[@]}"; do
                    _ssh_check_channel_match "$type" "$y" || continue
                    found=0
                    for tok in "${toks[@]}"; do
                        [[ "$tok" == *=* ]] || continue
                        _ssh_check_channel_match "$type" "${tok%%=*}" || continue
                        a=$(_ssh_check_time_to_sec "${tok#*=}") || return 1
                        (( a >= 1 && a <= x )) || return 1
                        found=1
                        break
                    done
                    (( found == 1 )) || return 1
                done
                return 0
            fi
            ;;

        syslogfacility)
            # AUTHPRIV is the private twin of AUTH (the default on RHEL-family systems).
            [[ "${cur^^}" == "${ref^^}" || ( "${ref^^}" == "AUTH" && "${cur^^}" == "AUTHPRIV" ) ]]
            return
            ;;

        permitrootlogin)
            [[ "$(_ssh_check_norm_rootlogin "$cur")" == "$(_ssh_check_norm_rootlogin "$ref")" ]]
            return
            ;;
    esac

    [[ "$(_ssh_check_norm_bool "$cur")" == "$(_ssh_check_norm_bool "$ref")" ]]
}

# _ssh_check_penalties_weaker CUR DEFAULT — compares two `sshd -T`
# PerSourcePenalties values and prints the names of the penalties CUR sets
# weaker than DEFAULT: a shorter ban, a lower cap (max) or a higher threshold
# before bans start (min).
_ssh_check_penalties_weaker() {
    awk -v cur="$1" -v def="$2" 'BEGIN {
        n = split(def, d, " ")
        for (i = 1; i <= n; i++) { if (split(d[i], kv, ":") == 2) dv[kv[1]] = kv[2] }
        n = split(cur, c, " ")
        for (i = 1; i <= n; i++) { if (split(c[i], kv, ":") == 2) cv[kv[1]] = kv[2] }
        m = split("crash authfail noauth invaliduser grace-exceeded refuseconnection max", up, " ")
        out = ""
        for (i = 1; i <= m; i++) {
            k = up[i]
            if ((k in dv) && (k in cv) && cv[k] + 0 < dv[k] + 0) out = out " " k
        }
        if (("min" in dv) && ("min" in cv) && cv["min"] + 0 > dv["min"] + 0) out = out " min"
        print substr(out, 2)
    }'
}

# _ssh_check_hostkey_alg PATH — prints the plain host key algorithm a default
# style host key file name stands for (/etc/ssh/ssh_host_ed25519_key ->
# ssh-ed25519); prints nothing for a name that does not follow the pattern.
_ssh_check_hostkey_alg() {
    local base="${1##*/}"
    [[ "$base" =~ ^ssh_host_(.+)_key$ ]] || return 0
    printf 'ssh-%s' "${BASH_REMATCH[1]//_/-}"
}

# _ssh_check_in_userns — succeeds inside a user namespace, where files of the
# real root can show up as owned by the overflow uid 65534.
_ssh_check_in_userns() {
    local a="" b="" c=""
    [[ -r /proc/self/uid_map ]] || return 1
    read -r a b c < /proc/self/uid_map || return 1
    [[ "$a $b $c" != "0 0 4294967295" ]]
}

# _ssh_check_scan_files CONFIG_FILE IS_LIVE HOSTKEYS_NAMEREF MATCHES_NAMEREF BADPERMS_NAMEREF
# — walks CONFIG_FILE and its Include'd files to collect:
#   1) global HostKey paths (needed when non-root sshd -T uses -h),
#   2) active Match block locations (`file:line (Match ...)`),
#   3) config files writable by group/others; for the live system config
#      (IS_LIVE=1) also their directories and anything not owned by root.
_ssh_check_scan_files() {
    local root_cfg="$1" is_live="$2"
    local -n _hk_out="$3"
    local -n _match_out="$4"
    local -n _perms_out="$5"
    local inc_dir in_match=0 root_uids="0"
    local -A visited=() visited_dirs=()

    # sshd resolves a relative Include against its own config directory, not
    # against the directory of the including file.
    inc_dir=$(dirname -- "$_SSH_CHECK_DEFAULT_SERVER_CFG")
    _ssh_check_in_userns && root_uids="0 65534"

    # Follows symlinks: what matters is who can change the file sshd reads.
    _ssh_check_perm_issue() {
        local path="$1" kind="$2" st="" mode="" uid=""

        st=$(stat -L -c '%a %u' -- "$path" 2>/dev/null) || return 0
        read -r mode uid <<<"$st"
        if (( (8#$mode & 8#022) != 0 )); then
            _perms_out+=("$path ($kind, mode $mode: group/world-writable)")
        elif (( is_live == 1 )) && [[ " $root_uids " != *" $uid "* ]]; then
            _perms_out+=("$path ($kind, owner uid $uid: not root)")
        fi
    }

    _ssh_check_walk_file() {
        local file="$1" line key val pat inc dir saved_match lineno=0
        local -a inc_pats=() inc_files=()

        [[ -r "$file" ]] || return 0
        [[ -n "${visited[$file]+x}" ]] && return 0
        visited["$file"]=1

        _ssh_check_perm_issue "$file" file
        if (( is_live == 1 )); then
            # Whoever can write the directory can replace the file or add a drop-in.
            dir=$(dirname -- "$file")
            if [[ -z "${visited_dirs[$dir]+x}" ]]; then
                visited_dirs["$dir"]=1
                _ssh_check_perm_issue "$dir" directory
            fi
        fi

        while IFS= read -r line || [[ -n "$line" ]]; do
            lineno=$(( lineno + 1 ))
            line="${line#"${line%%[![:space:]]*}"}"
            [[ -z "$line" || "$line" == \#* ]] && continue

            _ssh_check_split_kv "$line" key val
            case "${key,,}" in
                match)
                    in_match=1
                    _match_out+=("$file:$lineno (Match $val)")
                    ;;
                include)
                    read -r -a inc_pats <<<"$val"
                    for pat in "${inc_pats[@]}"; do
                        pat="${pat#\"}"
                        pat="${pat%\"}"
                        [[ "$pat" == /* ]] || pat="$inc_dir/$pat"
                        mapfile -t inc_files < <(compgen -G "$pat" | LC_ALL=C sort)
                        for inc in "${inc_files[@]}"; do
                            # A Match block opened inside an included file ends with that file.
                            saved_match="$in_match"
                            _ssh_check_walk_file "$inc"
                            in_match="$saved_match"
                        done
                    done
                    ;;
                hostkey)
                    if (( in_match == 0 )) && [[ -n "$val" ]]; then
                        _hk_out+=("$val")
                    fi
                    ;;
            esac
        done < "$file"
    }

    _ssh_check_walk_file "$root_cfg"
    unset -f _ssh_check_walk_file _ssh_check_perm_issue
}

# _ssh_check_run_sshd_t SSHD_BIN CONFIG_FILE HOSTKEY ERR_FILE — prints the
# `sshd -T` output for CONFIG_FILE. A non-empty HOSTKEY is passed with -h, so
# a non-root run does not abort on the unreadable /etc/ssh/ssh_host_*_key.
_ssh_check_run_sshd_t() {
    local sshd_bin="$1" cfg="$2" hk="$3" err_file="$4" out rc=0
    local -a args=(-T -f "$cfg")

    [[ -n "$hk" ]] && args+=(-h "$hk")

    out=$("$sshd_bin" "${args[@]}" 2>"$err_file") || rc=$?
    if (( rc != 0 )) && grep -qi 'Match' "$err_file" 2>/dev/null; then
        rc=0
        out=$("$sshd_bin" "${args[@]}" -C "user=nobody,host=localhost,addr=127.0.0.1" 2>"$err_file") || rc=$?
    fi

    if (( rc != 0 )); then
        echo "57u44: $sshd_bin -T failed for $cfg:" >&2
        cat "$err_file" >&2
        return 1
    fi

    printf '%s\n' "$out"
}

# _ssh_check_load_dump DUMP VALUES_NAMEREF — indexes `sshd -T` output by
# lowercase keyword: VALUES gets all values of a keyword joined with "; "
# (most keywords print once).
_ssh_check_load_dump() {
    local -n _values="$2"
    local line k v kl

    while IFS= read -r line; do
        [[ -n "$line" ]] || continue
        read -r k v <<<"$line"
        kl="${k,,}"
        v=$(_ssh_check_trim "$v")
        _values["$kl"]="${_values[$kl]:+${_values[$kl]}; }$v"
    done <<<"$1"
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

        _ssh_check_split_kv "$line" key val
        [[ -n "$key" && -n "$val" ]] || { reason=""; continue; }

        printf '%s\x1f%s\x1f%s\0' "$key" "$val" "${reason:-Recommended security baseline setting}"
        reason=""
    done < "$ref_file"
}

# _ssh_check_adapt_ref SSHD_BIN WORK_DIR HOSTKEY KEYS_NAMEREF VALS_NAMEREF STATE_NAMEREF UNAVAIL_NAMEREF
# — narrows the baseline (parallel arrays KEYS/VALS) to what the installed
# sshd supports by trying each directive on it, so that no advice can stop
# sshd from starting. STATE gets one word per directive:
#   ok           checked as (possibly narrowed) VALS says,
#   skip         a vendor/compile-time directive this build does not have,
#   unavailable  needs a newer OpenSSH (described in UNAVAIL).
# Algorithm lists lose only the names sshd does not know (also described in
# UNAVAIL). Returns 1, leaving the baseline as it is, if this sshd cannot
# validate even an empty config.
_ssh_check_adapt_ref() {
    local sshd_bin="$1" work="$2" hk="$3"
    local -n _keys="$4"
    local -n _vals="$5"
    local -n _state="$6"
    local -n _unavail="$7"
    local i key_l item kept dropped probe="$work/probe.conf"
    local -a items=() args=(-t -f "$probe")

    [[ -n "$hk" ]] && args+=(-h "$hk")

    for i in "${!_keys[@]}"; do
        _state[i]="ok"
    done

    : > "$probe"
    "$sshd_bin" "${args[@]}" >/dev/null 2>&1 || return 1

    # Host-specific directives (ports, key files, account names) are not
    # version-dependent and would fail a probe for unrelated reasons.
    for i in "${!_keys[@]}"; do
        case "${_keys[i],,}" in
            port|hostkey|allowusers|allowgroups) continue ;;
        esac
        printf '%s %s\n' "${_keys[i]}" "${_vals[i]}"
    done > "$probe"
    # A server that takes the whole baseline needs no narrowing.
    "$sshd_bin" "${args[@]}" >/dev/null 2>&1 && return 0

    for i in "${!_keys[@]}"; do
        key_l="${_keys[i],,}"
        case "$key_l" in
            port|hostkey|allowusers|allowgroups) continue ;;
        esac

        printf '%s %s\n' "${_keys[i]}" "${_vals[i]}" > "$probe"
        "$sshd_bin" "${args[@]}" >/dev/null 2>&1 && continue

        if [[ "$_SSH_CHECK_ALG_KEYS" == *" $key_l "* ]]; then
            kept=""
            dropped=""
            IFS=',' read -r -a items <<<"${_vals[i]}"
            for item in "${items[@]}"; do
                printf '%s %s\n' "${_keys[i]}" "$item" > "$probe"
                if "$sshd_bin" "${args[@]}" >/dev/null 2>&1; then
                    kept+="${kept:+,}$item"
                else
                    dropped+="${dropped:+, }$item"
                fi
            done
            if [[ -n "$kept" ]]; then
                _vals[i]="$kept"
                _unavail+=("${_keys[i]}: $dropped")
                continue
            fi
        fi

        if [[ "$_SSH_CHECK_OPTIONAL_KEYS" == *" $key_l "* ]]; then
            _state[i]="skip"
        else
            _state[i]="unavailable"
            _unavail+=("${_keys[i]} ${_vals[i]}")
        fi
    done
    return 0
}

# _ssh_check_ephemeral_range LOW_NAMEREF HIGH_NAMEREF — reads the kernel's
# ephemeral port range from /proc/sys/net/ipv4/ip_local_port_range (default
# 32768..60999). Static daemon ports inside this range risk startup failure
# if an outbound socket claims the port before sshd binds it.
_ssh_check_ephemeral_range() {
    local -n _low_out="$1"
    local -n _high_out="$2"
    local lo=32768 hi=60999

    if [[ -r /proc/sys/net/ipv4/ip_local_port_range ]]; then
        read -r lo hi < /proc/sys/net/ipv4/ip_local_port_range || true
    fi
    [[ "$lo" =~ ^[0-9]+$ ]] || lo=32768
    [[ "$hi" =~ ^[0-9]+$ ]] || hi=60999

    _low_out="$lo"
    _high_out="$hi"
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

# _ssh_check_random_free_port EPH_LOW EPH_HIGH [EXTRA_USED...] — picks a
# random free TCP port strictly above 25000 (25001..65535) and outside the
# kernel ephemeral range EPH_LOW..EPH_HIGH.
_ssh_check_random_free_port() {
    local eph_low="$1" eph_high="$2"
    shift 2
    local -A used=()
    local -a _used_list=()
    local p cand idx tries=0
    local r1_lo=25001 r1_hi=$(( eph_low - 1 )) r1_len=0
    local r2_lo=$(( eph_high + 1 )) r2_hi=65535 r2_len=0
    (( r2_lo < 25001 )) && r2_lo=25001
    (( r1_hi >= r1_lo )) && r1_len=$(( r1_hi - r1_lo + 1 ))
    (( r2_hi >= r2_lo )) && r2_len=$(( r2_hi - r2_lo + 1 ))
    local pool_len=$(( r1_len + r2_len ))

    if (( pool_len <= 0 )); then
        echo "57u44: no non-ephemeral ports available above 25000 (ephemeral: ${eph_low}-${eph_high})" >&2
        return 1
    fi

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

    while (( tries < 200 )); do
        if command -v shuf >/dev/null 2>&1; then
            idx=$(shuf -i "0-$(( pool_len - 1 ))" -n 1)
        elif [[ -r /dev/urandom ]] && command -v od >/dev/null 2>&1; then
            idx=$(od -An -tu4 -N4 /dev/urandom | awk -v n="$pool_len" '{ print $1 % n }')
        else
            idx=$(( ( (RANDOM << 15) ^ RANDOM ) % pool_len ))
        fi

        if (( idx < r1_len )); then
            cand=$(( r1_lo + idx ))
        else
            cand=$(( r2_lo + (idx - r1_len) ))
        fi

        if [[ -z "${used[$cand]+x}" ]]; then
            printf '%s\n' "$cand"
            return 0
        fi
        tries=$(( tries + 1 ))
    done

    echo "57u44: failed to find a free non-ephemeral port above 25000 after 200 attempts" >&2
    return 1
}

# _ssh_check_allowlist_issue IS_LIVE_CFG USERS_NAMEREF GROUPS_NAMEREF —
# prints an issue description if AllowUsers / AllowGroups is missing, uses
# wildcards that permit everyone, or (on the live host config) references
# only nonexistent accounts / the unedited `deploy_user` placeholder.
_ssh_check_allowlist_issue() {
    local is_live="$1"
    local -n _users="$2"
    local -n _groups="$3"
    local u g acct any_valid_user=0 has_wildcard_user=0

    if (( ${#_users[@]} == 0 && ${#_groups[@]} == 0 )); then
        printf '<not set (all users allowed)>'
        return 1
    fi

    for u in "${_users[@]}"; do
        acct="${u%%@*}"
        if [[ -z "$acct" || "$acct" =~ ^[*?]+$ ]]; then
            printf 'AllowUsers %s (wildcard allows all accounts)' "${_users[*]}"
            return 1
        fi
        if (( is_live == 1 )) && [[ "$acct" == "deploy_user" ]] && ! id -u deploy_user >/dev/null 2>&1; then
            printf "AllowUsers %s (placeholder 'deploy_user' does not exist on this host)" "${_users[*]}"
            return 1
        fi
        if [[ "$acct" == *[\*?]* ]]; then
            has_wildcard_user=1
        elif (( is_live == 1 )) && id -u "$acct" >/dev/null 2>&1; then
            any_valid_user=1
        fi
    done

    for g in "${_groups[@]}"; do
        if [[ -z "$g" || "$g" =~ ^[*?]+$ ]]; then
            printf 'AllowGroups %s (wildcard allows all groups)' "${_groups[*]}"
            return 1
        fi
    done

    if (( is_live == 1 && ${#_users[@]} > 0 && ${#_groups[@]} == 0 && has_wildcard_user == 0 && any_valid_user == 0 )); then
        printf 'AllowUsers %s (none of the listed users exist on this host — risk of SSH lockout)' "${_users[*]}"
        return 1
    fi

    return 0
}

# _ssh_check_sweep_ignored KEY — succeeds for a lowercase `sshd -T` keyword
# outside the baseline that may differ from the sshd default without
# weakening the server (see _SSH_CHECK_SWEEP_IGNORE). The prefixes cover the
# knobs of features the baseline pins off: GSSAPI and Kerberos (apart from
# their pinned switches), X11, forwarded sockets and host-based login.
_ssh_check_sweep_ignored() {
    case "$1" in
        gssapi*|kerberos*|x11*|streamlocal*|hostbased*) return 0 ;;
    esac
    [[ "$_SSH_CHECK_SWEEP_IGNORE" == *" $1 "* ]]
}

# _ssh_check_runtime_issues OUT_NAMEREF [PORT...] — collects ways the running
# sshd gets settings or listeners that the system config file does not show,
# as records "WHAT \x1f CURRENT \x1f RECOMMENDED \x1f WHY" in OUT:
#   1) sshd command-line options kept in the service environment file,
#   2) options on the command line of the running listener,
#   3) active systemd sockets that feed sshd from an address other than a
#      configured PORT.
_ssh_check_runtime_issues() {
    local -n _out="$1"
    shift
    local -a ports=("$@") toks=() units=()
    local f line name val title cmd tok extra unit listen addr addrs p known off_port non_inet
    local re_opts='^[[:space:]]*(SSHD_OPTS|OPTIONS)=(.*)$'
    local re_listener='^sshd:[[:space:]]+(.*)[[:space:]]+\[listener\]'
    local re_inet='^(\[.*\]|[0-9.]+|\*):([0-9]+)$'
    local why_cmd="Options on the sshd command line override sshd_config, so the running server differs from the file checked here."

    for f in /etc/default/ssh /etc/sysconfig/sshd /etc/sysconfig/ssh; do
        [[ -r "$f" ]] || continue
        while IFS= read -r line || [[ -n "$line" ]]; do
            [[ "$line" =~ $re_opts ]] || continue
            name="${BASH_REMATCH[1]}"
            val="${BASH_REMATCH[2]%%#*}"
            val="${val//[\"\']/}"
            val=$(_ssh_check_trim "$val")
            [[ -n "$val" ]] || continue
            _out+=("CommandLineOptions"$'\x1f'"$f: $name=$val"$'\x1f'"<empty> (move the options into sshd_config)"$'\x1f'"$why_cmd")
        done < "$f"
    done

    if command -v ps >/dev/null 2>&1; then
        while IFS= read -r title; do
            [[ "$title" =~ $re_listener ]] || continue
            cmd="${BASH_REMATCH[1]}"
            read -r -a toks <<<"$cmd"
            extra=""
            for tok in "${toks[@]:1}"; do
                case "$tok" in
                    -D|-e|-De|-eD) ;;
                    -*) extra+="${extra:+ }$tok" ;;
                esac
            done
            [[ -n "$extra" ]] || continue
            _out+=("RunningSshd"$'\x1f'"$cmd"$'\x1f'"sshd started with no options other than -D/-e"$'\x1f'"$why_cmd")
        done < <(ps -eo args= 2>/dev/null)
    fi

    if command -v systemctl >/dev/null 2>&1; then
        mapfile -t units < <(systemctl list-units --type=socket --state=active --no-legend --plain 'ssh*.socket' 'sshd*.socket' 2>/dev/null | awk '{ print $1 }')
        for unit in "${units[@]}"; do
            [[ "$unit" == *.socket ]] || continue
            addrs=""
            off_port=0
            non_inet=0
            while IFS= read -r listen; do
                addr="${listen%% (*}"
                [[ -n "$addr" ]] || continue
                if [[ "$addr" =~ $re_inet ]]; then
                    known=0
                    for p in "${ports[@]}"; do
                        [[ "$p" == "${BASH_REMATCH[2]}" ]] && known=1
                    done
                    (( known == 1 )) && continue
                    off_port=1
                else
                    non_inet=1
                fi
                addrs+="${addrs:+, }$addr"
            done < <(systemctl show -p Listen --value "$unit" 2>/dev/null)
            if (( non_inet == 1 )); then
                _out+=("SystemdSocket $unit"$'\x1f'"listens on $addrs"$'\x1f'"systemctl mask --now $unit (or boot with systemd.ssh_auto=no)"$'\x1f'"This systemd socket starts a separate sshd for every connection, outside Port and ListenAddress and without the MaxStartups, PerSourceMaxStartups and PerSourcePenalties throttling.")
            elif (( off_port == 1 )); then
                _out+=("SystemdSocket $unit"$'\x1f'"listens on $addrs"$'\x1f'"a port named in sshd_config, or: systemctl disable --now $unit"$'\x1f'"This systemd socket hands connections to sshd on a port the checked config does not name, so its Port and ListenAddress do not describe where the server is reachable.")
            fi
        done
    fi
    return 0
}

# _ssh_check_report_diff KEY CUR REC REASON — prints one parameter that
# needs to be changed.
_ssh_check_report_diff() {
    printf '[!] %s\n' "$1"
    printf '    current:     %s\n' "$2"
    printf '    recommended: %s\n' "$3"
    printf '    why:         %s\n\n' "$4"
}

# _ssh_check_ok NAME VALUE — counts one parameter that needs no change and,
# with --all, prints it. Like _ssh_check_bad it updates the counters of the
# running _ssh_check_compare.
_ssh_check_ok() {
    ok_count=$(( ok_count + 1 ))
    total_count=$(( total_count + 1 ))
    (( show_all == 1 )) && printf '[ok] %s = %s\n\n' "$1" "$2"
    return 0
}

# _ssh_check_bad KEY CUR REC REASON — counts and prints one parameter that
# needs to be changed.
_ssh_check_bad() {
    change_count=$(( change_count + 1 ))
    total_count=$(( total_count + 1 ))
    _ssh_check_report_diff "$@"
}

# _ssh_check_compare WORK_DIR SSHD_BIN SSHD_VERSION SERVER_CFG REF_CFG SHOW_ALL STRICT
# — does the comparison for ssh_check_config, which has validated the
# arguments and the sshd version. WORK_DIR holds the temporary files sshd is
# run on; it is removed here once they are no longer needed, and again by
# ssh_check_config in case of an early return.
_ssh_check_compare() {
    local work="$1" sshd_bin="$2" sshd_ver="$3" server_cfg="$4" ref_cfg="$5" show_all="$6" strict="$7"
    local hk="" dump_hk="" dump ref_dump line k v kl subsys_name subsys_cmd
    local ref_key ref_val reason ref_l cur_val cur_disp cur_list rec_list issue
    local i alg p h r known weak rand_port def record rt_what rt_cur rt_rec rt_why
    local ok_count=0 change_count=0 total_count=0
    local eph_low=32768 eph_high=60999 is_live=0 is_default_ref=0
    local hostkey_done=0 sweep_ready=0 sweep_found=0 port_ok
    local ref_hka="" pq_hostkey="" pq_reason="" hk_reason=""
    local -A cur=() all_cur=() all_name=() all_ref=() ref_seen=()
    local -a ports=() hostkeys=() scanned_hostkeys=() allow_users=() allow_groups=()
    local -a accept_envs=() match_blocks=() bad_perms=() runtime=()
    local -a ref_keys=() ref_vals=() ref_reasons=() ref_state=() ref_hostkeys=() unavail=()
    local -a hk_args=()

    [[ "$server_cfg" == "$_SSH_CHECK_DEFAULT_SERVER_CFG" ]] && is_live=1
    [[ "$ref_cfg" == "$_SSH_CHECK_DEFAULT_REF_CFG" ]] && is_default_ref=1

    # A throwaway host key lets sshd validate configs here without reading
    # the real keys; a non-root run cannot do without it.
    if command -v ssh-keygen >/dev/null 2>&1 && ssh-keygen -t ed25519 -f "$work/host_key" -N "" -q >/dev/null 2>&1; then
        hk="$work/host_key"
        hk_args=(-h "$hk")
    elif (( EUID != 0 )); then
        echo "57u44: cannot create a temporary host key with ssh-keygen (needed for non-root sshd -T) — run as root or install openssh-client" >&2
        return 1
    fi
    (( EUID != 0 )) && dump_hk="$hk"

    dump=$(_ssh_check_run_sshd_t "$sshd_bin" "$server_cfg" "$dump_hk" "$work/stderr") || return 1
    _ssh_check_ephemeral_range eph_low eph_high
    _ssh_check_scan_files "$server_cfg" "$is_live" scanned_hostkeys match_blocks bad_perms

    while IFS= read -r line; do
        [[ -n "$line" ]] || continue
        read -r k v <<<"$line"
        kl="${k,,}"
        v=$(_ssh_check_trim "$v")
        all_name["$kl"]="$k"
        all_cur["$kl"]="${all_cur[$kl]:+${all_cur[$kl]}; }$v"
        case "$kl" in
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
            acceptenv)
                accept_envs+=("$v")
                ;;
            subsystem)
                read -r subsys_name subsys_cmd <<<"$v"
                cur["subsystem:${subsys_name,,}"]=$(_ssh_check_trim "$subsys_cmd")
                ;;
            *)
                cur["$kl"]="$v"
                ;;
        esac
    done <<<"$dump"

    # OpenSSH >= 8.7 merges ChallengeResponseAuthentication into
    # KbdInteractiveAuthentication; keep both lookups working across versions.
    if [[ -z "${cur[kbdinteractiveauthentication]+x}" && -n "${cur[challengeresponseauthentication]+x}" ]]; then
        cur["kbdinteractiveauthentication"]="${cur[challengeresponseauthentication]}"
    elif [[ -z "${cur[challengeresponseauthentication]+x}" && -n "${cur[kbdinteractiveauthentication]+x}" ]]; then
        cur["challengeresponseauthentication"]="${cur[kbdinteractiveauthentication]}"
    fi

    while IFS=$'\x1f' read -r -d '' ref_key ref_val reason; do
        ref_keys+=("$ref_key")
        ref_vals+=("$ref_val")
        ref_reasons+=("$reason")
    done < <(_ssh_check_parse_ref "$ref_cfg")

    if ! _ssh_check_adapt_ref "$sshd_bin" "$work" "$hk" ref_keys ref_vals ref_state unavail; then
        echo "57u44: $sshd_bin cannot validate test configs here: the advice is not narrowed to the installed OpenSSH $sshd_ver" >&2
    fi

    # A baseline host key counts only while its algorithm is still in the
    # narrowed HostKeyAlgorithms (the post-quantum key needs OpenSSH 10.6+).
    for i in "${!ref_keys[@]}"; do
        ref_seen["${ref_keys[i],,}"]=1
        [[ "${ref_keys[i],,}" == "hostkeyalgorithms" && "${ref_state[i]}" == "ok" ]] && ref_hka="${ref_vals[i]}"
    done
    for i in "${!ref_keys[@]}"; do
        [[ "${ref_keys[i],,}" == "hostkey" ]] || continue
        alg=$(_ssh_check_hostkey_alg "${ref_vals[i]}")
        if [[ -n "$ref_hka" && -n "$alg" && ",${ref_hka,,}," != *",$alg,"* ]]; then
            unavail+=("${ref_keys[i]} ${ref_vals[i]}")
            continue
        fi
        ref_hostkeys+=("${ref_vals[i]}")
        [[ -n "$hk_reason" ]] || hk_reason="${ref_reasons[i]}"
        if [[ "$alg" == "$_SSH_CHECK_PQ_HOSTKEY_ALG" ]]; then
            pq_hostkey="${ref_vals[i]}"
            pq_reason="${ref_reasons[i]}"
        fi
    done

    if (( EUID != 0 )); then
        hostkeys=("${scanned_hostkeys[@]}")
        if (( ${#hostkeys[@]} == 0 && is_live == 1 )); then
            # Without a HostKey directive sshd loads its default key files.
            for def in rsa ecdsa ed25519 mldsa44_ed25519; do
                [[ "$def" == mldsa44_ed25519 && -z "$pq_hostkey" ]] && continue
                [[ -e "/etc/ssh/ssh_host_${def}_key" ]] && hostkeys+=("/etc/ssh/ssh_host_${def}_key")
            done
        fi
    fi

    # The effective settings of the narrowed baseline itself: the yardstick
    # for PerSourcePenalties and for settings the baseline does not name.
    for i in "${!ref_keys[@]}"; do
        [[ "${ref_state[i]}" == "ok" && "${ref_keys[i],,}" != "hostkey" ]] || continue
        printf '%s %s\n' "${ref_keys[i]}" "${ref_vals[i]}"
    done > "$work/baseline.conf"
    if ref_dump=$("$sshd_bin" -T -f "$work/baseline.conf" "${hk_args[@]}" 2>/dev/null); then
        _ssh_check_load_dump "$ref_dump" all_ref
        sweep_ready=1
    fi

    # sshd has answered everything it was asked: drop the temporary files
    # before printing, so that a closed pipe (`| head`) cannot leave the
    # throwaway host key behind.
    rm -rf "$work"

    echo "checking: $server_cfg (OpenSSH $sshd_ver, baseline: $ref_cfg)"
    echo

    for i in "${!ref_keys[@]}"; do
        [[ "${ref_state[i]}" == "ok" ]] || continue
        ref_key="${ref_keys[i]}"
        ref_val="${ref_vals[i]}"
        reason="${ref_reasons[i]}"
        ref_l="${ref_key,,}"

        case "$ref_l" in
            port)
                cur_list="<not set>"
                port_ok=1
                issue=""
                if (( ${#ports[@]} > 0 )); then
                    printf -v cur_list '%s, ' "${ports[@]}"
                    cur_list="${cur_list%, }"
                else
                    port_ok=0
                fi
                if (( is_default_ref == 1 )); then
                    for p in "${ports[@]}"; do
                        if ! [[ "$p" =~ ^[0-9]+$ ]] || (( p <= 25000 || p > 65535 )); then
                            port_ok=0
                            break
                        fi
                        if (( p >= eph_low && p <= eph_high )); then
                            port_ok=0
                            issue=" (falls inside kernel ephemeral range ${eph_low}-${eph_high})"
                            break
                        fi
                    done
                    if (( port_ok == 1 )); then
                        _ssh_check_ok "$ref_key" "$cur_list"
                    else
                        rand_port=$(_ssh_check_random_free_port "$eph_low" "$eph_high" "${ports[@]}") || return 1
                        _ssh_check_bad "$ref_key" "${cur_list}${issue}" "$rand_port (random free non-ephemeral port > 25000)" "$reason"
                    fi
                elif [[ "$cur_list" == "$ref_val" ]]; then
                    _ssh_check_ok "$ref_key" "$cur_list"
                else
                    _ssh_check_bad "$ref_key" "$cur_list" "$ref_val" "$reason"
                fi
                ;;

            hostkey)
                # All baseline HostKey lines are judged together, once.
                (( hostkey_done == 1 )) && continue
                hostkey_done=1
                cur_list="<default (rsa/ecdsa/ed25519)>"
                issue=""
                if (( ${#hostkeys[@]} > 0 )); then
                    printf -v cur_list '%s, ' "${hostkeys[@]}"
                    cur_list="${cur_list%, }"
                else
                    issue="sshd falls back to its default host keys"
                fi
                printf -v rec_list '%s, ' "${ref_hostkeys[@]}"
                rec_list="${rec_list%, }"
                for h in "${hostkeys[@]}"; do
                    known=0
                    for r in "${ref_hostkeys[@]}"; do
                        [[ "$h" == "$r" ]] && known=1
                    done
                    (( known == 1 )) || issue="loads a host key outside the baseline"
                done
                if [[ -z "$issue" && -n "$pq_hostkey" ]]; then
                    known=0
                    for h in "${hostkeys[@]}"; do
                        [[ "$h" == "$pq_hostkey" ]] && known=1
                    done
                    if (( known == 0 )); then
                        issue="no post-quantum host key"
                        hk_reason="$pq_reason"
                    fi
                fi
                if [[ -z "$issue" ]] && (( is_live == 1 )); then
                    for h in "${hostkeys[@]}"; do
                        [[ -e "$h" ]] || issue="key file $h does not exist"
                    done
                fi
                if [[ -z "$issue" ]]; then
                    _ssh_check_ok "$ref_key" "$cur_list"
                else
                    _ssh_check_bad "$ref_key" "$cur_list ($issue)" "$rec_list" "$hk_reason"
                fi
                ;;

            allowusers|allowgroups)
                cur_list=""
                if (( ${#allow_users[@]} > 0 )); then
                    printf -v cur_list 'AllowUsers %s' "${allow_users[*]}"
                fi
                if (( ${#allow_groups[@]} > 0 )); then
                    cur_list+="${cur_list:+; }AllowGroups ${allow_groups[*]}"
                fi
                if issue=$(_ssh_check_allowlist_issue "$is_live" allow_users allow_groups); then
                    _ssh_check_ok "$ref_key" "$cur_list"
                else
                    _ssh_check_bad "$ref_key" "$issue" "AllowUsers <existing_user> (or AllowGroups <group>)" "$reason"
                fi
                ;;

            subsystem)
                read -r subsys_name subsys_cmd <<<"$ref_val"
                subsys_cmd=$(_ssh_check_trim "$subsys_cmd")
                cur_val="${cur["subsystem:${subsys_name,,}"]:-<not set>}"
                if [[ "$cur_val" == "$subsys_cmd" ]]; then
                    _ssh_check_ok "$ref_key $subsys_name" "$cur_val"
                elif [[ "$cur_val" == "<not set>" ]]; then
                    # No such subsystem at all is tighter than any command for it.
                    _ssh_check_ok "$ref_key $subsys_name" "<not set: the subsystem is off>"
                else
                    _ssh_check_bad "$ref_key $subsys_name" "$cur_val" "$subsys_cmd" "$reason"
                fi
                ;;

            persourcepenalties)
                cur_val="${cur[persourcepenalties]:-<not set>}"
                if [[ "${ref_val,,}" == "yes" ]]; then
                    # Enabled is not enough: bans cut down to nothing are no bans.
                    weak=""
                    [[ -n "${all_ref[persourcepenalties]:-}" ]] && weak=$(_ssh_check_penalties_weaker "$cur_val" "${all_ref[persourcepenalties]}")
                    if [[ "${cur_val,,}" == "no" || "$cur_val" == "<not set>" ]]; then
                        _ssh_check_bad "$ref_key" "$cur_val" "$ref_val" "$reason"
                    elif [[ -n "$weak" ]]; then
                        _ssh_check_bad "$ref_key" "$cur_val (weaker than the sshd default: $weak)" "the sshd defaults or stricter (${all_ref[persourcepenalties]})" "$reason"
                    else
                        _ssh_check_ok "$ref_key" "enabled ($cur_val)"
                    fi
                elif [[ "${cur_val,,}" == "${ref_val,,}" ]]; then
                    _ssh_check_ok "$ref_key" "$cur_val"
                else
                    _ssh_check_bad "$ref_key" "$cur_val" "$ref_val" "$reason"
                fi
                ;;

            *)
                if [[ -z "${cur[$ref_l]+x}" ]]; then
                    # sshd -T prints every setting it supports, so a missing
                    # optional one is a feature this build does not have.
                    [[ "$_SSH_CHECK_OPTIONAL_KEYS" == *" $ref_l "* ]] && continue
                    cur_val="<not set>"
                else
                    cur_val="${cur[$ref_l]}"
                fi
                cur_disp=$(_ssh_check_display "$ref_l" "$cur_val")
                if _ssh_check_value_ok "$ref_l" "$cur_val" "$ref_val"; then
                    _ssh_check_ok "$ref_key" "$cur_disp"
                else
                    _ssh_check_bad "$ref_key" "$cur_disp" "$ref_val" "$reason"
                fi
                ;;
        esac
    done

    if (( is_default_ref == 1 )); then
        # 1) AcceptEnv must be empty so clients cannot inject LC_* / locale vars.
        if (( ${#accept_envs[@]} == 0 )); then
            _ssh_check_ok "AcceptEnv" "<none>"
        else
            printf -v cur_list '%s, ' "${accept_envs[@]}"
            _ssh_check_bad "AcceptEnv" "${cur_list%, }" "<none (remove/comment out AcceptEnv directives)>" \
                "Client-supplied environment variables (such as LC_*) can expose PAM, libc, or shells to environment injection."
        fi

        # 2) Active Match blocks can silently override global sshd -T hardening.
        if (( ${#match_blocks[@]} == 0 )); then
            _ssh_check_ok "Match" "<none>"
        else
            printf -v cur_list '%s; ' "${match_blocks[@]}"
            _ssh_check_bad "Match" "${cur_list%; }" "<none (avoid conditional Match overrides)>" \
                "Match blocks override global restrictions per user/host/address and are invisible to global sshd -T output."
        fi

        # 3) Config & drop-in file ownership and write permissions.
        if (( ${#bad_perms[@]} == 0 )); then
            _ssh_check_ok "ConfigPermissions" "not group/world-writable$( (( is_live == 1 )) && printf ', root-owned files and directories')"
        else
            printf -v cur_list '%s; ' "${bad_perms[@]}"
            _ssh_check_bad "ConfigPermissions" "${cur_list%; }" "owned by root and not group/world-writable (chown root:root, chmod go-w)" \
                "Whoever can write an sshd config file, or the directory it sits in, can change the login policy and gain root."
        fi

        # 4) Settings the baseline does not name must be what this sshd does
        #    by default: nothing that widens access passes just by being unlisted.
        if (( sweep_ready == 1 )); then
            while IFS= read -r kl; do
                [[ -n "$kl" && -z "${ref_seen[$kl]+x}" ]] || continue
                _ssh_check_sweep_ignored "$kl" && continue
                [[ "$(_ssh_check_norm_bool "${all_cur[$kl]}")" == "$(_ssh_check_norm_bool "${all_ref[$kl]:-}")" ]] && continue
                sweep_found=1
                _ssh_check_bad "${all_name[$kl]} (outside the baseline)" "${all_cur[$kl]}" "${all_ref[$kl]:-<not set>} (the sshd default)" \
                    "The baseline does not name this setting, yet it differs from the sshd default: it can widen access or leak information. Remove it or make sure it is intended."
            done < <(printf '%s\n' "${!all_cur[@]}" | LC_ALL=C sort)
            (( sweep_found == 0 )) && _ssh_check_ok "OtherSettings" "sshd defaults"
        else
            echo "57u44: cannot evaluate the baseline with $sshd_bin: settings outside the baseline are not checked" >&2
        fi

        # 5) What the running sshd gets from outside the checked file.
        if (( is_live == 1 )); then
            _ssh_check_runtime_issues runtime "${ports[@]}"
            if (( ${#runtime[@]} == 0 )); then
                _ssh_check_ok "Runtime" "no command-line options, no extra systemd sockets"
            else
                for record in "${runtime[@]}"; do
                    IFS=$'\x1f' read -r rt_what rt_cur rt_rec rt_why <<<"$record"
                    _ssh_check_bad "$rt_what" "$rt_cur" "$rt_rec" "$rt_why"
                done
            fi
        fi
    fi

    if (( ${#unavail[@]} > 0 )); then
        echo "needs a newer OpenSSH than the installed $sshd_ver (left out of the advice above):"
        printf '    %s\n' "${unavail[@]}"
        echo
    fi

    printf 'summary: %d parameter(s) to change, %d ok (checked %d)' "$change_count" "$ok_count" "$total_count"
    (( ${#unavail[@]} > 0 )) && printf ', %d recommendation(s) need a newer OpenSSH' "${#unavail[@]}"
    printf '\n'

    if (( strict == 1 && change_count > 0 )); then
        return 1
    fi
    return 0
}

# ssh_check_config [OPTIONS...] — compares active sshd config against the
# recommended baseline and lists parameters that should be changed.
ssh_check_config() {
    local server_cfg="$_SSH_CHECK_DEFAULT_SERVER_CFG"
    local ref_cfg="$_SSH_CHECK_DEFAULT_REF_CFG"
    local show_all=0 strict=0 sshd_bin work rc=0
    local sshd_ver sshd_major sshd_minor
    # Keyword matching is ASCII-only: a Turkic locale would lower-case the
    # "I" of Include or IgnoreRhosts to a dotless one and miss them.
    local LC_ALL=C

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
            -s|--strict)
                strict=1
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

    if ! sshd_ver=$(_ssh_check_sshd_version "$sshd_bin"); then
        echo "57u44: cannot determine the OpenSSH version of $sshd_bin" >&2
        return 1
    fi
    read -r sshd_major sshd_minor <<<"$sshd_ver"
    if (( sshd_major < _SSH_CHECK_MIN_MAJOR )); then
        echo "57u44: OpenSSH ${sshd_major}.${sshd_minor} is too old for ssh check-config (OpenSSH ${_SSH_CHECK_MIN_MAJOR}.0 or newer is required)" >&2
        echo "57u44: upgrade OpenSSH to version ${_SSH_CHECK_MIN_MAJOR}+ and run 'ssh check-config' again" >&2
        return 1
    fi

    if ! work=$(mktemp -d); then
        echo "57u44: cannot create a temporary directory" >&2
        return 1
    fi
    _ssh_check_compare "$work" "$sshd_bin" "${sshd_major}.${sshd_minor}" "$server_cfg" "$ref_cfg" "$show_all" "$strict" || rc=$?
    rm -rf "$work"
    return "$rc"
}

cmd_register "ssh check-config" ssh_check_config "[options]" "compare sshd config against recommended baseline"
cmd_complete "ssh check-config" _ssh_check_config_complete
