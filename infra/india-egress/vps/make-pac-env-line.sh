#!/usr/bin/env bash
# Prints the env line that points the supervisor at browser-proxy.pac.
# The PAC travels inline as a base64 data: URL (max 64 KiB), so no web server is needed.
set -Eeuo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
printf 'SANDBOX_COMPUTER_BROWSER_PROXY_PAC_URL=data:application/x-ns-proxy-autoconfig;base64,%s\n' \
  "$(base64 <"$here/browser-proxy.pac" | tr -d '\n')"
