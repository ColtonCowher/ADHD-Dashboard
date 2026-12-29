cat > /tmp/harden-dashboard.sh <<'SETUP'
#!/bin/bash
# Locks down the dashboard container. Paste into: Proxmox web UI > your node > Shell. Safe to run again.
set -euo pipefail
NAME="dashboard"
say()  { printf '\n\033[1m==> %s\033[0m\n' "$*"; }
fail() { printf '\n\033[31mSTOPPED: %s\033[0m\n' "$*"; exit 1; }

CTID=$(pct list | awk -v n="$NAME" 'NR>1 && $NF==n {print $1}')
[ -n "$CTID" ] && [ "$(wc -l <<<"$CTID")" = 1 ] || fail "Expected exactly one container called $NAME."
WORK=$(mktemp -d)

say "Limiting what the dashboard program can touch (container $CTID)"
cat > "$WORK/unit" <<'UNIT'
[Service]
NoNewPrivileges=yes
CapabilityBoundingSet=
ProtectSystem=strict
ProtectHome=yes
PrivateTmp=yes
ReadWritePaths=/opt/dashboard/data
UNIT
pct exec "$CTID" -- mkdir -p /etc/systemd/system/dashboard.service.d
pct push "$CTID" "$WORK/unit" /etc/systemd/system/dashboard.service.d/harden.conf
pct exec "$CTID" -- bash -c '
chown root:root /opt/dashboard && chown -R root:root /opt/dashboard/assets /opt/dashboard/index.html /opt/dashboard/server.py
systemctl daemon-reload; systemctl restart dashboard; sleep 3
curl -fsS -m 5 -o /dev/null http://127.0.0.1:8765/api/data && exit 0
mv /etc/systemd/system/dashboard.service.d/harden.conf /root/harden.conf.off
systemctl daemon-reload; systemctl restart dashboard; exit 1' \
  || fail "The dashboard didn't start with the limits on, so they were taken off again."

say "Turning off password logins; only the update key is accepted"
cat > "$WORK/ssh" <<'SSH'
PasswordAuthentication no
KbdInteractiveAuthentication no
PermitRootLogin forced-commands-only
SSH
pct push "$CTID" "$WORK/ssh" /etc/ssh/sshd_config.d/00-dashboard.conf
pct exec "$CTID" -- bash -c 'mkdir -p /run/sshd; sshd -t && systemctl try-reload-or-restart ssh || { mv /etc/ssh/sshd_config.d/00-dashboard.conf /root/ssh.conf.off; exit 1; }' || fail "The SSH settings weren't accepted."

say "Turning on automatic security updates (takes a minute)"
pct exec "$CTID" -- bash -c '
apt-get update -qq && DEBIAN_FRONTEND=noninteractive apt-get install -y -qq unattended-upgrades >/dev/null
printf "APT::Periodic::Update-Package-Lists \"1\";\nAPT::Periodic::Unattended-Upgrade \"1\";\n" > /etc/apt/apt.conf.d/20auto-upgrades
unattended-upgrade' || fail "Couldn't set up automatic updates. The other two steps are done."

say "Done."
SETUP
bash /tmp/harden-dashboard.sh
