cat > /tmp/allow-updates.sh <<'SETUP'
#!/bin/bash
# Lets one PC send dashboard updates, and nothing else. Paste into: Proxmox web UI > your node > Shell.
# Safe to run again. To undo: delete the "dashboard-update" line from /root/.ssh/authorized_keys in the container.
set -euo pipefail

NAME="dashboard"
PC_KEY="YOUR_PUBLIC_KEY dashboard-update"
HOST_KEY="YOUR_CONTAINER_HOST_KEY"   # the identity the PC saw

say()  { printf '\n\033[1m==> %s\033[0m\n' "$*"; }
fail() { printf '\n\033[31mSTOPPED: %s\033[0m\n' "$*"; exit 1; }

say "Finding the dashboard container"
CTID=$(pct list | awk -v n="$NAME" 'NR>1 && $NF==n {print $1}')
[ -n "$CTID" ] || fail "No container called $NAME on this Proxmox node."
[ "$(wc -l <<<"$CTID")" = 1 ] || fail "More than one container is called $NAME: $(echo $CTID)."
[ "$(pct exec "$CTID" -- awk '{print $2}' /etc/ssh/ssh_host_ed25519_key.pub)" = "$HOST_KEY" ] \
  || fail "Container $CTID isn't the one the PC connected to, so nothing was changed."

say "Installing the updater in container $CTID"
WORK=$(mktemp -d)
cat > "$WORK/dashboard-update" <<'UPDATE'
#!/bin/bash
# The only thing the PC's key can run. Reads a tar.gz with index.html and server.py from stdin.
set -euo pipefail
APP=/opt/dashboard
URL=http://127.0.0.1:8765
BACKUPS=/var/backups/dashboard
FILES="index.html server.py"
stop() { echo "NOT UPDATED: $*"; exit 1; }

exec 9>/run/dashboard-update.lock
flock -n 9 || stop "another update is running."

NEW=$(mktemp -d)   # in /tmp, which is cleared on restart
head -c 5000000 | tar -xzf - -C "$NEW" --no-same-owner $FILES 2>/dev/null || stop "the files didn't arrive complete."
for f in $FILES; do
  # No links: they could point at private files on this machine.
  [ -f "$NEW/$f" ] && [ ! -L "$NEW/$f" ] && [ -s "$NEW/$f" ] || stop "$f is missing or empty."
done
tail -c 20 "$NEW/index.html" | grep '</html>' >/dev/null || stop "index.html is cut off."
python3 -I -c 'import ast, sys; ast.parse(open(sys.argv[1], encoding="utf-8").read())' "$NEW/server.py" 2>/dev/null || stop "server.py has a mistake in it."

OLD="$BACKUPS/$(date +%Y%m%d-%H%M%S)"
mkdir -p "$OLD"; chmod 700 "$BACKUPS"
for f in $FILES data; do cp -a "$APP/$f" "$OLD/"; done
# shortcut: old backups are never cleared, each is about 50 KB; add a limit if the 4 GB disk ever gets tight

put() { for f in $FILES; do install -m 644 "$1/$f" "$APP/$f"; done; systemctl restart dashboard; }
works() {
  for i in 1 2 3 4 5 6 7 8 9 10; do
    sleep 1
    curl -fsS -m 5 "$URL/" 2>/dev/null | cmp -s - "$1/index.html" && curl -fsS -m 5 -o /dev/null "$URL/api/data" 2>/dev/null && return 0
  done
  return 1
}

put "$NEW" || true
if works "$NEW"; then echo "UPDATED: the new version is running. Your tasks are unchanged."; exit 0; fi
put "$OLD" || true
works "$OLD" && stop "the new version didn't start, so the old one was put back."
stop "the new version didn't start, and the old one isn't answering either. Backup: $OLD"
UPDATE
pct push "$CTID" "$WORK/dashboard-update" /usr/local/sbin/dashboard-update --perms 755

say "Allowing this one key to run it, and nothing else"
pct exec "$CTID" -- bash -c '
set -e
mkdir -p /root/.ssh; chmod 700 /root/.ssh; touch /root/.ssh/authorized_keys; chmod 600 /root/.ssh/authorized_keys
[ -z "$(tail -c 1 /root/.ssh/authorized_keys)" ] || echo >> /root/.ssh/authorized_keys
sed -i "/ dashboard-update$/d" /root/.ssh/authorized_keys
echo "$1" >> /root/.ssh/authorized_keys' _ "restrict,command=\"/usr/local/sbin/dashboard-update\" $PC_KEY"

say "Done."
SETUP
bash /tmp/allow-updates.sh
