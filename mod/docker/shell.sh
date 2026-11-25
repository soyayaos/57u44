#!/usr/bin/env bash
# mod/docker/shell.sh — 57u44 `docker shell`: interactive shell in a container.

# docker_shell NAME — opens an interactive shell inside a running docker
# container, auto-detecting which shell the image actually has: prefers
# bash, falling back to sh (many minimal images, e.g. alpine-based, ship
# only sh).
docker_shell() {
    local name="${1:-}"

    if [[ -z "$name" ]]; then
        echo "usage: docker shell <name>" >&2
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

    docker exec -it "$name" sh -c 'if command -v bash >/dev/null 2>&1; then exec bash; else exec sh; fi'
}

cmd_register "docker shell" docker_shell "<name>" "open a shell in a docker container (auto-detects bash/sh)"
cmd_complete "docker shell" cache_docker_container_names 1
