#!/bin/bash
#
# Run `docker system prune --all` once a day. It removes stopped containers,
# unused networks, images no container uses and the build cache. Volumes stay.
#
# The com.ivan.docker-prune LaunchAgent starts this every hour. It prunes only
# while Docker Desktop is running and at most once in 20 hours, so a day the
# daemon was off is caught up the next time it is on.

set -u

export PATH="/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"

STAMP="$HOME/Library/Caches/com.ivan.docker-prune.stamp"

log() { echo "$(date '+%Y-%m-%d %H:%M:%S') $*"; }

[ -f "$STAMP" ] && [ -n "$(find "$STAMP" -mmin -1200)" ] && exit 0
docker info >/dev/null 2>&1 || exit 0

log "pruning"
docker system prune --all --force && touch "$STAMP"
