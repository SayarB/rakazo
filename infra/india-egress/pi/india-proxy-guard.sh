#!/usr/bin/env bash
# Pi side. Stops the india-proxy container's uid from opening NEW connections to
# private, loopback, link-local and tailnet addresses. Without this, a page that resolves
# to 192.168.1.1 (or any tailnet host) could use the proxy to reach the Pi's LAN.
#
# Allowed for that uid: replies on connections that already exist (the VPS talking to the
# proxy), DNS on port 53, and anything on the public internet. Everything else private is
# rejected.
#
#   sudo bash india-proxy-guard.sh --apply    # install the rules (idempotent)
#   sudo bash india-proxy-guard.sh --remove   # remove them
#   bash india-proxy-guard.sh --print         # show them, change nothing
#   sudo bash india-proxy-guard.sh --status

set -Eeuo pipefail

PROXY_UID="${INDIA_PROXY_UID:-64128}"
CHAIN="INDIA_PROXY_GUARD"
IPT="${IPTABLES:-iptables}"
IPT6="${IP6TABLES:-ip6tables}"

V4_BLOCK=(0.0.0.0/8 10.0.0.0/8 100.64.0.0/10 127.0.0.0/8 169.254.0.0/16 172.16.0.0/12
  192.0.0.0/24 192.168.0.0/16 198.18.0.0/15 224.0.0.0/4 240.0.0.0/4)
V6_BLOCK=(::1/128 fc00::/7 fe80::/10 ff00::/8)

# Prints one iptables rule spec per line: the allow rules, then one REJECT per CIDR given.
chain_rules() {
  local c
  echo "-m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT"
  echo "-p udp --dport 53 -j ACCEPT"
  echo "-p tcp --dport 53 -j ACCEPT"
  for c in "$@"; do echo "-d $c -j REJECT"; done
}

# $1 = iptables command, then the CIDRs to reject.
apply_family() {
  local cmd="$1" line rejects=0
  shift
  local -a args
  command -v "$cmd" >/dev/null 2>&1 || { echo "$cmd not found" >&2; return 1; }
  # Never install a guard that blocks nothing.
  [ "$#" -gt 0 ] || { echo "empty block list" >&2; return 1; }
  "$cmd" -N "$CHAIN" 2>/dev/null || true
  "$cmd" -F "$CHAIN"
  while IFS= read -r line; do
    read -ra args <<<"$line"
    "$cmd" -A "$CHAIN" "${args[@]}"
    case "$line" in *REJECT) rejects=$((rejects + 1)) ;; esac
  done < <(chain_rules "$@")
  [ "$rejects" -eq "$#" ] || { echo "rule count mismatch" >&2; return 1; }
  "$cmd" -C OUTPUT -m owner --uid-owner "$PROXY_UID" -j "$CHAIN" 2>/dev/null ||
    "$cmd" -I OUTPUT 1 -m owner --uid-owner "$PROXY_UID" -j "$CHAIN"
}

remove_family() {
  local cmd="$1"
  command -v "$cmd" >/dev/null 2>&1 || return 0
  while "$cmd" -C OUTPUT -m owner --uid-owner "$PROXY_UID" -j "$CHAIN" 2>/dev/null; do
    "$cmd" -D OUTPUT -m owner --uid-owner "$PROXY_UID" -j "$CHAIN"
  done
  "$cmd" -F "$CHAIN" 2>/dev/null || true
  "$cmd" -X "$CHAIN" 2>/dev/null || true
}

# $1 = iptables command, then the CIDRs to reject.
print_family() {
  local cmd="$1" line
  shift
  echo "$cmd -N $CHAIN"
  while IFS= read -r line; do echo "$cmd -A $CHAIN $line"; done < <(chain_rules "$@")
  echo "$cmd -I OUTPUT 1 -m owner --uid-owner $PROXY_UID -j $CHAIN"
}

case "${1:---apply}" in
  --apply)
    apply_family "$IPT" "${V4_BLOCK[@]}"
    apply_family "$IPT6" "${V6_BLOCK[@]}"
    echo "india-proxy-guard applied for uid $PROXY_UID"
    ;;
  --remove)
    remove_family "$IPT"
    remove_family "$IPT6"
    echo "india-proxy-guard removed"
    ;;
  --print)
    print_family "$IPT" "${V4_BLOCK[@]}"
    print_family "$IPT6" "${V6_BLOCK[@]}"
    ;;
  --status)
    "$IPT" -S "$CHAIN"
    "$IPT6" -S "$CHAIN"
    ;;
  *)
    echo "usage: $0 [--apply|--remove|--print|--status]" >&2
    exit 2
    ;;
esac
