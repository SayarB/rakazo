#!/usr/bin/env bash
# VPS side. Keeps Rakazo bot computers off the tailnet, except for ONE flow: TCP to the
# Pi's India proxy.
#
# Why this exists. restrict-computer-egress.sh drops 100.64.0.0/10 (which includes every
# Tailscale address) in DOCKER-USER. But Tailscale's own ts-forward chain sits AHEAD of
# DOCKER-USER in FORWARD and accepts everything forwarded out of tailscale0, so that drop
# never sees tailnet-bound traffic. Without this script, a bot computer can reach every
# host the VPS can reach on the tailnet, restricted egress or not.
#
# These rules go in the raw table (before conntrack and the filter chains). Tailscale does
# not rewrite that table, so they survive tailscaled restarts. They match only the bot
# bridges (rakazo-c*, named by SANDBOX_COMPUTER_EGRESS=restricted), nothing else on the host.
#
#   sudo bash bot-tailnet-guard.sh --apply    # install (idempotent)
#   sudo bash bot-tailnet-guard.sh --remove
#   bash bot-tailnet-guard.sh --print
#   sudo bash bot-tailnet-guard.sh --status

set -Eeuo pipefail

IPT="${IPTABLES:-iptables}"
CHAIN="BOT_TAILNET_GUARD"
BRIDGES="rakazo-c+"
TAILNET="100.64.0.0/10"
PROXY_IP="${INDIA_PROXY_IP:-100.86.68.44}"
PROXY_PORT="${INDIA_PROXY_PORT:-3128}"

remove_jump() {
  while "$IPT" -t raw -C PREROUTING -i "$BRIDGES" -j "$CHAIN" 2>/dev/null; do
    "$IPT" -t raw -D PREROUTING -i "$BRIDGES" -j "$CHAIN"
  done
}

case "${1:---apply}" in
  --apply)
    "$IPT" -t raw -N "$CHAIN" 2>/dev/null || true
    "$IPT" -t raw -F "$CHAIN"
    "$IPT" -t raw -A "$CHAIN" -d "$PROXY_IP/32" -p tcp --dport "$PROXY_PORT" -j ACCEPT
    "$IPT" -t raw -A "$CHAIN" -d "$TAILNET" -j DROP
    remove_jump
    "$IPT" -t raw -I PREROUTING 1 -i "$BRIDGES" -j "$CHAIN"
    echo "bot-tailnet-guard applied: $BRIDGES may reach $PROXY_IP:$PROXY_PORT, no other tailnet address"
    ;;
  --remove)
    remove_jump
    "$IPT" -t raw -F "$CHAIN" 2>/dev/null || true
    "$IPT" -t raw -X "$CHAIN" 2>/dev/null || true
    echo "bot-tailnet-guard removed"
    ;;
  --print)
    echo "$IPT -t raw -N $CHAIN"
    echo "$IPT -t raw -A $CHAIN -d $PROXY_IP/32 -p tcp --dport $PROXY_PORT -j ACCEPT"
    echo "$IPT -t raw -A $CHAIN -d $TAILNET -j DROP"
    echo "$IPT -t raw -I PREROUTING 1 -i $BRIDGES -j $CHAIN"
    ;;
  --status)
    "$IPT" -t raw -S "$CHAIN"
    "$IPT" -t raw -S PREROUTING | grep -- "-j $CHAIN" || echo "jump to $CHAIN is NOT installed"
    ;;
  *)
    echo "usage: $0 [--apply|--remove|--print|--status]" >&2
    exit 2
    ;;
esac
