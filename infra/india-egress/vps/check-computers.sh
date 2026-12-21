#!/usr/bin/env bash
# VPS side, read-only. Reports bot computers that are running on stale settings.
#
# Rakazo applies SANDBOX_COMPUTER_BROWSER_PROXY_PAC_URL and SANDBOX_COMPUTER_EGRESS only when it
# CREATES a computer. A computer that was already running when the setting changed keeps its
# old browser flags and its old (open) network until it is stopped and recreated. This script
# finds those computers so you do not discover them by watching a page load from the wrong country.
#
# A running computer is current when:
#   * its RAKAZO_BROWSER_PROXY_PAC_URL equals what the supervisor is configured with
#     (both unset counts as equal), and
#   * with SANDBOX_COMPUTER_EGRESS=restricted, its network bridge is named rakazo-c*.
#
# Values are compared by hash and never printed (a PAC is not secret, but env often is).
#
#   bash check-computers.sh                # human-readable report; exit 0 all current, 1 some stale
#   bash check-computers.sh --stale-names  # only the names of stale running computers, exit 0
#
# Run as root on the Docker host.

set -Eeuo pipefail

MODE="${1:-}"
case "$MODE" in "" | --stale-names) ;; *) echo "usage: $0 [--stale-names]" >&2; exit 2 ;; esac

hash_of() { printf '%s' "$1" | sha256sum | cut -c1-12; }

SUP="$(docker ps -q --filter label=com.docker.compose.service=supervisor)"
if [ "$(printf '%s\n' "$SUP" | grep -c .)" -ne 1 ]; then
  echo "expected exactly one running supervisor container, found: $(printf '%s\n' "$SUP" | grep -c .)" >&2
  exit 2
fi
WANT_PAC="$(docker exec "$SUP" printenv SANDBOX_COMPUTER_BROWSER_PROXY_PAC_URL 2>/dev/null || true)"
EGRESS="$(docker exec "$SUP" printenv SANDBOX_COMPUTER_EGRESS 2>/dev/null || true)"
WANT_HASH="$(hash_of "$WANT_PAC")"

stale=0
total=0
[ -z "$MODE" ] && echo "supervisor: egress=${EGRESS:-unset}, PAC $([ -n "$WANT_PAC" ] && echo "set (hash $WANT_HASH)" || echo "unset")"

for name in $(docker ps --filter name=rakazo-bot- --format '{{.Names}}'); do
  total=$((total + 1))
  reasons=""
  have_pac="$(docker inspect "$name" --format '{{range .Config.Env}}{{println .}}{{end}}' |
    grep '^RAKAZO_BROWSER_PROXY_PAC_URL=' | head -1 | cut -d= -f2- || true)"
  if [ "$(hash_of "$have_pac")" != "$WANT_HASH" ]; then
    reasons="$reasons PAC setting $([ -z "$have_pac" ] && echo missing || echo differs);"
  fi
  if [ "$EGRESS" = "restricted" ]; then
    restricted_bridge=0
    for net in $(docker inspect "$name" --format '{{range $k,$v := .NetworkSettings.Networks}}{{$v.NetworkID}} {{end}}'); do
      br="$(docker network inspect "$net" --format '{{index .Options "com.docker.network.bridge.name"}}' 2>/dev/null || true)"
      case "$br" in rakazo-c*) restricted_bridge=1 ;; esac
    done
    [ "$restricted_bridge" -eq 1 ] || reasons="$reasons network is not a restricted rakazo-c* bridge;"
  fi
  if [ -n "$reasons" ]; then
    stale=$((stale + 1))
    if [ "$MODE" = "--stale-names" ]; then echo "$name"; else echo "STALE  $name  (started $(docker inspect "$name" --format '{{.State.StartedAt}}' | cut -c1-19)):$reasons"; fi
  elif [ -z "$MODE" ]; then
    echo "OK     $name"
  fi
done

if [ -z "$MODE" ]; then
  echo "running computers: $total, stale: $stale"
  [ "$total" -gt 0 ] || echo "(none running: a stopped computer is recreated with current settings on its next start)"
  [ "$stale" -eq 0 ] || echo "fix: bash reprovision-computers.sh --yes   (stops stale computers; Rakazo recreates them on next use)"
  [ "$stale" -eq 0 ] || exit 1
fi
exit 0
