#!/usr/bin/env bash
# mod/docker/images.sh — 57u44 `docker images`: images no container uses.

# docker_images — lists the images that no container, running or
# stopped, was created from (the ones that only take up disk space),
# biggest first, one per line as SIZE<TAB>SHORT_ID<TAB>REPOSITORY:TAG.
# An image with several tags is listed once per tag.
docker_images() {
    local images cids used="" out

    if ! command -v docker >/dev/null 2>&1; then
        echo "57u44: docker not found" >&2
        return 1
    fi

    # Every image as SIZE<TAB>FULL_ID<TAB>REPOSITORY:TAG.
    images=$(docker images --no-trunc --format '{{.Size}}\t{{.ID}}\t{{.Repository}}:{{.Tag}}') || return 1
    if [[ -z "$images" ]]; then
        echo "no images"
        return 0
    fi

    # Full IDs of the images containers were created from. Checked
    # separately so that a failing `docker ps` doesn't make every image
    # look unused, and skipped without containers, since a bare
    # `docker inspect` would fail.
    cids=$(docker ps -aq) || return 1
    if [[ -n "$cids" ]]; then
        used=$(xargs docker inspect -f '{{.Image}}' <<<"$cids" | sort -u)
    fi

    out=$(grep -vFf <(printf '%s' "$used") <<<"$images" \
        | sort -hr \
        | awk -F'\t' '{print $1 "\t" substr($2, 8, 12) "\t" $3}')

    if [[ -z "$out" ]]; then
        echo "no unused images"
    else
        printf '%s\n' "$out"
    fi
}

cmd_register "docker images" docker_images "" "list images no container uses, biggest first"
