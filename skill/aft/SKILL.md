---
name: aft
description: >
  Play the audio of any media into a virtual microphone on Linux PipeWire/PulseAudio with the
  aft CLI: local files, direct stream URLs, web pages via yt-dlp, stdin, or any ffmpeg input
  become "AFT Microphone" (aft_mic) for browsers/WebRTC, Discord, Zoom, OBS, Meet/Teams,
  speech-to-text tools such as Whisper, and voice assistants. Use when the user wants to route
  media audio into a microphone, toggle or restore the virtual mic, inspect aft status/devices,
  extract an audio track, bind a hotkey, or repair stale aft state. Triggers: aft, Allience
  Frontier Transcription, virtual microphone, virtual mic, AFT Microphone, aft_mic, play audio
  into microphone, PipeWire/PulseAudio virtual source.
license: MIT
compatibility: Linux with PipeWire (pipewire-pulse) or PulseAudio; requires bash, pactl, ffmpeg, flock (plus ffprobe for extract); optional yt-dlp and notify-send.
metadata:
  version: 1.0.0
  repository: https://github.com/VeigaPunk/allience-frontier-transcription
  keywords: linux, audio, virtual-microphone, pipewire, pulseaudio, ffmpeg, pactl, transcription, yt-dlp, microphone, media
---

# AFT — Allience Frontier Transcription

`aft` (v0.2.0) is a small Bash CLI that plays any media in real time into a virtual microphone
(`aft_mic`, displayed as **AFT Microphone**) through a null sink plus a remap source. Running
capture streams are moved to it and restored when media ends or `aft stop` runs.

## When to use

- A tool only accepts live microphone input but the source is a file, stream, page, or pipe
  (web STT, Discord/Zoom/OBS, browser WebRTC, voice-assistant tests, call demos).
- The user wants to start/stop/toggle a virtual mic, inspect `aft status` or `aft devices`,
  extract an audio track with `aft extract`, or repair stale AFT state.
- Skip AFT when transcribing a file offline (feed the file directly to the STT tool) or on
  macOS/Windows (AFT is Linux-only; use BlackHole or VB-Audio Virtual Cable there).

## Preflight and install

```bash
# Read-only checks; always run these before acting
command -v aft || ls -l ~/.local/bin/aft
aft --version                 # -> aft 0.2.0
command -v bash pactl ffmpeg ffprobe flock yt-dlp notify-send
pactl info >/dev/null         # confirms PulseAudio or PipeWire pipewire-pulse is reachable
aft status; echo $?           # 0=active, 3=inactive/stale, 5=pactl missing, 7=no server
```

Required: `bash`, `pactl`, `ffmpeg`, `flock` (`util-linux`); `ffprobe` is required for
`aft extract`. Optional: `yt-dlp` (web pages), `notify-send` (desktop notifications).
Install missing tools for the host distro:

```bash
# Arch
sudo pacman -S --needed --noconfirm libpulse ffmpeg util-linux
# Debian/Ubuntu
sudo apt install pulseaudio-utils ffmpeg util-linux
# Fedora
sudo dnf install pulseaudio-utils ffmpeg util-linux
# Optional extras
sudo pacman -S --needed --noconfirm yt-dlp libnotify
```

If `aft` is missing, install from the repo (installer never edits keybindings or desktop config):

```bash
git clone https://github.com/VeigaPunk/allience-frontier-transcription
cd allience-frontier-transcription
./install.sh                       # installs ~/.local/bin/aft
# PREFIX=/usr/local ./install.sh   # system-wide -> /usr/local/bin/aft
# ./install.sh --check             # 0 = installed copy is current, 1 = missing, outdated or foreign
# ./install.sh --dry-run           # shows what would happen (also with --uninstall)
# ./install.sh --uninstall         # removes the binary, keeps config
```

The installer refuses (exit 1) to replace or remove a file at that path that is not `aft`.
The repo checkout also works directly as `./bin/aft ...` without installing.

## Commands

```text
aft start <media> [--loop] [--no-move] [--monitor] [--from T] [--volume V] [--speed N]
aft stop
aft toggle [<media>] [same options]
aft pause [--toggle]
aft resume
aft doctor [--json]
aft status [--json]
aft extract <media> [out]
aft devices [--all] [--json]
aft --help | --version
```

### start

Creates `aft_sink` (null sink) and `aft_mic` (remap source from `aft_sink.monitor`), plays
`<media>` into it with `ffmpeg -re`, makes `aft_mic` the default source, moves running capture
streams to it, and starts a supervisor that restores everything when the media ends.

- `<media>` forms: local file; direct stream URL; web-page URL (resolved with `yt-dlp
  --no-playlist -f 'bestaudio/best'` when installed); `-` for stdin (`pipe:0`); any input
  `ffmpeg` can open. Omitted media falls back to `AFT_MEDIA`.
- `--loop`: repeat until `aft stop`. Not allowed with stdin `-` (exits 2).
- `--no-move`: do not move running capture streams; only switch the default source.
- `--monitor`: also play the audio on the default output so the user can hear it.
- `--from T`: start at seconds or `[HH:]MM:SS`; exits 2 together with `--loop`.
- `--volume V`: a factor (`0.5`) or decibels (`-6dB`); `AFT_VOLUME` sets the default.
- `--speed N`: 0.5 to 4, pitch kept.
- Flags may appear before or after `<media>`, each at most once; `--` ends option parsing. Only one
  media argument.
- Refuses to start if already active (exit 1); stale leftovers from a crash are repaired
  automatically first, once the media has been found.
- If `ffmpeg` exits within the settle window (`AFT_SETTLE`, default 0.3 s), prints
  `player exited immediately` plus the player log, rolls back, and exits 4.
- Success prints `aft: playing into aft_mic`.

### stop

Restores everything and is safe to run after a crash (also repairs leftovers when state files
or modules are missing; idempotent apart from exit code 3 when nothing is active):

1. Stops the player and supervisor (recorded PIDs verified by `/proc` start time).
2. Moves capture streams still on `aft_mic` back to their saved source name, or to the current
   default if that source disappeared.
3. Restores the saved default source unless the user selected a different default meanwhile;
   falls back to the first real non-monitor source. Never leaves the default on `aft_mic`.
4. Unloads only modules whose name and arguments match `sink_name=aft_sink` /
   `source_name=aft_mic`; other modules are untouched.
5. Removes state and prints `aft: restored`.

Reports `aft: not active` and exits 3 when there is nothing to restore. When no server answers it
exits 7 and changes nothing; the saved state stays, so run it again once the server is back.

### toggle

Stops if active; otherwise starts, forwarding media/options to `start` and using `AFT_MEDIA`
when no media is given. A bad option or extra argument exits 2 either way and leaves a running
session alone. Intended for a keybinding (e.g. Pause):

- **Hyprland**: `bind = , Pause, exec, aft toggle` (snippet: `integrations/hyprland.conf`)
- **Sway**: `bindsym Pause exec aft toggle` (`integrations/sway.conf`)
- **i3**: `bindsym Pause exec --no-startup-id aft toggle` (`integrations/i3.conf`)
- **X11/xbindkeys**: `"aft toggle"` / `Pause` (`integrations/xbindkeysrc`)
- **GNOME**: run `integrations/gnome.sh` (adds Pause → `aft toggle` shortcut)
- **KDE**: `install -Dm644 integrations/aft-toggle.desktop ~/.local/share/applications/aft-toggle.desktop`,
  then bind **AFT toggle** to Pause.

### pause, resume

Suspend and continue the player. `aft_mic` stays in place, so apps hear silence. `pause --toggle`
suits one hotkey. Exit 3 when nothing is active. `stop` works while paused.

### doctor

Read-only check of tools, ffmpeg's pulse output, the server and stale state. Exits 0 when healthy,
5 when a required tool is missing, 7 for no server, 1 for stale state. Run it first when something
fails. `--json` prints one line: `healthy` (boolean), `checks` (list of `result`: `ok`, `note` or
`fail`, and `text`) and `version`, with the same exit codes.

### status

Prints `state: active|stale|inactive`, recorded media, player pid (when active), and default
source; adds `hint: run "aft stop" to repair` when stale. Exit 0 only when active; inactive or
stale exits 3.

- `active`: our modules are loaded, `aft_mic` exists, and the recorded player process is alive.
- `stale`: leftover state directory or AFT modules without a live player (repair with
  `aft stop`, or just `aft toggle`).
- `inactive`: nothing loaded.
- `--json` prints one line with keys `state`, `paused` (boolean), `media`, `player_pid`, `source` (always
  `aft_mic`), `default_source`, `version`; missing values are `null`.

### extract

Saves the first audio stream of `<media>` (`ffmpeg` + `ffprobe`, no lock, does not touch the
audio server):

- Stream-copies when possible; extension follows codec (`aac`/`alac`→`.m4a`, `mp3`, `opus`,
  `vorbis`→`.ogg`, `flac`, `ac3`, `eac3`, `pcm_*`→`.wav`, else `.mka`).
- If copy fails, re-encodes to Opus (`-c:a libopus -b:a 128k`) at `<out-without-ext>.opus`.
- Writes to a hidden `.aft-<pid>.<ext>` in the output directory and renames it when complete, so the
  output is never partial. Only `kill -9` can leave the hidden file behind; it is safe to delete.
- Stdin is spooled to `$TMPDIR`, or to the output directory when that is not set.
- An `out` without an extension gets the one that fits the codec.
- Default output is `<stem>.<ext>` from the media filename (or `aft-audio.<ext>` for URLs and
  `-`); prints the written path.
- Refuses to overwrite an existing file (exit 1). Missing audio stream exits 6. With one
  argument, output lands in the current directory.

### devices

Lists capture sources as `<mark> <index> <name>`, `*` marking the current default and
`(aft)` appended to `aft_mic`. `.monitor` sources are hidden unless `--all` is passed. `--json` prints
one line with `default_source`, `sources` (list of `index`, `name`, `default`) and `version`.

### aft-subtitle

`bin/aft-subtitle <video> [--language ja] [--burn] [--margin N]` (repo checkout; needs `uv` and `parec`) records
the video from `aft_mic`, transcribes it, drafts English and muxes both tracks. Results are in `<video>.aft/`:
`heard.wav`, `native.srt`, `english.srt`, `subtitled.mp4`, and `burned.mp4` with `--burn`. Existing files are kept,
so review the two `.srt` files (compare with any text in the picture; Whisper drops short lines), edit them and run
the same command again. It takes the length of the video plus the time Whisper needs.

## Configuration and environment

Config file: `${XDG_CONFIG_HOME:-~/.config}/aft/config` (override path with `AFT_CONFIG`).
Plain `KEY=VALUE` lines, read as data — never sourced. Comments (a line starting with `#`, or ` # `
after a value; quote a value that contains ` # `), optional `export ` prefix, surrounding quotes, and
a leading `~/` in values are supported; unknown keys, repeated keys (the first one counts) and
malformed lines warn and are ignored. Environment variables override the config file.

| Key | Meaning |
| --- | --- |
| `AFT_MEDIA` | Default `<media>` for `start` / `toggle` when none is given (e.g. `~/Videos/clip.mp4`) |
| `AFT_LOOP` | `1`/truthy → loop by default |
| `AFT_NO_MOVE` | `1`/truthy → never move running capture streams by default |
| `AFT_MONITOR` | `1`/truthy → also play locally by default |
| `AFT_VOLUME` | Default gain, such as `0.5` or `-6dB` |
| `AFT_NOTIFY` | `1`/truthy (default) → desktop notifications; `0` disables (silent no-op without `notify-send`) |
| `AFT_YTDLP` | `auto` (default): try yt-dlp for `http(s)://` URLs if installed, else pass URL to ffmpeg; `always`: if yt-dlp is installed and fails, exit 6; `never`: skip yt-dlp |

Truthy values: `1`, `y`, `yes`, `true`, `on` (case-insensitive).

Runtime paths and advanced variables: state lives in `${AFT_STATE_DIR:-${XDG_RUNTIME_DIR:-/run/user/$UID}/aft}`
(cleared on logout), lock at `${XDG_RUNTIME_DIR:-/run/user/$UID}/aft.lock`, player output in
`$state/player.log`. `AFT_SETTLE` (default `0.3` s) is the post-spawn player check delay.

## Exit codes

| Code | Meaning |
| --- | --- |
| 0 | Success (`--help`, `--version`, active `status`, started/stopped/toggled, extract, devices) |
| 1 | Failure: already active, module failure rollback, stale state in `doctor`, `extract` refusing to overwrite or extraction failed |
| 2 | Usage: unknown command/option, repeated option, bad option value, no media and no `AFT_MEDIA`, extra arguments, `--loop` with stdin or `--from`, bad `extract` arity. Nothing was changed |
| 3 | Not active: `status` inactive or stale, `stop` with nothing to restore |
| 4 | Player failed to start (ffmpeg exited immediately; rollback already done) |
| 5 | Missing dependency (`pactl`, `ffmpeg`, `ffprobe`, `flock`) |
| 6 | Media problem: file missing/unreadable, `yt-dlp` resolve failed under `AFT_YTDLP=always`, no audio stream in `extract` |
| 7 | No PipeWire or PulseAudio server answers: one line on stderr, nothing on stdout (`doctor` still prints its report) |
| 75 | Busy: another `start`/`stop`/`toggle` holds the lock (e.g. key repeat, concurrent call) or supervisor waited 30 s |

## Safe workflows and verification

Start and verify:

```bash
aft start lecture.mp4
aft status --json; echo "rc=$?"          # rc=0 and "state":"active"
aft devices                              # * marks default; aft_mic (aft) listed
# If silent: inspect $XDG_RUNTIME_DIR/aft/player.log
```

Stop and verify restoration:

```bash
aft stop; echo "rc=$?"                   # rc=0, prints "aft: restored"
aft status; echo "rc=$?"                 # prints inactive, rc=3 (expected)
aft devices                              # default source back to original
pactl list short modules | grep aft_ || echo "no aft modules"
```

Repair a stale or crashed session: check `aft status`, then run `aft stop` (or `aft toggle`).
`aft stop` cleans modules even without state; verify with `pactl list short modules | grep aft_`.
After `start` fails with 4, state is already rolled back — check `player.log` output printed by
the command and confirm the media has an audio track (`aft extract <media> <scratch-file>`).

## Pitfalls and limits

- Linux only, and needs a reachable PulseAudio or PipeWire-Pulse server; a missing `pactl`
  fails with 5, an unreachable server with 7. `pause` and `resume` with nothing playing exit 3
  without asking the server, and `extract` never needs it.
- `--loop` cannot be combined with stdin (`-`) — exit 2.
- `--no-move` only changes the default source; apps already capturing stay on their old device
  until they reopen/refresh devices or the user selects **AFT Microphone**.
- Apps that cache device lists may not show **AFT Microphone** until their settings are
  reopened; browsers/Flatpak/Snap apps see it as a normal source (not a `.monitor`), so keeping
  the device on "Default" works.
- Discord: disable noise suppression (Krisp) and automatic gain if music/recording is choppy;
  prefer voice activity over push-to-talk. Zoom: enable "Original sound" for music.
- On `start`, an immediate ffmpeg exit means no audio track or bad media → exit 4 with rollback;
  `aft extract` detects a missing audio stream earlier with exit 6.
- `yt-dlp` resolution uses `bestaudio/best` and `--no-playlist`; sites may require an updated
  `yt-dlp`. With `AFT_YTDLP=auto` a failed resolve silently falls back to passing the raw URL
  to ffmpeg; use `always` to fail with 6 instead (only when `yt-dlp` is installed).
- `status --json` always reports `"source":"aft_mic"` and may include `media`/`player_pid` from
  stale state even when `state` is not `active`; trust `state` and the exit code.
- Exit 75 is normal during key repeat or overlapping commands; retry after the active command
  finishes. Only `start`, `stop`, `toggle`, `pause` and `resume` take the lock;
  the read-only commands and `extract` do not.
- Do not run `start`/`stop`/`toggle` on a live machine merely to test: they change the default
  source and reroute running capture streams. Hermetic tests use mocked tools:
  `tests/run.sh`; real-server test on a throwaway PipeWire:
  `AFT_INTEGRATION=1 tests/private-server.sh tests/integration.sh`.
- `stop` takes the lock non-blocking; the background supervisor waits up to 30 s for the lock
  when media ends naturally, so a concurrent `start`/`stop`/`toggle` during that restore may
  return 75.
