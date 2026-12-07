# Dubwright

A Mac app for voicing characters with your own voice. You say a line the way it should sound, and Dubwright turns it into the character's voice: stress, intonation and emotion come from your recording, the timbre comes from the character.

Everything runs locally on Apple Silicon. Nothing is uploaded anywhere.

## Install

Requirements: macOS 14+, Apple Silicon, Xcode command line tools, about 12 GB of free disk space.

```bash
git clone https://github.com/donsamoylov/dubwright.git ~/озвучка/studio
```

```bash
~/озвучка/studio/make_app.sh
```

```bash
open ~/озвучка/studio/Dubwright.app
```

On first launch Dubwright downloads what it needs (Seed-VC code, two Python environments, voice models; about 10 GB from GitHub and Hugging Face) and shows only the download screen until everything is in place. Each model has its own license; the links are on that screen and in `setup/manifest.json`. An interrupted download continues on the next launch. **Dubwright → Models…** shows what is installed.

## Models folder

Models and Python environments live in `~/озвучка/models` (shared, outside the app bundle, so rebuilding the app does not download them again):

- `seed-vc/` — Seed-VC code and checkpoints (voice conversion, GPL-3.0, run as a separate process)
- `env-vc/`, `env-mlx/` — Python environments (made with `uv`, Python inside the same folder)
- `hf/` — Hugging Face cache: Qwen3-TTS VoiceDesign and VoxCPM2 (voice from a description)

**When Dubwright is deleted, this folder goes to the Trash.** The app installs a small LaunchAgent (`local.ozvuchka.dubwright.cleanup`) that watches the app bundle. When the bundle disappears, it waits two minutes, makes sure the app was not just rebuilt or moved (it also searches Spotlight for the bundle id outside the Trash), then moves `~/озвучка/models` to the Trash and removes itself. Your characters, recordings and takes in `~/озвучка/studio` are never touched.

## In the window

**Left: characters**, by project, in collapsible groups.
- **+ New Character** creates one from a voice sample (5–15 s, one voice), a text description, or both. With a description you get three variants to choose from.
- Right-click a project header for **New Group**; right-click a group to add a character, rename or delete it (characters stay). Drag characters between groups. Collapsed state is remembered.
- **Edit** replaces the sample, description or name; the character ID and takes stay.

**Right: three steps.**
1. **Your voice.** Record (⌘R) or use a file (drag it in). macOS asks for the microphone the first time.
2. **Takes.** **Generate Takes** (⌘↩) makes three takes in the character's voice. ⟳ redoes a take, the trash icon removes it, **Clear** moves all takes of the character to the Trash.
3. **Export.** Check takes and export them to `~/Downloads/Dubwright` as `<Character> <ID>.wav`.

## How the voice is made

1. The recording is prepared: high-pass at 70 Hz, silence trimmed, level normalized.
2. Seed-VC converts the voice. Pitch contour, stress and pauses come from your recording; the average pitch and range come from the character. The pitch track is smoothed first (median filter, octave-jump fix, gap fill), so a husky or creaky source voice does not turn into rasp in the character.
3. The result is matched to the character's sample in tone and loudness (about −16 dB).

Code: `engines/polish.py`, `engines/vc_worker.py`, `engines/mlx_worker.py`.

## Command line

Takes by ID, for scripts and assistants:

```bash
python3 -I ~/озвучка/studio/tools/studio.py show OBS-0012
```

```bash
python3 -I ~/озвучка/studio/tools/studio.py list -p observer -n 20
```

Models without the app (check / install):

```bash
~/озвучка/studio/setup/install.sh check
```

## Layout

- `app/` — SwiftUI app (SwiftPM); `make_app.sh` builds `Dubwright.app`.
- `engines/` — Python workers the app talks to over JSON lines.
- `setup/` — model manifest, frozen requirements, installer, cleanup agent script.
- `tools/` — command-line helpers.
- Personal data stays local and is not in git: `voices.json`, `groups.json`, `voices/`, `library/`, `recordings/`, `logs/`.

## Licenses

Dubwright's own code: private. Downloaded components keep their own licenses (for example Seed-VC is GPL-3.0, VoxCPM2 is Apache-2.0); each one's page is linked in `setup/manifest.json` and on the download screen.
