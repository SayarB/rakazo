#!/usr/bin/env bash
# VPS side. Removes bot computers that carry stale settings (see check-computers.sh), so that
# Rakazo creates fresh ones with the current memory, PAC and egress settings on next use.
#
# Why remove and not only stop: Rakazo resumes a stopped computer as it is unless one of a short
# list of settings changed, and the memory/swap/CPU limits are not on that list. Removing the
# container is the one step that always works, and it is the same thing Rakazo itself does when
# it replaces a computer.
#
# What this does NOT touch: any container whose name does not start with "rakazo-bot-", the
# supervisor, the database, any volume (the computer's home and saved browser profiles, which
# hold logins and cookies, live in a named volume and are reused by the new computer), and the
# per-bot Docker networks.
#
# What it DOES do: interrupts whatever the bot is doing in a running computer and drops that
# computer's open tabs and in-memory session. Run it when nobody is mid-task, or accept that
# the task is cut off.
#
#   bash reprovision-computers.sh              # dry run: list what would be removed
#   bash reprovision-computers.sh --yes        # stop (graceful, 30 s) and remove the stale computers
#   bash reprovision-computers.sh --all --yes  # the same for EVERY bot computer, running or stopped
#
# Run as root on the Docker host, after any change to RAKAZO_COMPUTER_MEMORY / _SWAP / _CPUS,
# SANDBOX_COMPUTER_EGRESS or SANDBOX_COMPUTER_BROWSER_PROXY_PAC_URL, and after upgrading Rakazo.

set -Eeuo pipefail

SELECT="--stale"
YES=0
for a in "$@"; do
  case "$a" in
    --stale) SELECT="--stale" ;;
    --all) SELECT="--all" ;;
    --yes) YES=1 ;;
    *) echo "usage: $0 [--stale|--all] [--yes]" >&2; exit 2 ;;
  esac
done

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if [ "$SELECT" = "--all" ]; then
  names="$(docker ps -a --filter name=rakazo-bot- --format '{{.Names}}')"
else
  names="$(bash "$here/check-computers.sh" --stale-names)"
fi

if [ -z "$names" ]; then
  echo "nothing to do: no $([ "$SELECT" = "--all" ] && echo "bot computers" || echo "stale bot computers")"
  exit 0
fi

echo "computers to remove ($SELECT):"
for name in $names; do echo "  $name  [$(docker inspect "$name" --format '{{.State.Status}}')]"; done
if [ "$YES" -ne 1 ]; then
  echo "dry run. Re-run with --yes to remove them. This interrupts any task running in them."
  exit 0
fi

for name in $names; do
  case "$name" in rakazo-bot-*) ;; *) echo "refusing to touch non-computer container: $name" >&2; exit 2 ;; esac
  if [ "$(docker inspect "$name" --format '{{.State.Running}}')" = "true" ]; then
    docker stop --time 30 "$name" >/dev/null
  fi
  docker rm "$name" >/dev/null   # no -v: named volumes are never removed
  echo "removed $name"
done
echo "Rakazo creates fresh computers on next use. Verify then with: bash check-computers.sh"
