#!/usr/bin/env bash
# mod/docker/network.sh — 57u44 `docker network new|list|rm`: docker
# networks with 57u44-picked subnets, tracked in the cache db.

# docker_network_new [CIDR] — creates the docker network 57u44_network_<CIDR>.
#
# If CIDR is not given explicitly, the next subnet from the automatic
# sequence 10.0.N.0/24 is used (see cache_docker_network_next_auto_index).
# If CIDR is given without a mask, the default mask (/24) is appended.
docker_network_new() {
    local requested="${1:-}" subnet auto_index name

    if ! command -v docker >/dev/null 2>&1; then
        echo "57u44: docker not found" >&2
        return 1
    fi

    if [[ -n "$requested" ]]; then
        if ! subnet=$(_docker_normalize_cidr "$requested"); then
            echo "57u44: invalid CIDR: $requested" >&2
            return 1
        fi
        auto_index=""
    else
        auto_index=$(cache_docker_network_next_auto_index)
        subnet="10.0.${auto_index}.0/${DOCKER_NETWORK_AUTO_PREFIX}"
    fi

    name="57u44_network_${subnet}"

    if ! docker network create --subnet "$subnet" "$name" >/dev/null; then
        echo "57u44: failed to create network $name (subnet $subnet)" >&2
        return 1
    fi

    cache_docker_network_add "$subnet" "$name" "$auto_index"
    echo "created network $name (subnet $subnet)"
}

# docker_network_rm CIDR — removes the docker network 57u44_network_<CIDR>
# and forgets it in the cache. CIDR without a mask gets the default mask
# (/24) appended, same normalization as docker_network_new.
docker_network_rm() {
    local requested="${1:-}" subnet name

    if [[ -z "$requested" ]]; then
        echo "usage: docker network rm <CIDR>" >&2
        return 1
    fi

    if ! command -v docker >/dev/null 2>&1; then
        echo "57u44: docker not found" >&2
        return 1
    fi

    if ! subnet=$(_docker_normalize_cidr "$requested"); then
        echo "57u44: invalid CIDR: $requested" >&2
        return 1
    fi

    name="57u44_network_${subnet}"

    if ! docker network rm "$name" >/dev/null; then
        echo "57u44: failed to remove network $name (subnet $subnet)" >&2
        return 1
    fi

    cache_docker_network_del "$subnet"
    echo "removed network $name (subnet $subnet)"
}

cmd_register "docker network new"  docker_network_new        "[CIDR]" "create a docker network"
cmd_register "docker network list" cache_docker_network_list ""       "list known docker networks"
cmd_register "docker network rm"   docker_network_rm         "<CIDR>" "remove a docker network"
cmd_complete "docker network rm"   cache_docker_network_subnets 1
