#!/bin/bash
# move-volumes.sh: copy Docker's named volumes into rootless Podman.
# Run it as your normal user, after docker compose down and stopping Docker.
# It asks for your sudo password (Docker's volumes belong to root).
set -e
src=/var/lib/docker/volumes
mkdir -p ~/volume-move
for v in $(sudo ls "$src"); do
  sudo test -d "$src/$v/_data" || continue   # skip Docker's own files
  [[ $v =~ ^[0-9a-f]{64}$ ]] && continue     # skip anonymous volumes
  if podman volume exists "$v"; then
    echo "skipped  $v (already in Podman)"; continue
  fi
  sudo tar -C "$src/$v/_data" -cf ~/volume-move/"$v".tar .
  podman volume create "$v" >/dev/null
  podman volume import "$v" ~/volume-move/"$v".tar
  echo "imported $v"
done
