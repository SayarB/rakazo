#!/usr/bin/env bash
# VPS side, read-only. Reports bot computers (running OR stopped) that carry stale settings.
#
# Rakazo applies computer settings only when it CREATES a computer. On the next use of an
# existing computer it either resumes it as it is or replaces it, and it replaces it only when a
# setting on its short check list differs (image, DNS, mounts, locale, browser proxy PAC, ...).
# RAKAZO_COMPUTER_MEMORY, _SWAP and _CPUS are not on that list, and neither is the egress mode
# for an already-attached network, so a stopped computer is restarted exactly as it was. This
# script finds those computers so you do not discover them by a crashing tab or by watching a
# page load from the wrong country.
#
# A computer is current when:
#   * its RAKAZO_BROWSER_PROXY_PAC_URL equals what the supervisor is configured with
#     (both unset counts as equal),
#   * with SANDBOX_COMPUTER_EGRESS=restricted, its network bridge is named rakazo-c* (checked
#     only while it runs: a stopped computer has no network), and
#   * its memory limit and memory+swap limit equal what RAKAZO_COMPUTER_MEMORY and
#     RAKAZO_COMPUTER_SWAP resolve to (unset means Rakazo's defaults: 2g and no swap).
#
# Values are compared by hash or as numbers; env values are never printed.
#
#   bash check-computers.sh                # human-readable report; exit 0 all current, 1 some stale
#   bash check-computers.sh --stale-names  # only the names of stale computers, exit 0
#
# Run as root on the Docker host.

set -Eeuo pipefail

MODE="${1:-}"
case "$MODE" in "" | --stale-names) ;; *) echo "usage: $0 [--stale-names]" >&2; exit 2 ;; esac

hash_of() { printf '%s' "$1" | sha256sum | cut -c1-12; }

# Bytes from a docker-style size ("2g", "1536m", "1073741824"); "0"/"unlimited"/"none" -> 0.
# Mirrors parseMemoryBytes in the supervisor.
to_bytes() {
  local v
  v="$(printf '%s' "$1" | tr '[:upper:]' '[:lower:]' | tr -d '[:space:]')"
  case "$v" in 0 | unlimited | none) echo 0; return ;; esac
  if ! [[ "$v" =~ ^([0-9]+(\.[0-9]+)?)([bkmg])?b?$ ]]; then
    echo "cannot parse size '$1'" >&2
    return 1
  fi
  awk -v n="${BASH_REMATCH[1]}" -v u="${BASH_REMATCH[3]:-b}" \
    'BEGIN { s = (u == "k") ? 1024 : (u == "m") ? 1048576 : (u == "g") ? 1073741824 : 1; printf "%d", n * s }'
}

SUP="$(docker ps -q --filter label=com.docker.compose.service=supervisor)"
if [ "$(printf '%s\n' "$SUP" | grep -c .)" -ne 1 ]; then
  echo "expected exactly one running supervisor container, found: $(printf '%s\n' "$SUP" | grep -c .)" >&2
  exit 2
fi
sup_env() { docker exec "$SUP" printenv "$1" 2>/dev/null || true; }
WANT_PAC="$(sup_env SANDBOX_COMPUTER_BROWSER_PROXY_PAC_URL)"
EGRESS="$(sup_env SANDBOX_COMPUTER_EGRESS)"
WANT_HASH="$(hash_of "$WANT_PAC")"

MEM_RAW="$(sup_env RAKAZO_COMPUTER_MEMORY)"; [ -n "${MEM_RAW// /}" ] || MEM_RAW="2g"
SWAP_RAW="$(sup_env RAKAZO_COMPUTER_SWAP)"; [ -n "${SWAP_RAW// /}" ] || SWAP_RAW="0"
WANT_MEM="$(to_bytes "$MEM_RAW")"
case "$(printf '%s' "$SWAP_RAW" | tr '[:upper:]' '[:lower:]' | tr -d '[:space:]')" in
  0 | none) WANT_MEMSWAP=$((WANT_MEM == 0 ? 0 : WANT_MEM)) ;;
  unlimited) WANT_MEMSWAP=$((WANT_MEM == 0 ? 0 : -1)) ;;
  *) WANT_MEMSWAP=$((WANT_MEM == 0 ? 0 : WANT_MEM + $(to_bytes "$SWAP_RAW"))) ;;
esac

stale=0
running=0
total=0
if [ -z "$MODE" ]; then
  echo "supervisor: egress=${EGRESS:-unset}, PAC $([ -n "$WANT_PAC" ] && echo "set (hash $WANT_HASH)" || echo "unset"), memory ${MEM_RAW}, swap ${SWAP_RAW}"
fi

for name in $(docker ps -a --filter name=rakazo-bot- --format '{{.Names}}'); do
  total=$((total + 1))
  state="$(docker inspect "$name" --format '{{.State.Status}}')"
  [ "$state" = "running" ] && running=$((running + 1))
  reasons=""

  have_pac="$(docker inspect "$name" --format '{{range .Config.Env}}{{println .}}{{end}}' |
    grep '^RAKAZO_BROWSER_PROXY_PAC_URL=' | head -1 | cut -d= -f2- || true)"
  if [ "$(hash_of "$have_pac")" != "$WANT_HASH" ]; then
    reasons="$reasons PAC setting $([ -z "$have_pac" ] && echo missing || echo differs);"
  fi

  # A stopped computer has no network: Rakazo hands the per-bot network back on stop and
  # rebuilds it (restricted-named) on resume, so the bridge is only checked while running.
  if [ "$EGRESS" = "restricted" ] && [ "$state" = "running" ]; then
    restricted_bridge=0
    for net in $(docker inspect "$name" --format '{{range $k,$v := .NetworkSettings.Networks}}{{$v.NetworkID}} {{end}}'); do
      br="$(docker network inspect "$net" --format '{{index .Options "com.docker.network.bridge.name"}}' 2>/dev/null || true)"
      case "$br" in rakazo-c*) restricted_bridge=1 ;; esac
    done
    [ "$restricted_bridge" -eq 1 ] || reasons="$reasons network is not a restricted rakazo-c* bridge;"
  fi

  have_mem="$(docker inspect "$name" --format '{{.HostConfig.Memory}}')"
  have_memswap="$(docker inspect "$name" --format '{{.HostConfig.MemorySwap}}')"
  if [ "$have_mem" != "$WANT_MEM" ]; then
    reasons="$reasons memory limit is $((have_mem / 1048576)) MiB, want $((WANT_MEM / 1048576)) MiB;"
  elif [ "$have_memswap" != "$WANT_MEMSWAP" ]; then
    reasons="$reasons swap limit differs (memory+swap is $have_memswap, want $WANT_MEMSWAP);"
  fi

  if [ -n "$reasons" ]; then
    stale=$((stale + 1))
    if [ "$MODE" = "--stale-names" ]; then
      echo "$name"
    else
      echo "STALE  $name  [$state, created $(docker inspect "$name" --format '{{.Created}}' | cut -c1-19)]:$reasons"
    fi
  elif [ -z "$MODE" ]; then
    echo "OK     $name  [$state]"
  fi
done

if [ -z "$MODE" ]; then
  echo "computers: $total ($running running), stale: $stale"
  [ "$total" -gt 0 ] || echo "(no computers exist: Rakazo creates one with the current settings on first use)"
  [ "$stale" -eq 0 ] || echo "fix: bash reprovision-computers.sh --yes   (removes stale computers; Rakazo creates fresh ones on next use)"
  [ "$stale" -eq 0 ] || exit 1
fi
exit 0
