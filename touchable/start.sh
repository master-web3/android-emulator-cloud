#!/usr/bin/env bash
# Touchable cloud Android: docker-android (Play Store image) + noVNC + Cloudflare quick tunnel.
# Writes session.json (url + vnc password) for upload as a workflow artifact.
set -euo pipefail

IMAGE="budtmo/docker-android:emulator_playstore_14.0"
NAME="android-touch"

echo "== enable KVM =="
echo 'KERNEL=="kvm", GROUP="kvm", MODE="0666", OPTIONS+="static_node=kvm"' | sudo tee /etc/udev/rules.d/99-kvm4all.rules >/dev/null
sudo udevadm control --reload-rules || true
sudo udevadm trigger --name-match=kvm || true
ls -l /dev/kvm
nproc; free -h; df -h / | tail -1

# VNC passwords are effectively 8 characters.
PASS="$(head -c 64 /dev/urandom | base64 | tr -dc 'A-Za-z0-9' | head -c 8)"
echo "vnc password generated (not printed)"

echo "== pull image =="
docker pull "$IMAGE"

echo "== start container =="
docker rm -f "$NAME" >/dev/null 2>&1 || true
docker run -d \
  -p 6080:6080 \
  -e EMULATOR_DEVICE="Nexus 5" \
  -e WEB_VNC=true \
  -e VNC_PASSWORD="$PASS" \
  --device /dev/kvm \
  --name "$NAME" \
  "$IMAGE"

echo "== wait for emulator ready =="
STATUS=""
for i in $(seq 1 90); do
  STATUS="$(docker exec "$NAME" cat device_status 2>/dev/null || echo unknown)"
  echo "[$i] device_status=$STATUS"
  if echo "$STATUS" | grep -qi '^ready'; then break; fi
  if ! docker ps --format '{{.Names}}' | grep -qx "$NAME"; then
    echo "container exited"; docker logs --tail 100 "$NAME" || true; exit 1
  fi
  sleep 10
done
echo "$STATUS" | grep -qi '^ready' || { echo "emulator not ready in time"; docker logs --tail 100 "$NAME" || true; exit 1; }

echo "== verify Play Store present =="
docker exec "$NAME" adb shell pm list packages | grep -E 'com.android.vending|com.google.android.gms' || true
docker exec "$NAME" adb shell getprop ro.build.version.release || true

echo "== check noVNC locally =="
curl -fsS -o /dev/null -w 'novnc http %{http_code}\n' http://localhost:6080/

echo "== start Cloudflare quick tunnel =="
curl -fsSL -o /tmp/cloudflared https://github.com/cloudflare/cloudflared/releases/latest/download/cloudflared-linux-amd64
chmod +x /tmp/cloudflared
nohup /tmp/cloudflared tunnel --no-autoupdate --url http://localhost:6080 > /tmp/tunnel.log 2>&1 &
URL=""
for i in $(seq 1 30); do
  URL="$(grep -oE 'https://[a-z0-9-]+\.trycloudflare\.com' /tmp/tunnel.log | head -1 || true)"
  [ -n "$URL" ] && break
  sleep 2
done
[ -n "$URL" ] || { echo "tunnel url not found"; cat /tmp/tunnel.log; exit 1; }
echo "tunnel up"

echo "== start backup tunnel (localhost.run) =="
nohup ssh -o StrictHostKeyChecking=accept-new -o ServerAliveInterval=30 -o ExitOnForwardFailure=yes -R 80:localhost:6080 nokey@localhost.run > /tmp/tunnel2.log 2>&1 &
URL2=""
for i in $(seq 1 30); do
  URL2="$(grep -oE 'https://[a-z0-9.-]+\.lhr\.life' /tmp/tunnel2.log | head -1 || true)"
  [ -n "$URL2" ] && break
  sleep 2
done
echo "backup tunnel: ${URL2:-none}"

# Session file is uploaded as a private workflow artifact; the password is never printed to logs.
cat > session.json <<EOF
{"url": "$URL/?autoconnect=true&resize=scale", "url2": "$URL2/?autoconnect=true&resize=scale", "password": "$PASS", "image": "$IMAGE", "device": "Nexus 5", "android": "14"}
EOF
echo "session.json written"
