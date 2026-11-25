#!/usr/bin/env bash
# mod/audio/wh-ch520.sh — 57u44 call recording via a Bluetooth headset (WH-CH520
# by default): mixes the headset's microphone with whatever is playing on
# it (the other side of the call, system sounds, etc.) into one audio file.
#
# Requires pactl (pipewire-pulse or pulseaudio-utils) and, for mp3 output,
# ffmpeg.

# Recordings land directly under tmp/ at the project root, which is
# gitignored.
WH_CH520_OUTPUT_DIR="${WH_CH520_OUTPUT_DIR:-$ROOT_DIR/tmp}"
WH_CH520_FORMAT="${WH_CH520_FORMAT:-wav}"   # wav (safe default) | mp3 | ogg
# Base name for the null-sink/loopback mixing bus; each call to
# wh_ch520_rec suffixes this with its own PID (see bus_name below) so
# concurrent/leftover runs never collide on one name.
#
# MUST NOT start with a digit: confirmed by testing (a leading-digit name
# reproduced silent recordings every time; the same name with a leading
# letter did not) that this PipeWire setup's `parecord --device=NAME`
# resolution breaks on a digit-leading device name — the null-sink and its
# loopbacks are still created and correctly linked at full volume (visible
# in `pactl list sink-inputs`), but parecord silently ends up capturing
# from the wrong place, producing a valid but completely silent file.
WH_CH520_BUS_NAME="wh_ch520_call_rec"
WH_CH520_LATENCY_MSEC="${WH_CH520_LATENCY_MSEC:-1}"

# _wh_ch520_norm STR — strips "_", ":" and "." so MAC-style ids compare
# regardless of style (bluez card names use "_", pactl short listings
# sometimes use ":" or ".").
_wh_ch520_norm() {
    printf '%s' "${1//[_:.]/}"
}

# wh_ch520_list — prints connected audio cards/sinks/sources, so the right
# device name/substring to pass to `wh-ch520 rec` can be found.
wh_ch520_list() {
    if ! command -v pactl >/dev/null 2>&1; then
        echo "57u44: pactl not found (install pipewire-pulse or pulseaudio-utils)" >&2
        return 1
    fi

    echo "Cards:";                   pactl list cards short
    echo; echo "Sinks (playback):";  pactl list sinks short
    echo; echo "Sources (mics):";    pactl list sources short
}

# wh_ch520_rec [DEVICE_MATCH] — records a call: mixes the matching
# Bluetooth device's microphone with whatever is playing on it into one
# audio file under WH_CH520_OUTPUT_DIR. DEVICE_MATCH is matched
# case-insensitively against card descriptions (default "wh-ch520"). Blocks
# until Ctrl+C, which stops the recording and unwinds every pactl module
# and profile change this set up. WH_CH520_FORMAT selects wav (default),
# mp3 or ogg.
wh_ch520_rec() {
    local device_match="${1:-wh-ch520}" format="$WH_CH520_FORMAT" bus_name="${WH_CH520_BUS_NAME}_$$"
    local card_name original_profile mac_id sink_name source_name mute_state p leftover_id
    local nullsink_id="" loopback_spk_id="" loopback_mic_id="" rec_pid="" outfile="" cleaned=0

    if ! command -v pactl >/dev/null 2>&1; then
        echo "57u44: pactl not found (install pipewire-pulse or pulseaudio-utils)" >&2
        return 1
    fi

    # State above is captured by dynamic scoping: this trap handler only
    # ever runs while wh_ch520_rec is still on the call stack (blocked in
    # `wait` below), and every exit path clears the trap again before
    # returning — so it never lingers with stale state once this function
    # is done.
    _wh_ch520_cleanup() {
        (( cleaned == 1 )) && return
        cleaned=1
        echo; echo "Stopping..."
        [[ -n "$rec_pid" ]] && kill "$rec_pid" 2>/dev/null
        wait "$rec_pid" 2>/dev/null || true
        [[ -n "$loopback_mic_id" ]] && { pactl unload-module "$loopback_mic_id" 2>/dev/null || true; }
        [[ -n "$loopback_spk_id" ]] && { pactl unload-module "$loopback_spk_id" 2>/dev/null || true; }
        [[ -n "$nullsink_id" ]]     && { pactl unload-module "$nullsink_id" 2>/dev/null || true; }
        if [[ -n "$original_profile" ]]; then
            pactl set-card-profile "$card_name" "$original_profile" 2>/dev/null || true
            echo "restored profile: $original_profile"
        fi
        [[ -n "$outfile" ]] && echo "saved: $outfile"
    }
    trap _wh_ch520_cleanup INT TERM

    echo "looking for a bluetooth device matching '$device_match'..."
    card_name=$(pactl list cards | awk -v m="$(echo "$device_match" | tr '[:upper:]' '[:lower:]')" '
        $1=="Name:" { name=$2 }
        /device.description/ { line=tolower($0); if (index(line, m) > 0 && name != "") { print name; exit } }
    ')

    if [[ -z "$card_name" ]]; then
        echo "57u44: no card found matching '$device_match' — is it paired and connected? (see 'wh-ch520 list')" >&2
        trap - INT TERM
        return 1
    fi
    echo "found card: $card_name"

    original_profile=$(pactl list cards | awk -v card="$card_name" '
        $1=="Name:" { cur=$2 }
        cur==card && /Active Profile:/ { print $3; exit }
    ')

    # Try to switch to a profile that exposes the microphone (A2DP has no
    # mic channel). headset-head-unit (mSBC) gives the best mic quality;
    # fall back to older names/CVSD.
    for p in headset-head-unit handsfree-head-unit headset-head-unit-cvsd headset_head_unit hsp hfp; do
        if pactl set-card-profile "$card_name" "$p" 2>/dev/null; then
            echo "switched profile to: $p (call-quality audio; needed to enable the mic)"
            break
        fi
    done
    sleep 1

    mac_id=$(_wh_ch520_norm "${card_name#bluez_card.}")

    sink_name=$(pactl list sinks short   | awk -v m="$mac_id" '{n=$2; gsub(/[_:.]/,"",n); if (index(n,m)>0 && $2 !~ /\.monitor$/) {print $2; exit}}')
    source_name=$(pactl list sources short | awk -v m="$mac_id" '{n=$2; gsub(/[_:.]/,"",n); if (index(n,m)>0 && $2 !~ /\.monitor$/) {print $2; exit}}')

    if [[ -z "$sink_name" || -z "$source_name" ]]; then
        echo "57u44: could not resolve both a playback sink and a mic source for this device" >&2
        echo "sink found: ${sink_name:-<none>}, source found: ${source_name:-<none>}" >&2
        echo "run 'wh-ch520 list' and check the device is actually connected" >&2
        _wh_ch520_cleanup
        trap - INT TERM
        return 1
    fi
    echo "playback sink: $sink_name"
    echo "mic source:    $source_name"

    mute_state=$(pactl get-source-mute "$source_name" 2>/dev/null | awk '{print $2}')
    if [[ "$mute_state" == "yes" ]]; then
        echo "57u44: microphone '$source_name' is muted in the system sound settings" >&2
        echo "enable/unmute it (sound applet -> input) and run 'wh-ch520 rec' again" >&2
        _wh_ch520_cleanup
        trap - INT TERM
        return 1
    fi

    # clean up any leftovers from a previous crashed run (matched on the
    # shared prefix, since each run's own bus_name has a unique PID suffix)
    while read -r leftover_id; do
        [[ -n "$leftover_id" ]] && { pactl unload-module "$leftover_id" 2>/dev/null || true; }
    done < <(pactl list modules short | awk -v s="$WH_CH520_BUS_NAME" '$0 ~ s {print $1}')

    echo "creating mixing bus..."
    nullsink_id=$(pactl load-module module-null-sink sink_name="$bus_name" sink_properties=device.description=CallRecording)

    echo "routing call audio (what you hear) into the mixing bus..."
    loopback_spk_id=$(pactl load-module module-loopback source="${sink_name}.monitor" sink="$bus_name" latency_msec="$WH_CH520_LATENCY_MSEC")

    echo "routing microphone into the mixing bus..."
    loopback_mic_id=$(pactl load-module module-loopback source="$source_name" sink="$bus_name" latency_msec="$WH_CH520_LATENCY_MSEC")

    mkdir -p "$WH_CH520_OUTPUT_DIR" || {
        echo "57u44: failed to create output dir $WH_CH520_OUTPUT_DIR" >&2
        _wh_ch520_cleanup
        trap - INT TERM
        return 1
    }
    outfile="$WH_CH520_OUTPUT_DIR/call-$(date +%Y%m%d-%H%M%S).${format}"

    echo "recording to: $outfile"
    echo "press Ctrl+C to stop."

    case "$format" in
        wav)
            parecord --device="${bus_name}.monitor" --file-format=wav --channels=2 "$outfile" &
            ;;
        ogg)
            parecord --device="${bus_name}.monitor" --file-format=ogg --channels=2 "$outfile" &
            ;;
        mp3)
            if ! command -v ffmpeg >/dev/null 2>&1; then
                echo "57u44: ffmpeg required for mp3 output" >&2
                _wh_ch520_cleanup
                trap - INT TERM
                return 1
            fi
            ffmpeg -loglevel error -f pulse -i "${bus_name}.monitor" -ac 2 -codec:a libmp3lame -q:a 2 "$outfile" &
            ;;
        *)
            echo "57u44: unknown WH_CH520_FORMAT '$format' (use wav, ogg or mp3)" >&2
            _wh_ch520_cleanup
            trap - INT TERM
            return 1
            ;;
    esac
    rec_pid=$!

    wait "$rec_pid"
    _wh_ch520_cleanup
    trap - INT TERM
}

cmd_register "wh-ch520 rec"  wh_ch520_rec  "[device]" "record a call (mic + call audio); Ctrl+C to stop"
cmd_register "wh-ch520 list" wh_ch520_list ""         "list connected audio devices (cards/sinks/sources)"
