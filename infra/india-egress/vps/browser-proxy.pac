// Proxy auto-config for the Rakazo bot browser (SANDBOX_COMPUTER_BROWSER_PROXY_PAC_URL).
// These sites go through the Raspberry Pi's HTTP proxy, so they see an Indian address:
//   - every .in host
//   - LinkedIn (linkedin.com) and its CDN (licdn.com), so a page and its assets share one address
// Every other site connects directly from the VPS, as before.
//
// There is deliberately no "; DIRECT" fallback on the proxied branch. If the Pi or the
// proxy is down, these sites fail to load instead of silently leaking the Finnish address.
//
// Keep this list in step with pi/filter: the PAC decides routing, the filter enforces it.
function inDomain(host, domain) {
  return host === domain || dnsDomainIs(host, "." + domain);
}

function FindProxyForURL(url, host) {
  if (dnsDomainIs(host, ".in") ||
      inDomain(host, "linkedin.com") ||
      inDomain(host, "licdn.com")) {
    return "PROXY 100.86.68.44:3128";
  }
  return "DIRECT";
}
