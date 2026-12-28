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
sudo DEBIAN_FRONTEND=noninteractive apt-get install -y -qq xvfb x11vnc novnc websockify libgl1 libegl1 libgles2 libpulse0 libnss3 libxcomposite1 libxcursor1 libxi6 libxtst6 libasound2t64 > /tmp/apt.log 2>&1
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
export ANDROID_AVD_HOME="$HOME/.android/avd"
mkdir -p "$ANDROID_AVD_HOME"
BASE="$DEVICE_PROFILE"; LCD_W=""; LCD_H=""; LCD_D=""; MAN=""; MODEL=""
case "$DEVICE_PROFILE" in
  samsung) BASE="pixel_7"; LCD_W=720; LCD_H=1560; LCD_D=280; MAN="samsung"; MODEL="SM-S921B" ;;
  oppo)    BASE="pixel_7"; LCD_W=720; LCD_H=1560; LCD_D=280; MAN="OPPO"; MODEL="CPH2625" ;;
  redmi)   BASE="pixel_7"; LCD_W=720; LCD_H=1560; LCD_D=280; MAN="Xiaomi"; MODEL="24094RAD4G" ;;
  huawei)  BASE="pixel_7"; LCD_W=720; LCD_H=1560; LCD_D=280; MAN="HUAWEI"; MODEL="BRA-AL00" ;;
esac
avdmanager create avd -n touch15 -k "system-images;android-35;google_apis_playstore;x86_64" -d "$BASE" --force < /dev/null
CFG="$ANDROID_AVD_HOME/touch15.avd/config.ini"
echo "AVD config: $CFG"; ls -la "$ANDROID_AVD_HOME/touch15.avd/" | head
setcfg() { grep -q "^$1=" "$CFG" && sed -i "s|^$1=.*|$1=$2|" "$CFG" || echo "$1=$2" >> "$CFG"; }
setcfg hw.ramSize 6144
setcfg hw.cpu.ncore 4
setcfg disk.dataPartition.size 16G
if [ -n "$LCD_W" ]; then
  setcfg hw.lcd.width "$LCD_W"; setcfg hw.lcd.height "$LCD_H"; setcfg hw.lcd.density "$LCD_D"
  setcfg hw.device.manufacturer "$MAN"; setcfg hw.device.name "$MODEL"
fi
grep -E 'hw.device|hw.lcd|hw.ramSize' "$CFG" || true

echo "== start Xvfb + emulator =="
Xvfb :99 -screen 0 720x1560x24 > /tmp/xvfb.log 2>&1 &
export DISPLAY=:99
nohup emulator -avd touch15 -no-audio -no-boot-anim -gpu swiftshader_indirect -accel on -timezone "$TZ_NAME" > /tmp/emulator.log 2>&1 &
EMU_PID=$!
sleep 25
echo "emulator pid $EMU_PID alive: $(kill -0 $EMU_PID 2>/dev/null && echo yes || echo NO)"
tail -30 /tmp/emulator.log || true
kill -0 $EMU_PID 2>/dev/null || { echo "emulator died"; exit 1; }

echo "== wait for boot =="
timeout 180 adb wait-for-device || { echo "adb timeout"; tail -50 /tmp/emulator.log; exit 1; }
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
cp -r /usr/share/novnc /tmp/novnc
python3 - <<'PYEOF'
import pathlib
f=pathlib.Path('/tmp/novnc/vnc.html'); h=f.read_text()
h=h.replace('</head>','<style>#noVNC_container{width:100vw!important;height:100dvh!important;overflow:auto!important}canvas{max-width:100vw!important;height:auto!important}</style></head>')
f.write_text(h)
PYEOF
websockify --web=/tmp/novnc 6080 localhost:5900 > /tmp/websockify.log 2>&1 &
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
nohup ssh -o StrictHostKeyChecking=accept-new -o ServerAliveInterval=30 -R 80:localhost:6080 serveo.net > /tmp/tunnel3.log 2>&1 &
URL3=""
for i in $(seq 1 30); do
  URL3="$(grep -oE 'https://[a-z0-9.-]+\.serveousercontent\.com' /tmp/tunnel3.log | head -1 || true)"
  [ -n "$URL3" ] && break; sleep 2
done
nohup ssh -o StrictHostKeyChecking=accept-new -o ServerAliveInterval=30 -p 443 -R0:localhost:6080 a.pinggy.io > /tmp/tunnel4.log 2>&1 &
URL4=""
for i in $(seq 1 30); do
  URL4="$(grep -oE 'https://[a-z0-9.-]+\.(pinggy\.link|a\.pinggy\.io|pinggy\.free)' /tmp/tunnel4.log | head -1 || true)"
  [ -n "$URL4" ] && break; sleep 2
done
cat /tmp/tunnel4.log | head -20
[ -n "$URL" ] || { echo "tunnel failed"; cat /tmp/tunnel.log; exit 1; }

cat > session.json <<EOF
{"url": "$URL/vnc.html?autoconnect=true", "url2": "$URL2/vnc.html?autoconnect=true", "url3": "$URL3/vnc.html?autoconnect=true", "url4": "$URL4/vnc.html?autoconnect=true", "password": "$PASS", "image": "sdk android-35 google_apis_playstore", "device": "$DEVICE_PROFILE", "android": "15", "timezone": "$TZ_NAME", "locale": "$LOCALE"}
EOF
echo "session.json written"
