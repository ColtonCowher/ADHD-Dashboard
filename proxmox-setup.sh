cat > /tmp/dashboard-setup.sh <<'SETUP'
#!/bin/bash
# Creates an LXC running the dashboard. Paste into: Proxmox web UI > your node > Shell.
set -euo pipefail

PC_IP="YOUR_PC_IP"   # your Windows PC; server.ps1 -Lan must be running on it during setup
NAME="dashboard"
BRIDGE="vmbr0"
PORT=8765
FILES="index.html server.py assets/fonts/newsreader-latin.woff2 assets/fonts/newsreader-latin-ext.woff2"

say()  { printf '\n\033[1m==> %s\033[0m\n' "$*"; }
fail() { printf '\n\033[31mSTOPPED: %s\033[0m\n' "$*"; exit 1; }

say "Copying the dashboard and your data from your PC ($PC_IP)"
WORK=$(mktemp -d)
for f in $FILES api/data; do
  mkdir -p "$WORK/$(dirname "$f")"
  curl -fsS --max-time 15 "http://$PC_IP:$PORT/$f" -o "$WORK/$f" || fail "Couldn't reach your PC. On the PC: close the Dashboard window, run server.ps1 with -Lan, and allow PowerShell through Windows Firewall (private networks). Also check PC_IP at the top of this script."
done
[ "$(head -c 4 "$WORK/api/data")" = "null" ] && rm "$WORK/api/data"   # nothing saved yet

say "Finding storage and the Debian 12 template"
TSTORE=$(pvesm status -content vztmpl | awk 'NR>1 && $3=="active" {print $1; exit}')
RSTORE=$(pvesm status -content rootdir | awk 'NR>1 && $3=="active" {print $1; exit}')
[ -n "$TSTORE" ] && [ -n "$RSTORE" ] || fail "Couldn't find active storage for templates and containers."
pveam update >/dev/null || true
TEMPLATE=$( (pveam available --section system | awk '{print $2}' | grep '^debian-12-standard' | sort -V | tail -1) || true)
[ -n "$TEMPLATE" ] || fail "Couldn't find the Debian 12 template."
pveam list "$TSTORE" | grep "$TEMPLATE" >/dev/null || pveam download "$TSTORE" "$TEMPLATE"

CTID=$(pvesh get /cluster/nextid)
say "Creating container $CTID ($NAME): 1 core, 512 MB RAM, 4 GB disk"
pct create "$CTID" "$TSTORE:vztmpl/$TEMPLATE" --hostname "$NAME" --cores 1 --memory 512 --swap 512 \
  --rootfs "$RSTORE:4" --net0 "name=eth0,bridge=$BRIDGE,ip=dhcp" \
  --unprivileged 1 --features nesting=1 --onboot 1 --start 1

say "Waiting for it to get an IP address"
IP=""
for i in $(seq 1 30); do
  IP=$(pct exec "$CTID" -- hostname -I 2>/dev/null | tr ' ' '\n' | grep -m1 -E '^[0-9]+(\.[0-9]+){3}$') || true   # IPv4 only
  [ -n "$IP" ] && break; sleep 2
done
[ -n "$IP" ] || fail "Container $CTID didn't get an IP address from your router."

say "Installing Python (takes a minute)"
ok=""
for i in 1 2 3; do
  pct exec "$CTID" -- bash -c "apt-get update -qq && DEBIAN_FRONTEND=noninteractive apt-get install -y -qq python3 curl >/dev/null" && ok=1 && break
  sleep 5
done
[ -n "$ok" ] || fail "Couldn't install Python in container $CTID (no internet inside it?)."

say "Installing the dashboard"
pct exec "$CTID" -- bash -c "useradd --system --home-dir /opt/dashboard --shell /usr/sbin/nologin dashboard && mkdir -p /opt/dashboard/assets/fonts /opt/dashboard/data"
for f in $FILES; do pct push "$CTID" "$WORK/$f" "/opt/dashboard/$f"; done
[ -f "$WORK/api/data" ] && pct push "$CTID" "$WORK/api/data" /opt/dashboard/data/dashboard.json
cat > "$WORK/dashboard.service" <<UNIT
[Unit]
Description=Dashboard
After=network-online.target
Wants=network-online.target

[Service]
User=dashboard
ExecStart=/usr/bin/python3 /opt/dashboard/server.py --port $PORT --data /opt/dashboard/data
Restart=always

[Install]
WantedBy=multi-user.target
UNIT
pct push "$CTID" "$WORK/dashboard.service" /etc/systemd/system/dashboard.service
pct exec "$CTID" -- bash -c "chown -R dashboard:dashboard /opt/dashboard && systemctl daemon-reload && systemctl enable --now dashboard"

say "Testing it"
sleep 3
pct exec "$CTID" -- bash -c '
set -e
B=http://127.0.0.1:'"$PORT"'
curl -fsS $B/ | grep "<title>Today</title>" >/dev/null
curl -fsS $B/assets/fonts/newsreader-latin.woff2 -o /dev/null
curl -fsS $B/api/data -o /dev/null
[ "$(curl -s -o /dev/null -w "%{http_code}" -X PUT --data "garbage" $B/api/data)" = 400 ]
[ "$(curl -s -o /dev/null -w "%{http_code}" -X PUT -H "X-Rev: 999999" --data "{\"tasks\":[],\"areas\":[],\"inbox\":[]}" $B/api/data)" = 409 ]
' || fail "The dashboard didn't pass its self-test. See why with: pct exec $CTID -- journalctl -u dashboard -n 50"

rm -rf "$WORK"
say "Done. Open http://$IP:$PORT on any device on your home network."
echo "Now close the Dashboard window on your PC, so everything saves to the server."
echo "Tip: in your router, reserve $IP for this container so the address never changes."
SETUP
bash /tmp/dashboard-setup.sh
