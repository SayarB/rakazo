#!/usr/bin/env bash
# VPS side. Stops bot computers that are running on stale settings (see check-computers.sh) so
# that Rakazo recreates them with the current PAC and egress settings the next time they are used.
#
# What this does NOT touch: any container whose name does not start with "rakazo-bot-", the
# supervisor, the database, or any volume. The computer's home and saved browser profiles are
# kept by Rakazo and are reused on the next start.
#
# What it DOES do: interrupts whatever the bot is doing in that computer right now. Run it when
# nobody is mid-task, or accept that the task is cut off.
#
#   bash reprovision-computers.sh              # dry run: list what would be stopped
#   bash reprovision-computers.sh --yes        # stop the stale computers (graceful, 30 s)
#   bash reprovision-computers.sh --all --yes  # stop EVERY running bot computer
#
# Run as root on the Docker host, after any change to SANDBOX_COMPUTER_EGRESS or
# SANDBOX_COMPUTER_BROWSER_PROXY_PAC_URL, and after upgrading Rakazo.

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
  names="$(docker ps --filter name=rakazo-bot- --format '{{.Names}}')"
else
  names="$(bash "$here/check-computers.sh" --stale-names)"
fi

if [ -z "$names" ]; then
  echo "nothing to do: no $([ "$SELECT" = "--all" ] && echo running || echo stale) bot computers"
  exit 0
fi

echo "computers to stop ($SELECT):"
printf '  %s\n' $names
if [ "$YES" -ne 1 ]; then
  echo "dry run. Re-run with --yes to stop them. This interrupts any task running in them."
  exit 0
fi

for name in $names; do
  case "$name" in rakazo-bot-*) ;; *) echo "refusing to stop non-computer container: $name" >&2; exit 2 ;; esac
  docker stop --time 30 "$name" >/dev/null
  echo "stopped $name (exit $(docker inspect "$name" --format '{{.State.ExitCode}}'))"
done
echo "Rakazo recreates them with the current settings on next use. Verify with: bash check-computers.sh"
