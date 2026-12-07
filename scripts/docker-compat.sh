# docker-compat.sh — run `docker` / `docker compose` against Apple's `container`
#
# Apple's `container` CLI (1.0.0+) is close to Docker but nests/renames some
# commands, so a plain `alias docker=container` breaks for ps/images/pull/...
# These are shell *functions* (argument-translating "aliases"); works in zsh & bash.
#
# Install:
#   echo 'source "/path/to/AppleContainerUI/scripts/docker-compat.sh"' >> ~/.zshrc
#   (or, in the app: Settings → General → Install Docker aliases)
#   exec zsh   # or open a new terminal
#
# Requires: container (https://github.com/apple/container) and, for compose,
#           container-compose 1.3.0+ (brew install container-compose).

docker() {
  case "$1" in
    # --- images: Docker keeps these at top level, container nests under `image`
    images)        shift; command container image list "$@" ;;
    rmi)           shift; command container image delete "$@" ;;
    pull)          shift; command container image pull "$@" ;;
    push)          shift; command container image push "$@" ;;
    tag)           shift; command container image tag "$@" ;;
    load)          shift; command container image load "$@" ;;
    save)          shift; command container image save "$@" ;;

    # --- containers
    ps)            shift; command container list "$@" ;;          # add -a for all
    # `docker container <x>` management group -> strip "container", re-dispatch
    container)     shift; docker "$@" ;;

    # --- registry auth
    login)         shift; command container registry login "$@" ;;
    logout)        shift; command container registry logout "$@" ;;

    # --- info / version
    info)          shift; command container system status "$@" ;;
    version|-v|--version) command container --version ;;

    # --- compose (see _docker_compose below)
    compose)       shift; _docker_compose "$@" ;;

    # Everything else maps 1:1: run, create, start, stop, kill, rm, exec, logs,
    # inspect, stats, cp, commit, export, prune, build, image, network, volume,
    # system, builder, ...
    *)             command container "$@" ;;
  esac
}

# `docker compose ...` -> container-compose. Global options (-f, -p, --profile)
# go before the subcommand, as with Docker.
#
# container-compose 1.3.0 has: up, down, build, pull, ps, images, version.
# Its `down` only *stops* containers (Docker's removes them), which is exactly
# what `docker compose stop` does, so `stop` maps to it. Not available: logs,
# restart, start, rm, exec, ls — use `docker logs/restart/rm/exec <name>` on the
# container (named <project>-<service>) instead.
_docker_compose() {
  local args=() arg skip=0 found=0
  for arg in "$@"; do
    if [ "$found" -eq 1 ] || [ "$skip" -eq 1 ]; then
      skip=0; args+=("$arg"); continue
    fi
    case "$arg" in
      -f|--file|-p|--project-name|--profile) skip=1 ;;   # next word is their value
      -*) ;;
      stop) arg=down; found=1 ;;
      *) found=1 ;;                                        # the subcommand
    esac
    args+=("$arg")
  done
  command container-compose "${args[@]}"
}

# `docker-compose ...` (the legacy hyphenated binary) -> same as `docker compose`
docker-compose() { _docker_compose "$@"; }
