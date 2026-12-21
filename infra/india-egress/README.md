# India browser egress

Send the bot browser's traffic for Indian sites and LinkedIn out through a Raspberry Pi on an
Indian home connection, while everything else keeps leaving from the Helsinki VPS. Restricted
computer egress stays on, so bot computers cannot reach the host, the LAN or the tailnet.

This is infrastructure only. It adds no Rakazo code and runs the unmodified upstream
`v0.20.0` images. Everything is switched on with environment variables plus the files here.

```
bot computer (Chromium, --proxy-pac-url)
   |  *.in, linkedin.com, licdn.com -> PROXY 100.86.68.44:3128      everything else -> DIRECT
   v
rakazo-c* bridge on the VPS  --(raw table: only tcp/3128 to the Pi is allowed on the tailnet)-->
   tailscale0  -->  Pi tinyproxy (tailnet IP only, source = VPS only, allow-listed domains only, port 443 only)
                      |  uid 64128, iptables blocks private/loopback/tailnet destinations
                      v
                  Indian home internet (Excitel)
```

## Pieces

| File | Runs on | What it does |
| --- | --- | --- |
| `vps/browser-proxy.pac` | VPS (via env var) | Routes `*.in`, `linkedin.com` and `licdn.com` (LinkedIn's CDN) to the Pi proxy. No `DIRECT` fallback, so it fails closed. |
| `vps/make-pac-env-line.sh` | anywhere | Prints the `SANDBOX_COMPUTER_BROWSER_PROXY_PAC_URL=data:...` line. |
| `vps/bot-tailnet-guard.sh` + `.service` | VPS | Bot bridges may reach the Pi proxy port and nothing else on the tailnet. |
| `vps/check-computers.sh` | VPS | Read-only. Reports running bot computers on stale settings (no PAC, or not on a restricted bridge). |
| `vps/reprovision-computers.sh` | VPS | Stops stale computers so Rakazo recreates them with current settings. Dry run unless `--yes`. |
| `pi/tinyproxy.conf`, `pi/filter` | Pi | The proxy and its domain allow-list (must match the PAC). |
| `pi/Dockerfile`, `pi/compose.yaml` | Pi | Runs it as an unprivileged uid, read-only, no capabilities. |
| `pi/india-proxy-guard.sh` + `.service` | Pi | Stops the proxy's uid opening new connections to private, loopback or tailnet addresses. |

## Why there is a separate tailnet guard

`restrict-computer-egress.sh` drops `100.64.0.0/10` in `DOCKER-USER`, but Tailscale's
`ts-forward` chain runs before `DOCKER-USER` and accepts everything forwarded out of
`tailscale0`. On a host running Tailscale, restricted egress alone therefore does not stop
a bot computer from reaching tailnet hosts. Measured on 2026-12-21 from a throwaway
`rakazo-c*` bridge, before and after:

| Target | Before | After |
| --- | --- | --- |
| Pi proxy `:3128` | reachable | reachable (intended) |
| Pi SSH / Homepage / Portainer over the tailnet | reachable | blocked |
| VPS host `sshd` via the bridge gateway | reachable | blocked |
| Cloud metadata `169.254.169.254` | reachable | blocked |
| Public internet | reachable | reachable |

## Deploy

Deployment needs `SANDBOX_COMPUTER_EGRESS=restricted` so the supervisor refuses to start
computers if the host rules are missing.

**Pi** (`ssh sayar@raspberrypi`; nothing here touches NetworkManager, Tailscale settings or the drive):

```bash
sudo install -d /srv/india-proxy
sudo install -m 644 pi/Dockerfile pi/compose.yaml pi/tinyproxy.conf pi/filter /srv/india-proxy/
sudo install -m 755 pi/india-proxy-guard.sh /usr/local/sbin/india-proxy-guard
sudo install -m 644 pi/india-proxy-guard.service /etc/systemd/system/
sudo systemctl daemon-reload && sudo systemctl enable --now india-proxy-guard.service   # guard first
cd /srv/india-proxy && sudo docker compose up -d --build
```

**VPS** (production; the script is the one from the deployed tag):

```bash
bash restrict-computer-egress.sh --print          # review, changes nothing
sudo bash restrict-computer-egress.sh             # restricted egress, persists via systemd
sudo install -m 755 vps/bot-tailnet-guard.sh /usr/local/sbin/bot-tailnet-guard
sudo install -m 644 vps/bot-tailnet-guard.service /etc/systemd/system/
sudo systemctl daemon-reload && sudo systemctl enable --now bot-tailnet-guard.service
```

Then add `SANDBOX_COMPUTER_EGRESS=restricted` and the line from `vps/make-pac-env-line.sh` to
the Dokploy project's environment and redeploy. Computers that were already running keep their
old settings until stopped: see [apply setting changes to running computers](#apply-setting-changes-to-existing-computers).

## Verify

* Pi: `ss -ltn 'sport = :3128'` shows only `100.86.68.44:3128`.
* From the VPS: `curl -x http://100.86.68.44:3128 https://www.india.gov.in/ -I` returns 200;
  the same through the proxy for `https://example.com/` or an IP literal returns 403.
* Exit address: temporarily add `^ipinfo\.io$` to `pi/filter`, restart the proxy, and
  `curl -x ... https://ipinfo.io/json` from the VPS must say `"country": "IN"`. Remove the line again.
* Bot network: run the reachability table above from a throwaway network created with
  `docker network create -o com.docker.network.bridge.name=rakazo-ctest rakazo-ctest`.

## Apply setting changes to existing computers

Rakazo applies computer settings only when it **creates** a computer. On the next use of an
existing one it resumes it as it is, and replaces it only when a setting on a short check list
differs (image, DNS, mounts, locale, the browser proxy PAC and a few more). The memory, swap and
CPU limits are **not** on that list, so a stopped computer is restarted with the limits it was
created with. This has bitten twice:

- 2026-12-21: LinkedIn loaded from Finland in a computer started before the PAC and egress
  settings changed. It was also still on the old open network, so it could reach the tailnet.
- 2026-12-21: `RAKAZO_COMPUTER_MEMORY` was raised from `1g` to `2g` and redeployed, but the
  existing computer was restarted with its old 1 GiB limit and the browser tab kept crashing
  ("Aw, Snap", error code 9, a kernel OOM kill inside the container).

After **any** change to `RAKAZO_COMPUTER_MEMORY`, `_SWAP` or `_CPUS`, `SANDBOX_COMPUTER_EGRESS` or
`SANDBOX_COMPUTER_BROWSER_PROXY_PAC_URL`, after editing the PAC, and after every Rakazo upgrade:

```bash
sudo bash /usr/local/sbin/rakazo-india-egress/check-computers.sh          # read-only report
sudo bash /usr/local/sbin/rakazo-india-egress/reprovision-computers.sh    # dry run
sudo bash /usr/local/sbin/rakazo-india-egress/reprovision-computers.sh --yes
```

`check-computers.sh` looks at running **and stopped** computers and flags a wrong PAC, a network
that is not a restricted `rakazo-c*` bridge (running ones only: a stopped computer has no
network) and a memory or memory+swap limit that differs from the supervisor's settings.

`reprovision-computers.sh` stops the stale computers gracefully and **removes** them (`docker rm`,
never `-v`). Removing is what makes Rakazo build a new one with the current settings. It only
touches containers named `rakazo-bot-*` and never the supervisor, the database, any volume or the
per-bot networks; the home and saved browser profiles (logins, cookies) live in the `appdata`
volume and are reused. It cuts off whatever the bot is doing in a running computer and closes its
open tabs. Run `check-computers.sh` again once the bot has used its computer: it must say
`stale: 0`. Install both scripts with
`sudo install -d /usr/local/sbin/rakazo-india-egress && sudo install -m 755 vps/check-computers.sh vps/reprovision-computers.sh /usr/local/sbin/rakazo-india-egress/`.

## Add a domain

Two edits, because the PAC decides routing and the Pi filter enforces it. They must list the
same domains. A site that is in the PAC but not in the filter gets a 403 from the proxy.

1. `vps/browser-proxy.pac`: add `|| inDomain(host, "example.com")` to the condition (that
   matches the bare domain and all subdomains; use `dnsDomainIs` for a TLD such as `.in`).
   Regenerate the env line with `make-pac-env-line.sh`, replace the
   `SANDBOX_COMPUTER_BROWSER_PROXY_PAC_URL` line in Dokploy, redeploy, then
   [apply it to running computers](#apply-setting-changes-to-existing-computers).
2. `pi/filter`: add an anchored pattern such as `(^|\.)example\.com$`, copy it to
   `/srv/india-proxy/filter` and run `sudo docker compose restart tinyproxy` there.

Sites usually load assets from a second domain (LinkedIn uses `licdn.com`). Route that too, or
a page loads from India while its scripts and images come from Finland.

## Roll back

```bash
# VPS: remove the env lines in Dokploy and redeploy (browser goes direct again), then optionally
sudo systemctl disable --now bot-tailnet-guard.service   # also removes its rules
sudo bash /usr/local/sbin/rakazo-computer-egress --remove  # only if you want egress open again
# Pi
cd /srv/india-proxy && sudo docker compose down
sudo systemctl disable --now india-proxy-guard.service
```

## Limits and notes

* The PAC is deployment-wide and per domain. It cannot be switched per bot or per task.
* It covers the bot's browser only. Programs the bot runs in its terminal (`curl`, `git`) still use the Finnish address.
* If the Pi or proxy is down, `*.in` sites fail to load. That is deliberate.
* The proxy is on a Wi-Fi-only Pi that also serves media. Expect browsing speeds, not bulk downloads.
* Some sites block automated traffic whatever the address (IRCTC fails the same way directly from the Pi). Logging in to LinkedIn from a new address can trigger its own verification, and automated use can breach its terms of service.
* Recommended, not applied here: a Tailscale ACL that lets only `vps-personal` reach `raspberrypi:3128`.
  The proxy already enforces the source address itself.
* After anything that re-runs `restrict-computer-egress.sh` or reinstalls Docker, check
  `bot-tailnet-guard --status` shows the jump rule.
* The Pi image is built from `alpine:3.22`, a floating tag. Rebuild with `docker compose build --pull` to pick up updates.
