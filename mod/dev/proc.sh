#!/usr/bin/env bash
# mod/dev/proc.sh — 57u44 `dev proc ...`: process inspection helpers.

# _dev_proc_pid_complete PREV CUR — Tab-completion of running numeric PIDs.
_dev_proc_pid_complete() {
    local d
    for d in /proc/[0-9]*; do
        [[ -d "$d" ]] && printf '%s\n' "${d#/proc/}"
    done
}

# _dev_proc_show_fd FD_NUM STREAM_NAME CMD_NAME [ARGS...] — reads
# /proc/<pid>/fd/<FD_NUM> for a running process.
_dev_proc_show_fd() {
    local fd_num="$1" stream_name="$2" cmd_name="$3"
    shift 3
    local pid="${1:-}" fd_path

    if [[ "$pid" == "-h" || "$pid" == "--help" ]]; then
        echo "usage: $cmd_name <pid>" >&2
        return 0
    fi

    if (( $# != 1 )) || [[ -z "$pid" ]]; then
        echo "usage: $cmd_name <pid>" >&2
        return 1
    fi

    if ! [[ "$pid" =~ ^[0-9]+$ ]]; then
        echo "57u44: PID must be numeric: $pid" >&2
        return 1
    fi

    if [[ ! -d "/proc/$pid" ]]; then
        echo "57u44: no such process: $pid" >&2
        return 1
    fi

    fd_path="/proc/$pid/fd/$fd_num"
    if [[ ! -e "$fd_path" ]]; then
        echo "57u44: $stream_name descriptor not found for PID $pid" >&2
        return 1
    fi

    if ! cat "$fd_path"; then
        echo "57u44: failed to read $stream_name of PID $pid (permission denied or process exited)" >&2
        return 1
    fi
}

# dev_proc_show_stdout <PID> — reads /proc/<PID>/fd/1 via cat.
dev_proc_show_stdout() {
    _dev_proc_show_fd 1 stdout "dev proc show-stdout" "$@"
}

# dev_proc_show_stderr <PID> — reads /proc/<PID>/fd/2 via cat.
dev_proc_show_stderr() {
    _dev_proc_show_fd 2 stderr "dev proc show-stderr" "$@"
}

cmd_register "dev proc show-stdout" dev_proc_show_stdout "<pid>" "read /proc/<pid>/fd/1 of a running process"
cmd_complete "dev proc show-stdout" _dev_proc_pid_complete 1

cmd_register "dev proc show-stderr" dev_proc_show_stderr "<pid>" "read /proc/<pid>/fd/2 of a running process"
cmd_complete "dev proc show-stderr" _dev_proc_pid_complete 1
