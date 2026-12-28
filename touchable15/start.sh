#!/usr/bin/env bash
# Touchable Android 15: SDK emulator (Play Store image) + Xvfb + x11vnc + noVNC + tunnels.
# Full device options via env: DEVICE_PROFILE, TZ_NAME, LOCALE.
set -euo pipefail

DEVICE_PROFILE="${DEVICE_PROFILE:-pixel_7_pro}"
TZ_NAME="${TZ_NAME:-Africa/Bujumbura}"
LOCALE="${LOCALE:-en-US}"
export ANDROID_HOME="$HOME/android-sdk"
export PATH="$ANDROID_HOME/cmdline-tools/latest/bin:$ANDROID_HOME/platform-tools:$ANDROID_HOME/emulator:$PATH"

echo "== enable KVM =="
echo 'KERNEL=="kvm", GROUP="kvm", MODE="0666", OPTIONS+="static_node=kvm"' | sudo tee /etc/udev/rules.d/99-kvm4all.rules >/dev/null
sudo udevadm control --reload-rules || true
sudo udevadm trigger --name-match=kvm || true
ls -l /dev/kvm; nproc; free -h

echo "== install Xvfb + VNC + noVNC =="
sudo apt-get update -qq
sudo DEBIAN_FRONTEND=noninteractive apt-get install -y -qq xvfb x11vnc novnc websockify > /tmp/apt.log 2>&1
tail -2 /tmp/apt.log

echo "== install Android SDK =="
mkdir -p "$ANDROID_HOME/cmdline-tools"
curl -fsSL -o /tmp/cmdtools.zip https://dl.google.com/android/repository/commandlinetools-linux-11076708_latest.zip
unzip -q /tmp/cmdtools.zip -d /tmp/cmdtools
mv /tmp/cmdtools/cmdline-tools "$ANDROID_HOME/cmdline-tools/latest"
yes | sdkmanager --licenses > /dev/null 2>&1 || true
sdkmanager "platform-tools" "emulator" "system-images;android-35;google_apis_playstore;x86_64" > /tmp/sdk.log 2>&1
tail -3 /tmp/sdk.log

echo "== create AVD ($DEVICE_PROFILE) =="
avdmanager list device -c | head -40
echo no | avdmanager create avd -n touch15 -k "system-images;android-35;google_apis_playstore;x86_64" -d "$DEVICE_PROFILE" --force || echo no | avdmanager create avd -n touch15 -k "system-images;android-35;google_apis_playstore;x86_64" -d pixel_7_pro --force
# More RAM / cores for less lag
CFG="$(find "$HOME/.android" -path "*touch15.avd/config.ini" 2>/dev/null | head -1)"
echo "AVD config: ${CFG:-not found}"
ls -la "$HOME/.android/avd/" 2>/dev/null || true
sed -i 's/^hw.ramSize=.*/hw.ramSize=6144/' "$CFG" || echo 'hw.ramSize=6144' >> "$CFG"
grep -q '^hw.cpu.ncore' "$CFG" && sed -i 's/^hw.cpu.ncore=.*/hw.cpu.ncore=4/' "$CFG" || echo 'hw.cpu.ncore=4' >> "$CFG"
grep -q '^disk.dataPartition.size' "$CFG" && sed -i 's/^disk.dataPartition.size=.*/disk.dataPartition.size=16G/' "$CFG" || echo 'disk.dataPartition.size=16G' >> "$CFG"

echo "== start Xvfb + emulator =="
Xvfb :99 -screen 0 1280x2400x24 > /tmp/xvfb.log 2>&1 &
export DISPLAY=:99
nohup emulator -avd touch15 -no-audio -no-boot-anim -gpu swiftshader_indirect -accel on -timezone "$TZ_NAME" > /tmp/emulator.log 2>&1 &

echo "== wait for boot =="
adb wait-for-device
for i in $(seq 1 90); do
  BOOT="$(adb shell getprop sys.boot_completed 2>/dev/null | tr -d '\r' || true)"
  echo "[$i] boot_completed=$BOOT"
  [ "$BOOT" = "1" ] && break
  sleep 10
done
[ "$(adb shell getprop sys.boot_completed | tr -d '\r')" = "1" ] || { echo "boot failed"; tail -50 /tmp/emulator.log; exit 1; }

echo "== apply device options: timezone=$TZ_NAME locale=$LOCALE =="
adb shell settings put global auto_time_zone 0 || true
adb shell settings put global time_zone "$TZ_NAME" || true
adb shell setprop persist.sys.timezone "$TZ_NAME" || true
adb shell cmd locale set-app-locales --user 0 --locales "$LOCALE" 2>/dev/null || true
adb shell setprop persist.sys.locale "$LOCALE" || true
adb shell getprop ro.build.version.release
adb shell pm list packages | grep -E 'com.android.vending|com.google.android.gms' || true

PASS="$(head -c 64 /dev/urandom | base64 | tr -dc 'A-Za-z0-9' | head -c 8)"
echo "== start VNC + noVNC =="
x11vnc -display :99 -forever -shared -passwd "$PASS" -rfbport 5900 -bg -o /tmp/x11vnc.log
websockify --web=/usr/share/novnc 6080 localhost:5900 > /tmp/websockify.log 2>&1 &
sleep 3
curl -fsS -o /dev/null -w 'novnc http %{http_code}\n' http://localhost:6080/vnc.html

echo "== tunnels =="
curl -fsSL -o /tmp/cloudflared https://github.com/cloudflare/cloudflared/releases/latest/download/cloudflared-linux-amd64
chmod +x /tmp/cloudflared
nohup /tmp/cloudflared tunnel --no-autoupdate --url http://localhost:6080 > /tmp/tunnel.log 2>&1 &
URL=""
for i in $(seq 1 30); do
  URL="$(grep -oE 'https://[a-z0-9-]+\.trycloudflare\.com' /tmp/tunnel.log | head -1 || true)"
  [ -n "$URL" ] && break; sleep 2
done
nohup ssh -o StrictHostKeyChecking=accept-new -o ServerAliveInterval=30 -R 80:localhost:6080 nokey@localhost.run > /tmp/tunnel2.log 2>&1 &
URL2=""
for i in $(seq 1 30); do
  URL2="$(grep -oE 'https://[a-z0-9.-]+\.lhr\.life' /tmp/tunnel2.log | head -1 || true)"
  [ -n "$URL2" ] && break; sleep 2
done
[ -n "$URL" ] || { echo "tunnel failed"; cat /tmp/tunnel.log; exit 1; }

cat > session.json <<EOF
{"url": "$URL/vnc.html?autoconnect=true", "url2": "$URL2/vnc.html?autoconnect=true", "password": "$PASS", "image": "sdk android-35 google_apis_playstore", "device": "$DEVICE_PROFILE", "android": "15", "timezone": "$TZ_NAME", "locale": "$LOCALE"}
EOF
echo "session.json written"
