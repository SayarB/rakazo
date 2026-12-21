FROM alpine:3.22
RUN apk add --no-cache tinyproxy
# 64128 is an unused uid on the Pi. india-proxy-guard.sh matches this uid in iptables.
USER 64128:64128
ENTRYPOINT ["tinyproxy", "-d", "-c", "/etc/tinyproxy/tinyproxy.conf"]
