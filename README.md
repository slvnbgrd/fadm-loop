![FADM Loop](icon-src/fadm-loop-banner.png)

*Get samples guaranteed to bring surprise, annoyance, disappointment and occasionally astonishment.*

FADM Loop turns live web radios, local audio files or microphone recordings into slowed-down beat loops (WAV, 44.1 kHz, 16-bit) on Android.

I wrote the original bash script (`original-script/fadm.sh`); the Android version is 100% AI-generated.

## Install

Download the signed APK from [Releases](https://github.com/slvnbgrd/fadm-loop/releases) and verify its checksum against `SHA256SUMS`.

## Build from source

- Native libraries (FFmpeg, Rubber Band, aubio): see `native/build-native.sh` (upstream sources in `native/src/`).
- Flutter app: `cd app && flutter build apk --release`, then align and sign with `./sign-apk.sh`.

## Rights and disclaimer

- **Sample rights:** if you use any generated sample in a release or public work, you are responsible for clearing the rights with the original artist(s) and rights holders. FADM Loop lets you save the original recording alongside the loops so you can identify the source.
- **No affiliation:** FADM Loop is not affiliated with any artists, record labels or radio stations.

## License

Licensed under the **GNU General Public License v3.0 or later** (`GPL-3.0-or-later`). See [LICENSE](LICENSE).
Bundled native libraries (FFmpeg, Rubber Band, aubio) are distributed with their corresponding source code under `native/src/`.
