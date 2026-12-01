#!/usr/bin/env bash
# mod/dev/get-mips.sh — 57u44 `dev get-mips`: measures single-core and estimated
# total CPU MIPS using `perf stat` and `sysbench cpu`.
#
# Requires perf, sysbench, taskset, nproc, bc, and root rights (sudo) for
# perf hardware instruction counters.

# _dev_get_mips_usage — prints usage for `dev get-mips`.
_dev_get_mips_usage() {
    cat >&2 <<'EOF'
usage: dev get-mips [options]

options:
  -c, --core <id>    CPU core to pin with taskset (default 0)
  -t, --time <sec>   sysbench duration in seconds (default 10)
      --dry-run      show command without running benchmark
  -h, --help         show this help
EOF
}

# _dev_get_mips_complete PREV CUR — Tab-completion for `get-mips`.
_dev_get_mips_complete() {
    printf '%s\n' -c --core -t --time --dry-run -h --help
}

# dev_get_mips [OPTIONS...] — benchmarks 1-thread CPU instructions/sec on
# a pinned core and prints per-core and multi-core MIPS.
dev_get_mips() {
    local core="0" duration="" dry_run=0
    local tool cores out instr time_s mips1 mips_all
    local -a root=() sysbench_args=(cpu --threads=1)

    while (( $# > 0 )); do
        case "$1" in
            -h|--help)
                _dev_get_mips_usage
                return 0
                ;;
            -c|--core)
                (( $# < 2 )) && { echo "57u44: $1 requires a value" >&2; return 1; }
                core="$2"
                shift 2
                ;;
            --core=*)
                core="${1#*=}"
                shift
                ;;
            -t|--time)
                (( $# < 2 )) && { echo "57u44: $1 requires a value" >&2; return 1; }
                duration="$2"
                shift 2
                ;;
            --time=*)
                duration="${1#*=}"
                shift
                ;;
            --dry-run)
                dry_run=1
                shift
                ;;
            *)
                echo "57u44: unknown option: $1" >&2
                _dev_get_mips_usage
                return 1
                ;;
        esac
    done

    if ! [[ "$core" =~ ^[0-9]+$ ]]; then
        echo "57u44: --core must be a non-negative integer" >&2
        return 1
    fi

    if [[ -n "$duration" ]]; then
        if ! [[ "$duration" =~ ^[0-9]+$ ]] || (( duration < 1 )); then
            echo "57u44: --time must be a positive integer" >&2
            return 1
        fi
        sysbench_args+=("--time=$duration")
    fi

    if (( EUID != 0 )); then
        root=(sudo)
    fi

    if [[ "$dry_run" -eq 1 ]]; then
        echo "[dry-run] LC_ALL=C ${root[*]:+${root[*]} }perf stat -x, -e instructions taskset -c $core sysbench ${sysbench_args[*]} run"
        return 0
    fi

    for tool in perf sysbench taskset nproc bc; do
        if ! command -v "$tool" >/dev/null 2>&1; then
            echo "57u44: $tool not found" >&2
            return 1
        fi
    done

    if (( EUID != 0 )) && ! command -v sudo >/dev/null 2>&1; then
        echo "57u44: root rights needed for perf: run as root or install sudo" >&2
        return 1
    fi

    cores=$(nproc) || return 1

    out=$(LC_ALL=C "${root[@]}" perf stat -x, -e instructions \
        taskset -c "$core" sysbench "${sysbench_args[@]}" run 2>&1)

    instr=$(printf '%s\n' "$out" | grep -i instructions | head -1 | cut -d, -f1)
    time_s=$(printf '%s\n' "$out" | grep "total time" | grep -o '[0-9.]*' | head -1)

    if [[ -z "$instr" || ! "$instr" =~ ^[0-9]+$ ]]; then
        echo "57u44: failed to parse instruction count from perf output" >&2
        printf '%s\n' "$out" >&2
        return 1
    fi

    if [[ -z "$time_s" || ! "$time_s" =~ ^[0-9]+\.?[0-9]*$ ]]; then
        echo "57u44: failed to parse elapsed time from sysbench output" >&2
        printf '%s\n' "$out" >&2
        return 1
    fi

    mips1=$(echo "scale=2; $instr / $time_s / 1000000" | bc -l)
    mips_all=$(echo "scale=2; $mips1 * $cores" | bc -l)

    echo "Instructions:   $instr"
    echo "Time:           ${time_s}s"
    echo "Cores:          $cores"
    echo "MIPS per core:  $mips1"
    echo "MIPS max:       $mips_all"
}

cmd_register "dev get-mips" dev_get_mips "[options]" "measure CPU MIPS via perf stat and sysbench"
cmd_complete "dev get-mips" _dev_get_mips_complete
