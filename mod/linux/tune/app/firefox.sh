#!/usr/bin/env bash
# mod/linux/tune/app/firefox.sh — 57u44 `linux tune`: about:config
# settings of Firefox (ESR too) and LibreWolf, one list for both
# (_linux_tune_ff_prefs below), written into the user.js of a profile.
#
# For each browser found (a distro package or an archive in /opt, a
# flatpak, a snap), `linux tune` asks where its settings go: a default
# profile (the one an install of the browser starts with, per its
# profiles.ini; the most recently used first), another profile folder
# typed in, or nowhere. Without a terminal to ask on, the first answer is
# taken: the most recently used default profile. While the list is empty
# nothing is asked.
#
# The browser reads user.js at every start, and its values replace those
# in prefs.js, so they come back even after a change in about:config;
# they take effect at the browser's next start. 57u44 owns only the lines
# between its BEGIN and END markers and rewrites them on every run from
# the list: the rest of user.js (one's own lines, arkenfox, ...) stays as
# it is, and a user.js that is a symlink (e.g. into a dotfiles repo) is
# written where it points.
#
# Removing a line from the list removes it from user.js at the next run,
# but the browser keeps the value it last had (in prefs.js): to undo a
# setting, put its old value in the list or reset it in about:config. An
# empty list leaves user.js files as they are.

# 57u44's block in user.js starts with a line beginning with BEGIN and
# ends with one beginning with END.
LINUX_TUNE_FF_BEGIN='// BEGIN 57u44'
LINUX_TUNE_FF_END='// END 57u44'

# _linux_tune_ff_prefs — the settings, one per line: NAME VALUE, as
# about:config shows them; VALUE is true, false, an integer or a
# "string" in double quotes (which may hold spaces). A line starting
# with # is a comment; there are no comments at the end of a line, as a
# string may contain #. A line that isn't NAME VALUE is skipped with a
# warning, so that it can't break user.js (the browser ignores the rest
# of the file after a syntax error).
_linux_tune_ff_prefs() {
    cat <<'LIST'
# NAME VALUE — see above, e.g.:
#   browser.tabs.closeWindowWithLastTab  false
#   browser.startup.homepage             "about:home"

# Scrollbars: wide, always shown, with arrows, and kept that way on
# every site.
#
# Width in CSS pixels (1/96 inch): 19 is about 5 mm.
widget.non-native-theme.scrollbar.size.override  19
# Look: 4 is Windows 10's, full width with arrows (1 macOS, 2 GTK,
# 3 Android, 5 Windows 11).
widget.non-native-theme.scrollbar.style  4
# No GTK overlay scrollbars, which thin out and hide while not in use.
widget.gtk.overlay-scrollbars.enabled  false
# Sites can't narrow the scrollbar with CSS scrollbar-width: thin.
layout.css.scrollbar-width-thin.disabled  true
LIST
}

# _linux_tune_ff_userjs_lines — prints the list as user.js lines
# (user_pref("NAME", VALUE);), without the comments.
_linux_tune_ff_userjs_lines() {
    local line name value
    local re_skip='^[[:space:]]*(#|$)' re_name='^[^"\\]+$'
    local re_value='^(true|false|-?[0-9]+|"([^"\\]|\\.)*")$'

    while IFS= read -r line; do
        [[ "$line" =~ $re_skip ]] && continue
        read -r name value <<<"$line"
        if [[ "$name" =~ $re_name && "$value" =~ $re_value ]]; then
            printf 'user_pref("%s", %s);\n' "$name" "$value"
        else
            echo "57u44: firefox: skipping '$line': expected NAME true|false|INTEGER|\"STRING\"" >&2
        fi
    done < <(_linux_tune_ff_prefs)
}

# _linux_tune_ff_installs — prints "LABEL<TAB>ROOT" for each folder in
# which a browser found here keeps its profiles (with profiles.ini), the
# classic one and the XDG one of newer versions; LABEL names the browser
# and how it is installed ("Firefox", "LibreWolf (flatpak)", ...). A ROOT
# needn't exist (the browser was never started).
_linux_tune_ff_installs() {
    local cfg="${XDG_CONFIG_HOME:-$HOME/.config}" var="$HOME/.var/app"
    local ff=org.mozilla.firefox lw=io.gitlab.librewolf-community

    if command -v firefox >/dev/null 2>&1 || command -v firefox-esr >/dev/null 2>&1 ||
       [[ -x /opt/firefox/firefox ]]; then
        printf 'Firefox\t%s\n' "$HOME/.mozilla/firefox" "$cfg/mozilla/firefox"
    fi
    if linux_flatpak_has "$ff"; then
        printf 'Firefox (flatpak)\t%s\n' "$var/$ff/.mozilla/firefox" "$var/$ff/config/mozilla/firefox"
    fi
    if [[ -d /snap/firefox ]]; then
        printf 'Firefox (snap)\t%s\n' "$HOME/snap/firefox/common/.mozilla/firefox"
    fi
    if command -v librewolf >/dev/null 2>&1; then
        printf 'LibreWolf\t%s\n' "$HOME/.librewolf" "$cfg/librewolf/librewolf"
    fi
    if linux_flatpak_has "$lw"; then
        printf 'LibreWolf (flatpak)\t%s\n' "$var/$lw/.librewolf" "$var/$lw/config/librewolf/librewolf"
    fi
}

# _linux_tune_app_firefox_find — the browsers found (see mod/linux/tune.sh).
_linux_tune_app_firefox_find() {
    _linux_tune_ff_installs | cut -f1 | uniq
}

# _linux_tune_ff_tilde PATH — prints PATH with the home folder as ~.
_linux_tune_ff_tilde() {
    if [[ "$1" == "$HOME"/* ]]; then
        # shellcheck disable=SC2088  # a literal ~ for display
        printf '~/%s' "${1#"$HOME"/}"
    else
        printf '%s' "$1"
    fi
}

# _linux_tune_ff_defaults ROOT... — prints "MTIME<TAB>FOLDER" for the
# default profiles in the profile roots ROOT...: the profile each install
# of the browser starts with ([Install...] Default= in profiles.ini) or,
# in an old profiles.ini without those, the one marked Default=1; MTIME
# is when its prefs.js last changed (0: never used), most recent first.
_linux_tune_ff_defaults() {
    local root kind path real mtime
    local -a installs marked
    local -A seen=()

    for root in "$@"; do
        [[ -r "$root/profiles.ini" ]] || continue
        installs=() marked=()
        while IFS=$'\t' read -r kind path; do
            [[ "$path" == /* ]] || path="$root/$path"
            [[ -d "$path" ]] || continue
            if [[ "$kind" == install ]]; then
                installs+=("$path")
            else
                marked+=("$path")
            fi
        done < <(awk -F= '
            { sub(/\r$/, "") }
            /^\[/ { sect = $0; next }
            sect ~ /^\[Install/ && $1 == "Default" { print "install\t" substr($0, 9) }
            sect ~ /^\[Profile/ && $1 == "Path"    { path[sect] = substr($0, 6) }
            sect ~ /^\[Profile/ && $1 == "Default" && $2 == "1" { marked[sect] = 1 }
            END { for (s in marked) if (s in path) print "marked\t" path[s] }
        ' "$root/profiles.ini")

        (( ${#installs[@]} > 0 )) || installs=("${marked[@]}")
        for path in "${installs[@]}"; do
            real=$(realpath -e -- "$path") || continue
            [[ -n "${seen[$real]+x}" ]] && continue
            seen["$real"]=1
            mtime=$(stat -c %Y -- "$real/prefs.js" 2>/dev/null) || mtime=0
            printf '%s\t%s\n' "$mtime" "$real"
        done
    done | sort -t $'\t' -k1,1nr
}

# _linux_tune_ff_choose LABEL OUT ROOT... — asks where the settings of the
# browser LABEL (profiles in ROOT...) go, and stores the chosen profile
# folder in the variable named OUT (empty: skip). Takes the first answer
# without asking when there is no terminal.
_linux_tune_ff_choose() {
    local label="$1" mtime dir choice path def i n
    local -n _ff_out="$2"
    local -a dirs=() shown=()
    shift 2

    while IFS=$'\t' read -r mtime dir; do
        dirs+=("$dir")
        if (( mtime > 0 )); then
            shown+=("$(_linux_tune_ff_tilde "$dir") (last used $(date -d "@$mtime" +%F))")
        else
            shown+=("$(_linux_tune_ff_tilde "$dir") (never used)")
        fi
    done < <(_linux_tune_ff_defaults "$@")

    _ff_out=""
    n=${#dirs[@]}
    def=1
    (( n > 0 )) || def=2   # skip

    if [[ ! -t 0 ]]; then
        if (( n > 0 )); then
            _ff_out="${dirs[0]}"
            echo "  $label: no terminal to ask on, using the default profile ${shown[0]}"
        else
            echo "  $label: no terminal to ask on and no profile yet"
        fi
        return 0
    fi

    echo "$label: where should the settings go?" >&2
    for i in "${!dirs[@]}"; do
        printf '  %d) default profile %s\n' "$((i + 1))" "${shown[i]}" >&2
    done
    (( n > 0 )) || echo "  (no profile yet: $label hasn't been started)" >&2
    printf '  %d) another profile folder (type its path)\n' "$((n + 1))" >&2
    printf '  %d) skip\n' "$((n + 2))" >&2

    while :; do
        read -r -p "$label [1-$((n + 2)), Enter = $def]: " choice || { echo >&2; return 0; }
        choice="${choice:-$def}"
        if [[ ! "$choice" =~ ^[0-9]+$ ]] || (( choice < 1 || choice > n + 2 )); then
            echo "57u44: invalid choice" >&2
            continue
        fi
        if (( choice <= n )); then
            _ff_out="${dirs[choice - 1]}"
            return 0
        fi
        (( choice == n + 2 )) && return 0

        read -r -e -p "profile folder: " path || { echo >&2; return 0; }
        # read doesn't expand ~ the way a shell would.
        # shellcheck disable=SC2088
        [[ "$path" == "~" || "$path" == "~/"* ]] && path="$HOME${path#\~}"
        if [[ ! -d "$path" ]]; then
            echo "57u44: no such folder: $path" >&2
            continue
        fi
        if [[ -e "$path/profiles.ini" ]]; then
            echo "57u44: $path holds all the profiles (profiles.ini): give one profile folder inside it" >&2
            continue
        fi
        [[ -e "$path/prefs.js" ]] ||
            echo "  note: no prefs.js in it: not a profile, or one never used yet" >&2
        _ff_out=$(realpath -e -- "$path")
        return 0
    done
}

# _linux_tune_ff_userjs FILE BLOCK — puts BLOCK (57u44's lines with their
# markers) into the user.js FILE: in place of the block of an earlier
# run, or at the end; creates FILE if needed. Written in place, so that a
# symlink stays a symlink. With --dry-run shows the change instead.
_linux_tune_ff_userjs() {
    local file="$1" block="$2" old="" out="" line shown inside=0 placed=0
    shown=$(_linux_tune_ff_tilde "$file")

    if [[ -L "$file" && ! -e "$file" ]]; then
        echo "57u44: $shown: a symlink to nowhere, left as is" >&2
        return 1
    fi

    if [[ -e "$file" ]]; then
        IFS= read -r -d '' old < "$file"
        while IFS= read -r line || [[ -n "$line" ]]; do
            if (( inside )); then
                [[ "$line" == "$LINUX_TUNE_FF_END"* ]] && inside=0
                continue
            fi
            if [[ "$line" == "$LINUX_TUNE_FF_BEGIN"* ]]; then
                inside=1
                (( placed )) || out+="$block"
                placed=1
                continue
            fi
            out+="$line"$'\n'
        done < "$file"
        if (( inside )); then
            echo "57u44: $shown: 57u44's block in it has no END line, left as is" >&2
            return 1
        fi
    fi

    if (( ! placed )); then
        out="$old"
        [[ -z "$out" || "$out" == *$'\n' ]] || out+=$'\n'
        out+="$block"
    fi

    if [[ "$out" == "$old" ]]; then
        echo "  $shown: already up to date"
        return 0
    fi

    if (( ${LINUX_INIT_DRY_RUN:-0} )); then
        echo "  $shown: would change:"
        diff -u --label before --label after <(printf '%s' "$old") <(printf '%s' "$out") |
            sed '1,2d; s/^/    /'
        return 0
    fi

    if ! printf '%s' "$out" > "$file"; then
        echo "57u44: failed to write $shown" >&2
        return 1
    fi
    echo "  $shown: updated, takes effect at the browser's next start"
}

# _linux_tune_app_firefox — for each browser found, asks for the profile
# and writes the list into its user.js.
_linux_tune_app_firefox() {
    local label root block profile="" rc=0
    local -a lines labels=() label_roots
    local -A roots=()

    mapfile -t lines < <(_linux_tune_ff_userjs_lines)
    if (( ${#lines[@]} == 0 )); then
        echo "  the settings list is empty yet (mod/linux/tune/app/firefox.sh), nothing to apply"
        return 0
    fi
    block=$(printf '%s\n' "$LINUX_TUNE_FF_BEGIN: written by \`57u44 linux tune\`, rewritten on every run" \
        "${lines[@]}" "$LINUX_TUNE_FF_END")$'\n'
    echo "  ${#lines[@]} setting(s) in the list"

    while IFS=$'\t' read -r label root; do
        [[ -n "${roots[$label]+x}" ]] || labels+=("$label")
        roots["$label"]+="$root"$'\n'
    done < <(_linux_tune_ff_installs)

    for label in "${labels[@]}"; do
        mapfile -t label_roots <<<"${roots[$label]%$'\n'}"
        _linux_tune_ff_choose "$label" profile "${label_roots[@]}"
        if [[ -z "$profile" ]]; then
            echo "  $label: skipped"
            continue
        fi
        _linux_tune_ff_userjs "$profile/user.js" "$block" || rc=1
    done

    return "$rc"
}
