#!/usr/bin/env bash
# mod/docker/port.sh — 57u44 `docker port`: a container's published ports.

# docker_port NAME — lists a container's published ports (host -> container),
# like `docker port`; says so explicitly when there are none, since docker
# itself prints nothing in that case — and also when the container isn't
# running, because port mappings only exist for a running container.
docker_port() {
    local name="${1:-}" out running

    if [[ -z "$name" ]]; then
        echo "usage: docker port <name>" >&2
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

    running=$(docker inspect --format '{{.State.Running}}' "$name")
    if [[ "$running" != "true" ]]; then
        echo "$name: not running (ports are only mapped while a container runs)"
        return 1
    fi

    out=$(docker port "$name") || return 1
    if [[ -z "$out" ]]; then
        echo "$name: no published ports"
    else
        printf '%s\n' "$out"
    fi
}

cmd_register "docker port" docker_port "<name>" "list a docker container's published ports"
cmd_complete "docker port" cache_docker_container_names 1
