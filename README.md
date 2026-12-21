# Dubwright

A Mac app for voicing characters. Say a line the way it should sound, or type it, and Dubwright turns it into the character's voice: from a recording, stress, intonation and emotion come from you; from text, Russian stress is placed automatically and you can fix any word.

Everything runs locally on Apple Silicon. Nothing is uploaded anywhere.

Website: [donsamoylov.github.io/dubwright](https://donsamoylov.github.io/dubwright/) (English) and [in Russian](https://donsamoylov.github.io/dubwright/ru/).

## Install

Requirements: macOS 14+, Apple Silicon, Xcode command line tools, about 18 GB of free disk space.

1. Download [Dubwright.zip](https://github.com/donsamoylov/dubwright/releases/latest/download/Dubwright.zip), open it and drag Dubwright to Applications.
2. Open it. If macOS says it can't verify the developer, click **Done**, then **System Settings ▸ Privacy & Security ▸ Open Anyway**. Or run once:

   ```bash
   xattr -dr com.apple.quarantine /Applications/Dubwright.app
   ```

The app keeps its scripts inside the bundle and copies them to `~/озвучка/studio` on first launch (and after each update).

Or build it yourself:

```bash
git clone https://github.com/donsamoylov/dubwright.git ~/озвучка/studio
```

```bash
~/озвучка/studio/make_app.sh && open ~/озвучка/studio/Dubwright.app
```

## Releases

`git tag v1.2.3 && git push origin v1.2.3` — GitHub Actions (`.github/workflows/release.yml`) builds the app and attaches `Dubwright.zip` to the release. With the `DEVELOPER_ID_CERT_P12`, `DEVELOPER_ID_CERT_PASSWORD`, `NOTARY_KEY_P8`, `NOTARY_KEY_ID` and `NOTARY_ISSUER_ID` secrets set, it is signed with Developer ID and notarized; without them, ad-hoc.

On first launch Dubwright downloads what it needs (Seed-VC code, three Python environments, voice models; about 15 GB from GitHub and Hugging Face) and shows only the download screen until everything is in place. Each model has its own license; the links are on that screen and in `setup/manifest.json`. An interrupted download continues on the next launch. **Dubwright → Models…** shows what is installed.

## Models folder

Models and Python environments live in `~/озвучка/models` (shared, outside the app bundle, so rebuilding the app does not download them again):

- `seed-vc/` — Seed-VC code and checkpoints (voice conversion, GPL-3.0, run as a separate process)
- `env-vc/`, `env-mlx/`, `env-f5/` — Python environments (made with `uv`, Python inside the same folder)
- `hf/` — Hugging Face cache: Qwen3-TTS VoiceDesign and VoxCPM2 (voice from a description, English text), Vocos vocoder
- `espeech_sft256k/` — ESpeech-TTS-1 (Russian text with stress marks, Apache-2.0)
- `ruaccent/` — RUAccent (automatic Russian stress, homographs, «ё»; Apache-2.0)

**When Dubwright is deleted, this folder goes to the Trash.** The app installs a small LaunchAgent (`local.ozvuchka.dubwright.cleanup`) that watches the app bundle. When the bundle disappears, it waits two minutes, makes sure the app was not just rebuilt or moved (it also searches Spotlight for the bundle id outside the Trash), then moves `~/озвучка/models` to the Trash and removes itself. Your characters, recordings and takes in `~/озвучка/studio` are never touched.

## In the window

**Left: characters**, by project, in collapsible groups.
- **+ New Character** creates one from a voice sample (5–15 s, one voice), a text description, or both. With a description you get three variants to choose from.
- Right-click a project header for **New Group**; right-click a group to add a character, rename or delete it (characters stay). Drag characters between groups. Collapsed state is remembered.
- **Edit** replaces the sample, description or name; the character ID and takes stay.

**Right: three steps.**
1. **Your line**, two tabs:
   - **Audio** — record (⌘R) or use a file (drag it in). macOS asks for the microphone the first time.
   - **Text** — pick the language and type the line. For Russian, every word gets its stress automatically (RUAccent, then the shared dictionary `~/озвучка/stress_dict.json`). Click any word to move its stress (the fix is remembered for all lines) or to **emphasize** it: emphasized words are shown in white and the model is asked to stress them (logical stress in the sentence). Emphasis works for English too. Russian is spoken by ESpeech, English by VoxCPM2, both cloning the character's sample. ESpeech needs the words of the sample: if they are missing, Dubwright reads them with on-device speech recognition, or you type them in **Edit**.
2. **Takes.** **Generate Take** (⌘↩) makes one take per click, with a percentage while it works. ⟳ redoes a take (same recording or text, new variant), the trash icon removes it, **Clear** moves all takes of the character to the Trash.
3. **Export.** Check takes and export them to `~/Downloads/Dubwright` as `<Character> <ID>.wav`.

## How the voice is made

1. The recording is prepared: high-pass at 70 Hz, silence trimmed, level normalized.
2. Seed-VC converts the voice. **Voice model** under the recording picks how: *Natural* (default; the pitch-conditioned model sets the intonation first, then the 22 kHz speech model gives a livelier timbre closer to the character, and pitch that still strays more than 3 semitones is pulled back; several times slower) or *Exact intonation* (the 44 kHz pitch-conditioned model: pitch contour, stress and pauses come from your recording, the average pitch and range from the character; a little flatter). For *Exact intonation* the pitch track is smoothed first (median filter, octave-jump fix, gap fill), so a husky or creaky source voice does not turn into rasp in the character.
3. The result is matched to the character's sample in tone and loudness (about −16 dB).

From text: the line is spoken by the character's clone (ESpeech for Russian with a «+» before each stressed vowel, VoxCPM2 for English) and leveled. The sound is not reworked afterwards: only level and soft edges. Emphasis is part of the prompt: ESpeech gets the word in capitals (same rhythm, brighter word); VoxCPM2 gets it in capitals plus a delivery note "stress the words …". An earlier version emphasized by reprocessing the take (stretch, pitch raise, a second Seed-VC pass); it made the timbre waver and squeak on high voices, so it was removed.

Code: `engines/polish.py`, `engines/vc_worker.py`, `engines/mlx_worker.py`, `engines/esp_worker.py`, `engines/accent_worker.py`.

## Command line

Takes by ID, for scripts and assistants:

```bash
python3 -I ~/озвучка/studio/tools/studio.py show ABC-0012
```

```bash
python3 -I ~/озвучка/studio/tools/studio.py list -p myproject -n 20
```

Models without the app (check / install):

```bash
~/озвучка/studio/setup/install.sh check
```

## Layout

- `app/` — SwiftUI app (SwiftPM); `make_app.sh` builds `Dubwright.app`.
- `engines/` — Python workers the app talks to over JSON lines.
- `setup/` — model manifest, frozen requirements, installer, cleanup agent script.
- `tools/` — command-line helpers; `tools/build_site.py` and `tools/og_image.py` build the website.
- `docs/` — the website (GitHub Pages): English at `/`, Russian at `/ru/`, with sitemap, robots.txt and structured data.
- Personal data stays local and is not in git: `voices.json`, `groups.json`, `voices/`, `library/`, `recordings/`, `logs/`.

## Licenses

Dubwright's own code: [MIT](LICENSE). Downloaded components keep their own licenses (for example Seed-VC is GPL-3.0; VoxCPM2, ESpeech-TTS-1 and RUAccent are Apache-2.0); each one's page is linked in `setup/manifest.json` and on the download screen.
