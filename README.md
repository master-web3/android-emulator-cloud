# Android Emulator Cloud

Free Android emulator on GitHub Actions (public repo runner: 4 vCPU / 16 GB RAM, KVM).
Manual run: Actions -> Android Emulator -> Run workflow.
Each run boots the emulator headless, checks Android version, opens a web page,
takes a screenshot and uploads it as an artifact. Jobs last up to 6 hours max;
this proof run finishes in minutes. No live touch screen - control is via ADB/scripts.
