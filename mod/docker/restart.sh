#!/usr/bin/env bash
# mod/docker/restart.sh — 57u44 `docker restart`: recreates a container so
# .env changes and newly required published ports take effect.

# docker_restart NAME — restarts a docker container by name (any
# container docker knows about, not just ones tracked by 57u44), by
# recreating it from its own inspected config (image, network, IP,
# volumes, env). A plain `docker restart` only stops/starts the existing
# process without touching its config — env vars are fixed at
# container-creation time, so .env changes (see _docker_custom_env_args)
# would never take effect. Recreating instead replays the container's
# previous env and then overlays the current .env values on top of it (a
# later "-e KEY=..." always wins over an earlier one for the same key),
# so this also picks up variables that were added to .env after the
# container was first installed. Published ports are handled the same
# way: the container's existing ones are replayed, then whatever its
# service requires (see _docker_service_published_ports) is added on top
# if missing — so a container installed before its service started
# needing a port gets it on restart. Anything else not tracked by 57u44
# itself (restart policy, custom entrypoint) isn't reproduced, since none
# of 57u44's installers use those.
#
# The old container is stopped and renamed out of the way rather than
# removed outright, so that if the recreated one fails to start (bad
# image, IP conflict, ...) the original is renamed back and restarted
# instead of leaving the service down with nothing to roll back to.
docker_restart() {
    local name="${1:-}" image network ip mode line src dst rw backup host_ip host_port port spec
    local -a env_args=() mount_args=() custom_env_args=() network_args=() cmd_args=() port_args=()
    local -A bound_ports=()

    if [[ -z "$name" ]]; then
        echo "usage: docker restart <name>" >&2
        return 1
    fi

    if ! command -v docker >/dev/null 2>&1; then
        echo "57u44: docker not found" >&2
        return 1
    fi

    if ! docker inspect "$name" >/dev/null 2>&1; then
        echo "57u44: container $name not found" >&2
        return 1
    fi

    image=$(docker inspect --format '{{.Config.Image}}' "$name")
    network=$(docker inspect --format '{{range $k, $v := .NetworkSettings.Networks}}{{$k}}{{end}}' "$name")
    # --ip only works on user-defined networks (which is all 57u44 ever
    # creates via `docker network new`); docker's built-in "bridge",
    # "host" and "none" pseudo-networks reject it.
    if [[ -n "$network" && "$network" != "bridge" && "$network" != "host" && "$network" != "none" ]]; then
        ip=$(docker inspect --format "{{(index .NetworkSettings.Networks \"$network\").IPAddress}}" "$name")
        network_args=(--network "$network")
        [[ -n "$ip" ]] && network_args+=(--ip "$ip")
    elif [[ -n "$network" ]]; then
        network_args=(--network "$network")
    fi

    while IFS= read -r line; do
        [[ -n "$line" ]] && env_args+=(-e "$line")
    done < <(docker inspect --format '{{range .Config.Env}}{{.}}{{"\n"}}{{end}}' "$name")

    while IFS=$'\t' read -r src dst rw; do
        [[ -n "$src" ]] || continue
        mode="rw"
        [[ "$rw" == "false" ]] && mode="ro"
        mount_args+=(-v "$src:$dst:$mode")
    done < <(docker inspect --format '{{range .Mounts}}{{.Source}}'$'\t''{{.Destination}}'$'\t''{{.RW}}{{"\n"}}{{end}}' "$name")

    # HostIp goes last: it's usually empty, and a leading empty tab-separated
    # field would be swallowed by read (tab is IFS whitespace).
    while IFS=$'\t' read -r port host_port host_ip; do
        [[ -n "$port" ]] || continue
        bound_ports["$port"]=1
        if [[ -n "$host_ip" ]]; then
            port_args+=(-p "$host_ip:$host_port:$port")
        else
            port_args+=(-p "$host_port:$port")
        fi
    done < <(docker inspect --format '{{range $port, $bindings := .HostConfig.PortBindings}}{{range $bindings}}{{$port}}'$'\t''{{.HostPort}}'$'\t''{{.HostIp}}{{"\n"}}{{end}}{{end}}' "$name")

    # spec is HOST:CONTAINER/PROTO; the inspect keys above are CONTAINER/PROTO.
    while IFS= read -r spec; do
        [[ -n "$spec" && -z "${bound_ports[${spec#*:}]:-}" ]] || continue
        port_args+=(-p "$spec")
    done < <(_docker_service_published_ports "$(cache_docker_container_service "$name")")

    # Config.Cmd always reflects the effective command, whether it's the
    # image's own default (postgres, forgejo, mattermost, postfix — none
    # of 57u44's installers override it) or a runtime override, so
    # replaying it back is always safe and keeps recreation from
    # silently falling back to the image's default command for a
    # container that had a custom one.
    while IFS= read -r line; do
        [[ -n "$line" ]] && cmd_args+=("$line")
    done < <(docker inspect --format '{{range .Config.Cmd}}{{.}}{{"\n"}}{{end}}' "$name")

    mapfile -d '' custom_env_args < <(_docker_custom_env_args "$name")

    backup="${name}_57u44_bak_$$"

    if ! docker stop "$name" >/dev/null; then
        echo "57u44: failed to stop $name" >&2
        return 1
    fi

    if ! docker rename "$name" "$backup" >/dev/null; then
        echo "57u44: failed to rename $name out of the way, restarting it as-is" >&2
        docker start "$name" >/dev/null
        return 1
    fi

    if docker run -d \
        --name "$name" \
        "${network_args[@]}" \
        "${port_args[@]}" \
        "${env_args[@]}" \
        "${custom_env_args[@]}" \
        "${mount_args[@]}" \
        "$image" \
        "${cmd_args[@]}" >/dev/null
    then
        docker rm -f "$backup" >/dev/null
        echo "restarted $name (recreated to pick up .env changes)"
        return 0
    fi

    echo "57u44: failed to recreate $name, rolling back to the previous container" >&2
    docker rename "$backup" "$name" >/dev/null
    docker start "$name" >/dev/null
    return 1
}

cmd_register "docker restart" docker_restart "<name>" "recreate a docker container (picks up .env changes)"
cmd_complete "docker restart" cache_docker_container_names 1
