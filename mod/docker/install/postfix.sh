#!/usr/bin/env bash
# mod/docker/install/postfix.sh — 57u44 `docker install postfix`: an SMTP
# relay for the other containers on its network.

# boky/postfix has no bare-major floating tags (no "5", no "release-5"
# like mattermost) — only full semver releases (e.g. "5.1.0") plus the
# floating "latest"/"edge" tags. So VERSION here is spliced directly
# into the image tag, same as docker_install_pg/docker_install_forgejo.
DOCKER_POSTFIX_DEFAULT_VERSION=5.1.0

# Custom postfix init scripts: boky/postfix runs every *.sh file found
# under /docker-init.d/ at the end of its startup script (see "Using
# custom init scripts" in the image's README). Bind-mounted read-only
# from docker/postfix/config at the project root — checked into the
# repo, unlike tmp/docker's gitignored runtime data — so scripts there
# (e.g. header-masking) apply to every postfix container this installs.
DOCKER_POSTFIX_INIT_DIR="${DOCKER_POSTFIX_INIT_DIR:-$ROOT_DIR/docker/postfix/config}"

# docker_install_postfix [VERSION] — installs a boky/postfix SMTP relay
# ("postfix null client", default version 5.1.0) on a network chosen
# interactively, with a fixed free IP. It's meant to be used by other
# containers on the same network as their outgoing mail relay, on port
# 587 (the image's submission port; port 25 isn't exposed).
#
# Prompts for the space-separated list of sender domains allowed to
# relay mail (ALLOWED_SENDER_DOMAINS) — postfix refuses to start
# without either that or ALLOW_EMPTY_SENDER_DOMAINS set, so an empty
# answer here sets ALLOW_EMPTY_SENDER_DOMAINS=true instead.
#
# DOCKER_POSTFIX_INIT_DIR is bind-mounted at /docker-init.d:ro when it
# exists. Persistent data under tmp/docker/<NETWORK>/<CONTAINER_NAME>:
# the mail queue (/var/spool/postfix), generated DKIM keys
# (/etc/opendkim/keys), and TLS certs consumed by a custom init script
# (/opt/certs) — so a container restart doesn't lose in-flight mail,
# force re-generating (and re-publishing in DNS) DKIM keys, or drop
# certs that aren't baked into the image. The image re-chowns
# /var/spool/postfix itself on startup (it starts as root, same as
# postgres/forgejo — see SKIP_ROOT_SPOOL_CHOWN in the README), so no
# manual chown is needed here (unlike mattermost).
docker_install_postfix() {
    local version="${1:-$DOCKER_POSTFIX_DEFAULT_VERSION}"
    local network_subnet network_name name ip domains data_dir
    local -a custom_env_args=() domain_env_args=() init_volume_args=()

    if ! command -v docker >/dev/null 2>&1; then
        echo "57u44: docker not found" >&2
        return 1
    fi

    _docker_prompt_network network_subnet network_name || return 1

    name="57u44_postfix_${version}"

    if docker inspect "$name" >/dev/null 2>&1; then
        echo "57u44: container $name already exists" >&2
        return 1
    fi

    read -r -p "allowed sender domains (space-separated, empty to allow any): " domains
    if [[ -n "$domains" ]]; then
        domain_env_args=(-e "ALLOWED_SENDER_DOMAINS=$domains")
    else
        domain_env_args=(-e "ALLOW_EMPTY_SENDER_DOMAINS=true")
    fi

    if [[ -d "$DOCKER_POSTFIX_INIT_DIR" ]]; then
        init_volume_args=(-v "$DOCKER_POSTFIX_INIT_DIR:/docker-init.d:ro")
    fi

    ip=$(cache_docker_container_next_free_ip "$network_subnet") || return 1
    data_dir=$(docker_container_data_dir "$network_name" "$name") || return 1
    mkdir -p "$data_dir"/{spool,dkim-keys,certs} || {
        echo "57u44: failed to create data dirs under $data_dir" >&2
        return 1
    }
    mapfile -d '' custom_env_args < <(_docker_custom_env_args "$name")

    if ! docker run -d \
        --name "$name" \
        --network "$network_name" \
        --ip "$ip" \
        "${domain_env_args[@]}" \
        "${init_volume_args[@]}" \
        -v "$data_dir/spool:/var/spool/postfix" \
        -v "$data_dir/dkim-keys:/etc/opendkim/keys" \
        -v "$data_dir/certs:/opt/certs" \
        "${custom_env_args[@]}" \
        "boky/postfix:$version" >/dev/null
    then
        echo "57u44: failed to start $name" >&2
        return 1
    fi

    cache_docker_container_add "$name" "$network_subnet" "$ip" "postfix" "$version"

    echo "installed $name on $network_name ($ip)"
    echo "SMTP relay on $ip:587"
}

cmd_register "docker install postfix" docker_install_postfix "[version]" \
    "install a postfix SMTP relay (asks which network and sender domains)"
