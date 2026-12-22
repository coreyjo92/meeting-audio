# Kingdom Hall Audio

Local meeting audio for congregation members on the Kingdom Hall network. The Windows panel streams a mixer input to the Meeting Audio web player on phones. Optional features include captions, Spanish translation, Zoom desktop audio and HTTPS.

Independent project. No official affiliation or endorsement is implied.

## Install on Windows

1. Download the setup EXE from [Releases](https://github.com/coreyjo92/kingdom-hall-audio/releases). Close any previous panel. Run setup under the same Windows account to keep your configuration.
2. Follow the setup wizard. Select the mixer input, check the level and choose the network reachable from the phones.
3. Choose Basic for unencrypted HTTP on a trusted network, or Advanced for HTTPS with your own domain. Use the in-app token guide for Cloudflare.
4. Share the listening QR code. Verify playback on a phone before the meeting.

Anyone able to reach the local listener can hear a live broadcast. Do not forward ports to the internet. Only share audio you have permission to share. The PC test can include notifications and private audio. Automatic captions may contain errors.

See the [operator guide](src/KingdomHallAudio/READ-ME.txt) and [HTTPS setup](src/KingdomHallAudio/PWA-SETUP.txt). Never upload an installed app directory, tokens, keys, logs or meeting content.

## Updates

Open Settings > Updates while stopped. Stable is the default. Startup checks and beta releases are optional. The app queries public GitHub releases without a token and compares the installer with the SHA-256 digest reported by GitHub. This checks download integrity. The installer has no independent publisher signature. Only install releases from a trusted account. Setup asks again before copying files.

## Build and test

Use Linux x86-64 with GCC, GNU binutils with i386pep support, Python 3 with Pillow, and Node.js 24. Build from a clean checkout.

```sh
node tests/updates.cjs
cd build
python3 build.py
objcopy -j .rdata assets.o payload.o
gcc -fshort-wchar -Wl,-z,noexecstack -o test test.c main.o payload.o
for mode in 0 1 2 3 4; do ./test "$mode" || exit 1; done
```

The installer appears at the repository root. Test on Windows before deploying. Release tags use vMAJOR.MINOR.PATCH. Attach Kingdom-Hall-Audio-Setup-MAJOR.MINOR.PATCH.exe and use the GitHub prerelease flag for betas. Use an increasing unique version for every build, including betas. The updater inspects the 100 most recent releases.
