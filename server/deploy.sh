#!/usr/bin/env bash
# First installation on dedicated Ubuntu 24.04 x86-64. No SSH or firewall changes.
set -euo pipefail
cd "$(dirname "$0")"
[[ $EUID = 0 && $(uname -m) = x86_64 && $# = 1 ]] || { echo 'Usage: sudo bash server/deploy.sh PUBLIC_IPV4'; exit 2; }
ip=$1
python3 -c 'import ipaddress,sys; v=ipaddress.IPv4Address(sys.argv[1]);sys.exit(not v.is_global)' "$ip"
base=/opt/nova-auto
if [[ -e /etc/letsencrypt/live/nova-auto || -e /etc/cron.d/nova-auto-renew || -e $base || -e /etc/nova-auto || -e /var/lib/nova-auto || -e /etc/systemd/system/nova-auto.service ]] || id nova-auto &>/dev/null; then
  echo 'Existing Nova installation or service user. Stop and inspect before upgrading.'
  exit 2
fi
[[ -f ../Nova-Auto-Firmware/schema/state.json && -f package-lock.json ]]
if [[ -n $(ss -H -ltn 'sport = :80 or sport = :443 or sport = :8883') ]]; then
  echo 'Ports 80, 443 and 8883 must be available. No services were stopped.'
  exit 2
fi
if [[ ${NOVA_ACCEPT_LE_TOS:-} != yes ]]; then
  echo 'Read the Let’s Encrypt Subscriber Agreement. To continue after accepting the agreement, set NOVA_ACCEPT_LE_TOS=yes.'
  exit 2
fi
export DEBIAN_FRONTEND=noninteractive
apt-get update
apt-get install -y --no-install-recommends ca-certificates curl xz-utils python3-venv openssl cron
tmp=$(mktemp -d)
trap 'rm -f -- "$tmp/node.tar.xz"; rmdir -- "$tmp"' EXIT
curl -fsSLo "$tmp/node.tar.xz" https://nodejs.org/dist/v24.24.0/node-v24.24.0-linux-x64.tar.xz
echo "e18f625c59096773a08eabc889e41a9b44a265478ca3ad36441b66f8216dde17  $tmp/node.tar.xz" | sha256sum --check
python3 -m venv /opt/nova-auto-certbot
/opt/nova-auto-certbot/bin/pip install --disable-pip-version-check 'certbot>=5.4,<7'
/opt/nova-auto-certbot/bin/certbot certonly --standalone --non-interactive --cert-name nova-auto --agree-tos --register-unsafely-without-email --preferred-profile shortlived --ip-address "$ip"
useradd --system --user-group --home-dir /var/lib/nova-auto --shell /usr/sbin/nologin nova-auto
install -d -m 755 "$base"/{server,node,Nova-Auto-Firmware/schema}
tar -xJf "$tmp/node.tar.xz" --strip-components=1 -C "$base/node" --no-same-owner
install -m 644 ../Nova-Auto-Firmware/schema/state.json "$base/Nova-Auto-Firmware/schema/"
install -m 644 package*.json *.mjs "$base/server/"
export PATH="$base/node/bin:$PATH"
(cd "$base/server" && npm ci --omit=dev --no-fund --no-audit --ignore-scripts)
install -d -m 750 -g nova-auto /etc/nova-auto
install -d -m 700 -o nova-auto -g nova-auto /var/lib/nova-auto
if [[ -d ../releases ]]; then
 node check-releases.mjs ../releases
 install -d -m 750 -g nova-auto /var/lib/nova-auto/releases
 for board in ../releases/*; do
   target="/var/lib/nova-auto/releases/$(basename "$board")"
   install -d -m 750 -g nova-auto "$target"
   install -m 640 -g nova-auto "$board"/*.bin "$board"/manifest.json "$target/"
 done
fi
install -m 644 nova-auto.service /etc/systemd/system/nova-auto.service
install -m 755 refresh-cert.sh "$base/refresh-cert.sh"
RENEWED_LINEAGE=/etc/letsencrypt/live/nova-auto "$base/refresh-cert.sh"
printf '%s\n' '12 */6 * * * root /opt/nova-auto-certbot/bin/certbot renew --cert-name nova-auto --quiet --deploy-hook /opt/nova-auto/refresh-cert.sh' >/etc/cron.d/nova-auto-renew
systemctl enable --now cron.service
systemctl daemon-reload
systemctl enable --now nova-auto.service
curl -fsS --retry 4 --retry-connrefused --connect-to "$ip:443:127.0.0.1:443" "https://$ip/health"
openssl s_client -connect 127.0.0.1:8883 -verify_ip "$ip" -verify_return_error -brief </dev/null
