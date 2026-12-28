# Touchable cloud Android

Play Store Android 14 emulator you can touch from a phone browser.

- Image: `budtmo/docker-android:emulator_playstore_14.0` (noVNC built in)
- Host: GitHub Actions runner (KVM), session kept alive ~55 minutes per run
- Access: Cloudflare quick tunnel URL + generated VNC password, delivered via the
  `touchable-session` workflow artifact (`session.json`), never printed in logs
- Start: run the **Touchable Android** workflow (`workflow_dispatch`), download the
  artifact while the job is in the keep-alive step, open the URL, enter password
- Each run is a fresh device: sign-ins and installed apps do not persist
- x86_64 emulator: ARM-only apps may refuse to install
