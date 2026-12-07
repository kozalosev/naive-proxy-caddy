#!/usr/bin/env bash
# Installs a nightly updater for the NaiveProxy container:
# pulls the image and recreates the container if the image has changed.
#
# Usage:
#   install-updater.sh [systemd|cron] [COMPOSE_DIR]
#   install-updater.sh --uninstall
#
# Without a mode, systemd is used if it's running, cron otherwise.
# COMPOSE_DIR defaults to the current directory.
# The systemd timer needs root; the cron job goes to the current user's crontab.
set -euo pipefail

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
NAME=naive-proxy-update
UNIT_DIR=/etc/systemd/system
CRON_MARKER="# $NAME"
# Old versions of the image are pruned by this label, so other projects' images stay untouched
IMAGE_LABEL=org.opencontainers.image.source=https://github.com/kozalosev/naive-proxy-caddy

die() { echo "Error: $*" >&2; exit 1; }

usage() {
    sed -n '2,11s/^# \{0,1\}//p' "${BASH_SOURCE[0]}"
    exit "${1:-0}"
}

require_root() {
    [ "$(id -u)" -eq 0 ] || die "run as root (e.g. with sudo) to $1"
}

uninstall() {
    local removed=0
    if [ -f "$UNIT_DIR/$NAME.timer" ] || [ -f "$UNIT_DIR/$NAME.service" ]; then
        require_root "remove the systemd timer"
        systemctl disable --now "$NAME.timer" 2>/dev/null || true
        rm -f "$UNIT_DIR/$NAME.timer" "$UNIT_DIR/$NAME.service"
        systemctl daemon-reload
        echo "Removed the systemd timer"
        removed=1
    fi
    if grep -qF "$CRON_MARKER" <<< "$(crontab -l 2>/dev/null || true)"; then
        crontab -l | grep -vF "$CRON_MARKER" | crontab -
        echo "Removed the cron job of user $(id -un)"
        removed=1
    fi
    [ "$removed" -eq 1 ] || echo "No updater found (cron is checked for user $(id -un) only)"
}

install_systemd() {
    [ -d /run/systemd/system ] || die "systemd is not running here; use the cron mode"
    require_root "install the systemd timer"
    for ext in service timer; do
        [ -f "$SCRIPT_DIR/$NAME.$ext" ] || die "$SCRIPT_DIR/$NAME.$ext not found"
    done
    # The compose file mounts the Age key from ~, so the service needs the home
    # of the user who starts the container: the owner of the compose directory
    local owner home
    owner=$(stat -c %u "$COMPOSE_DIR")
    home=$(getent passwd "$owner" | cut -d: -f6)
    [ -n "$home" ] || die "can't find the home directory of the owner (uid $owner) of $COMPOSE_DIR"
    case "$COMPOSE_DIR$DOCKER$home" in
        *'|'* | *'&'* | *\\* | *'"'*) die "paths containing '|', '&', '\\' or '\"' are not supported" ;;
    esac

    sed -e "s|^WorkingDirectory=.*|WorkingDirectory=$COMPOSE_DIR|" \
        -e "s|^Environment=HOME=.*|Environment=\"HOME=$home\"|" \
        -e "s|^ExecStart=/usr/bin/docker |ExecStart=$DOCKER |" \
        -e "s|--filter label=[^ ]*|--filter label=$IMAGE_LABEL|" \
        "$SCRIPT_DIR/$NAME.service" > "$UNIT_DIR/$NAME.service"
    install -m 644 "$SCRIPT_DIR/$NAME.timer" "$UNIT_DIR/$NAME.timer"
    chmod 644 "$UNIT_DIR/$NAME.service"

    systemctl daemon-reload
    systemctl enable --now "$NAME.timer"
    echo "Installed the systemd timer for $COMPOSE_DIR (HOME=$home)"
    systemctl list-timers --no-pager "$NAME.timer"
    echo "Log: journalctl -u $NAME.service"
}

install_cron() {
    command -v crontab >/dev/null || die "crontab not found; install cron or use the systemd mode"
    command -v logger >/dev/null || die "logger not found"
    docker info >/dev/null 2>&1 || die "user $(id -un) can't run docker; add it to the docker group or run as root"
    case "$COMPOSE_DIR$DOCKER" in
        *"'"* | *%*) die "paths containing a single quote or '%' are not supported" ;;
    esac

    # Same schedule as the systemd timer; cron's PATH is minimal, hence the absolute docker path
    local job="30 4 * * * cd '$COMPOSE_DIR' && { '$DOCKER' compose pull -q && '$DOCKER' compose up -d && '$DOCKER' image prune -f --filter label=$IMAGE_LABEL; } 2>&1 | logger -t $NAME $CRON_MARKER"
    { crontab -l 2>/dev/null | grep -vF "$CRON_MARKER" || true; echo "$job"; } | crontab -
    echo "Installed the cron job for user $(id -un):"
    echo "  $job"
    echo "Log: journalctl -t $NAME (or grep $NAME in /var/log/syslog)"
}

case "${1:-}" in
    -h | --help) usage ;;
    --uninstall) uninstall; exit ;;
    systemd | cron) MODE=$1 ;;
    "") if [ -d /run/systemd/system ]; then MODE=systemd; else MODE=cron; fi ;;
    *) usage 1 >&2 ;;
esac

COMPOSE_DIR=$(cd "${2:-.}" 2>/dev/null && pwd) || die "directory ${2:-.} not found"
found=0
for f in compose.yaml compose.yml docker-compose.yaml docker-compose.yml; do
    if [ -f "$COMPOSE_DIR/$f" ]; then found=1; fi
done
[ "$found" -eq 1 ] || die "no compose file in $COMPOSE_DIR; pass the directory with docker-compose.yml"

DOCKER=$(command -v docker) || die "docker not found"
"$DOCKER" compose version >/dev/null 2>&1 || die "the docker compose plugin is not installed"

"install_$MODE"
