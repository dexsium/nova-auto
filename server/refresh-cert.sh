#!/bin/bash
set -euo pipefail
[[ "$RENEWED_LINEAGE" = /etc/letsencrypt/live/nova-auto ]]
for file in fullchain.pem privkey.pem; do
 install -g nova-auto -m 640 "$RENEWED_LINEAGE/$file" "/etc/nova-auto/$file.new"
 mv -f "/etc/nova-auto/$file.new" "/etc/nova-auto/$file"
done
if systemctl is-active --quiet nova-auto.service; then
 systemctl reload nova-auto.service
fi
