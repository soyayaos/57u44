#!/usr/bin/env bash
# mod/docker/ps.sh — 57u44 `docker ps`: containers per known network.

# _docker_uptime_since RFC3339_TIMESTAMP — prints a short human-readable
# duration ("2d 5h", "5h 12m", "12m 3s" or "3s") elapsed since the given
# timestamp (as found in `docker inspect`'s .State.StartedAt). Prints
# "-" if the timestamp can't be parsed.
_docker_uptime_since() {
    local started="$1" started_epoch now_epoch diff days hours mins secs

    started_epoch=$(date -d "$started" +%s 2>/dev/null) || { printf '-'; return; }
    now_epoch=$(date +%s)
    diff=$(( now_epoch - started_epoch ))
    (( diff < 0 )) && diff=0

    days=$(( diff / 86400 ))
    hours=$(( (diff % 86400) / 3600 ))
    mins=$(( (diff % 3600) / 60 ))
    secs=$(( diff % 60 ))

    if (( days > 0 )); then
        printf '%dd %dh' "$days" "$hours"
    elif (( hours > 0 )); then
        printf '%dh %dm' "$hours" "$mins"
    elif (( mins > 0 )); then
        printf '%dm %ds' "$mins" "$secs"
    else
        printf '%ds' "$secs"
    fi
}

# _docker_ps_print_network SUBNET NAME — prints one network's container
# table: a header line with the network's name and CIDR, then a row per
# container currently attached to it (running or not), each with its
# IP inside the network, uptime, status, and (for running containers)
# memory and CPU usage from `docker stats`.
_docker_ps_print_network() {
    local subnet="$1" name="$2"
    local -a cids=() cnames=()
    local cid cname

    printf '\n== %s (%s) ==\n' "$name" "$subnet"

    while IFS=$'\t' read -r cid cname; do
        [[ -n "$cid" ]] || continue
        cids+=("$cid")
        cnames+=("$cname")
    done < <(docker ps -a --filter "network=$name" --format '{{.ID}}'$'\t''{{.Names}}' 2>/dev/null)

    if (( ${#cnames[@]} == 0 )); then
        printf '  (no containers)\n'
        return 0
    fi

    # One `docker stats` call for every running container, instead of one
    # call per container, so this stays fast on networks with many services.
    local -A stat_cpu=() stat_mem=()
    while IFS=$'\t' read -r sname scpu smem; do
        [[ -n "$sname" ]] || continue
        stat_cpu["$sname"]="$scpu"
        stat_mem["$sname"]="$smem"
    done < <(docker stats --no-stream --format '{{.Name}}'$'\t''{{.CPUPerc}}'$'\t''{{.MemUsage}}' "${cnames[@]}" 2>/dev/null)

    local ip status started uptime mem cpu i
    printf '  %-22s %-15s %-10s %-10s %-24s %-8s\n' "NAME" "IP" "UPTIME" "STATUS" "MEM" "CPU"
    for i in "${!cnames[@]}"; do
        cname="${cnames[$i]}"
        cid="${cids[$i]}"

        ip=$(docker inspect --format "{{(index .NetworkSettings.Networks \"$name\").IPAddress}}" "$cid" 2>/dev/null)
        status=$(docker inspect --format '{{.State.Status}}' "$cid" 2>/dev/null)

        if [[ "$status" == "running" ]]; then
            started=$(docker inspect --format '{{.State.StartedAt}}' "$cid" 2>/dev/null)
            uptime=$(_docker_uptime_since "$started")
            mem="${stat_mem[$cname]:--}"
            cpu="${stat_cpu[$cname]:--}"
        else
            uptime="-"
            mem="-"
            cpu="-"
        fi

        printf '  %-22s %-15s %-10s %-10s %-24s %-8s\n' \
            "$cname" "${ip:--}" "$uptime" "${status:--}" "$mem" "$cpu"
    done
}

# docker_ps [CIDR] — lists, per network, the containers attached to it:
# name, IP, uptime, status and (for running containers) memory/CPU
# usage. With no argument, lists every network known to 57u44; given a
# CIDR (same normalization as docker_network_new/rm — a bare IP gets
# the default /24 mask appended), lists only that one.
docker_ps() {
    local requested="${1:-}" subnet=""
    local -a subnets=() names=()

    if ! command -v docker >/dev/null 2>&1; then
        echo "57u44: docker not found" >&2
        return 1
    fi

    if [[ -n "$requested" ]]; then
        if ! subnet=$(_docker_normalize_cidr "$requested"); then
            echo "57u44: invalid CIDR: $requested" >&2
            return 1
        fi
    fi

    local net_subnet net_name
    while IFS=$'\t' read -r net_subnet net_name; do
        [[ -n "$net_subnet" ]] || continue
        [[ -n "$subnet" && "$net_subnet" != "$subnet" ]] && continue
        subnets+=("$net_subnet")
        names+=("$net_name")
    done < <(cache_docker_network_rows)

    if [[ -n "$subnet" && ${#subnets[@]} -eq 0 ]]; then
        echo "57u44: unknown network: $subnet" >&2
        return 1
    fi

    if (( ${#subnets[@]} == 0 )); then
        echo "57u44: no docker networks yet, run 'docker network new' first" >&2
        return 0
    fi

    local i
    for i in "${!subnets[@]}"; do
        _docker_ps_print_network "${subnets[$i]}" "${names[$i]}"
    done
}

cmd_register "docker ps" docker_ps "[CIDR]" "list networks and their containers (all networks if omitted)"
cmd_complete "docker ps" cache_docker_network_subnets 1
