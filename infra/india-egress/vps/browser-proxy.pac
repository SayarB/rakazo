// Proxy auto-config for the Rakazo bot browser (SANDBOX_COMPUTER_BROWSER_PROXY_PAC_URL).
// Indian sites go through the Raspberry Pi's HTTP proxy, so they see an Indian address.
// Every other site connects directly from the VPS, as before.
//
// There is deliberately no "; DIRECT" fallback on the proxied branch. If the Pi or the
// proxy is down, Indian sites fail to load instead of silently leaking the Finnish address.
function FindProxyForURL(url, host) {
  if (dnsDomainIs(host, ".in")) return "PROXY 100.86.68.44:3128";
  return "DIRECT";
}
