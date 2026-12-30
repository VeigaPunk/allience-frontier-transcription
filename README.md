# Allience Frontier Transcription (`aft`)

Play the audio of **any media** into a **virtual microphone** on Linux. Anything that takes
speech input hears it as a live mic: browsers and WebRTC calls, Discord, Zoom, OBS,
speech-to-text engines such as Whisper, and voice assistants.

One small Bash script. No daemon, no compiled code, nothing new to configure. It works with
PipeWire (via `pipewire-pulse`) and with PulseAudio.

```sh
aft start lecture.mp4                       # local video or audio file
aft start https://example.com/talk.mp3      # direct stream URL
aft start 'https://www.youtube.com/watch?v=…'   # web page (needs yt-dlp)
some-tts-tool | aft start -                 # stdin
aft stop
```

## Why

Most transcription, captioning and voice tools take input from a microphone, not from a file.
`aft` turns a file, a stream or a page into a microphone, so you can:

- transcribe a recording with a web speech-to-text tool that only listens to the mic;
- test a voice assistant or a call setup with repeatable input;
- play a clip into a call or a stream without cables or a second machine.

## Quick start

```sh
git clone https://github.com/VeigaPunk/allience-frontier-transcription
cd allience-frontier-transcription
./install.sh                 # installs ~/.local/bin/aft (PREFIX=/usr/local ./install.sh for system-wide)
aft start some-video.mkv     # every running capture stream now hears the video
aft status
aft stop                     # everything goes back the way it was
```

Requirements: `bash`, `pactl` (`pulseaudio-utils` / `libpulse`), `ffmpeg`, `flock`
(`util-linux`), and `ffprobe` (ships with `ffmpeg`) for `aft extract`. Optional: `yt-dlp` for web
pages, `notify-send` for desktop notifications.

`./install.sh --check` says whether the installed copy is current (exit 1 if not), `--dry-run` shows
what an install would do, and `--uninstall` removes it. The installer replaces or removes only a file
that is `aft`; it refuses anything else at that path.

## Commands

| Command | What it does |
| --- | --- |
| `aft start <media> [options]` | Create the virtual mic, make it the default source, move running capture streams to it, and play. `--loop` repeats until stopped. `--no-move` changes only the default source. `--monitor` also plays the audio on your speakers. `--from 1:30` starts part way in (not with `--loop`), `--volume 0.5` or `-6dB` sets the gain, and `--speed 1.5` changes speed (0.5 to 4) without changing pitch. |
| `aft stop` | Restore every stream and the default source, then remove the virtual devices. It also repairs leftovers from a crash. |
| `aft toggle [<media>]` | Stop if active, start otherwise. Uses `AFT_MEDIA` when no media is given. Bind this to a key. |
| `aft pause [--toggle]`, `aft resume` | Pause and continue. Apps keep the mic and hear silence while paused. |
| `aft doctor [--json]` | Check the tools, the ffmpeg build and the audio server, and say what is missing. |
| `aft status [--json]` | Report `active`, `inactive` or `stale`. |
| `aft extract <media> [out]` | Save the audio track. It copies the stream when it can (for example AAC → `.m4a`, Opus → `.opus`) and re-encodes to Opus only when copying fails. The file appears under its name only once it is complete, and an existing file is never overwritten. |
| `aft devices [--all] [--json]` | List capture sources. `*` marks the default. `--all` includes monitors. |

Exit codes: `0` ok, `1` failure, `2` usage, `3` not active, `4` the player failed to start,
`5` a dependency is missing, `6` media not found, `7` no audio server answers, `75` busy (another `aft`
holds the lock, for example from key repeat).

An unknown option, a repeated option or an extra argument is a usage error (`2`) and changes nothing.

## Subtitle a video

`bin/aft-subtitle` subtitles a local video by letting Whisper listen to it on the AFT microphone:

```sh
bin/aft-subtitle film.mp4 --burn    # needs uv and parec; the first run downloads the model (3 GB)
```

| Step | What happens | File in `film.aft/` |
| --- | --- | --- |
| 1 listen | `aft` plays the video into `aft_mic` in real time. The recording is lined up with the video. | `heard.wav` |
| 2 transcribe | Whisper writes the spoken language. | `native.srt` |
| 3 translate | Whisper drafts the English. | `english.srt` |
| 4 mux | Both tracks go into the video without re-encoding, English on by default. | `subtitled.mp4` |

A step is skipped when its file is there. Whisper misses short lines and mishears others, so correct
`native.srt` and `english.srt`, then run the same command again to rebuild the video. `--native FILE` and
`--english FILE` bring in files made elsewhere. `--burn` also writes `burned.mp4` with the English drawn into the
picture, for sites that drop subtitle tracks; `--margin` moves it up, for example above subtitles already in the
picture.

## Hotkey

Bind **Pause** (or any key) to `aft toggle`. Ready-made snippets are in
[`integrations/`](integrations/): Hyprland, Sway, i3, xbindkeys (any X11 desktop), GNOME and KDE.
The installer never edits your keybindings.

Set the clip the hotkey plays in the config file.

## Configuration

`${XDG_CONFIG_HOME:-~/.config}/aft/config` holds plain `KEY=VALUE` lines. `aft` reads the file
as data; it never sources or executes it. Environment variables override it. A `#` with a space on
both sides starts a comment; quote a value that contains one.

```sh
AFT_MEDIA=~/Videos/clip.mp4   # default media for `aft toggle`
AFT_LOOP=0                    # 1 = loop by default
AFT_NO_MOVE=0                 # 1 = never move running streams
AFT_MONITOR=0                 # 1 = also play locally
AFT_VOLUME=                   # gain, for example 0.5 or -6dB
AFT_NOTIFY=1                  # 0 = no desktop notifications
AFT_YTDLP=auto                # auto | always | never — resolve http(s) URLs with yt-dlp
```

## How it works

```mermaid
flowchart LR
    M["media: file / URL / page / stdin"] -->|yt-dlp for pages| F[ffmpeg -re]
    F -->|pulse output| S[("aft_sink<br/>module-null-sink")]
    F -. --monitor .-> SPK[default speakers]
    S --> MON[aft_sink.monitor]
    MON --> R[("aft_mic · 'AFT Microphone'<br/>module-remap-source")]
    R --> A1[Browser / WebRTC]
    R --> A2[Discord · Zoom · OBS]
    R --> A3[Whisper / STT]
```

1. `start` records the current default source and the source of each capture stream, **by name**.
2. It loads a null sink `aft_sink`, and a remap source `aft_mic` that reads from
   `aft_sink.monitor`. `aft_mic` is a real source, not a `.monitor`, so apps that hide monitor
   sources (Chromium, Discord, …) still list it as **AFT Microphone**.
3. `ffmpeg` plays the media in real time into `aft_sink`. `aft_mic` becomes the default source and
   running capture streams move to it.
4. A small supervisor process sleeps until the player exits (it blocks on a pipe the player holds
   open, so it never polls). When the media ends, it restores everything on its own at once. It takes the lock only for that brief restore, so the hotkey keeps
   working during playback.
5. `stop` (or the supervisor):
   - moves each stream still on `aft_mic` back to its saved source name, or to the current
     default if that source has gone away;
   - restores the default source, falling back to the first real source when the saved one has
     disappeared. The default never stays on the removed `aft_mic`. If you picked another default
     while `aft` was running, your choice is kept;
   - unloads only modules whose name **and** arguments are ours (`sink_name=aft_sink`,
     `source_name=aft_mic`).

The state of `aft` comes from the server itself. It is **active** only while its modules are
loaded **and** the recorded player process is alive (checked by pid and start time). Anything
else that remains, such as leftover state files or orphaned modules, counts as **stale** and is
repaired automatically by the next `start`, `toggle` or `stop`. State lives in
`$XDG_RUNTIME_DIR/aft` and is cleared on logout. A `flock` makes repeated keypresses and
concurrent calls safe.

## App notes

- **Chromium / Chrome / Edge / Brave**: pick **AFT Microphone** in site settings, or leave it on
  "Default". A page that is already capturing is moved automatically.
- **Firefox**: choose **AFT Microphone** in the permission prompt. A stream that is already
  running is moved automatically.
- **Discord**: Settings → Voice & Video → Input device → **AFT Microphone**, or "Default".
  Turn off noise suppression (Krisp) and automatic gain if music or a recording sounds choppy.
  Use voice activity (not push-to-talk) with a low manual input sensitivity.
- **Zoom / Teams / Meet**: choose **AFT Microphone**. For music, turn on Zoom's "Original sound".
- **OBS**: add an *Audio Input Capture* source on **AFT Microphone**.
- **Whisper and other STT tools**: record from the default source, or from `aft_mic` by name, for example
  `parec -d aft_mic | …` or `ffmpeg -f pulse -i aft_mic …`. To transcribe a file directly, you do not need
  `aft`. It helps when a tool only accepts live mic input.
- **Flatpak / Snap apps** see the source through the PulseAudio socket, like any other app.

## Other operating systems

`aft` is Linux-only. These free tools give you a virtual audio device elsewhere. Pair one with any
media player:

- **macOS**: [BlackHole](https://github.com/ExistentialAudio/BlackHole). Play into BlackHole and
  select it as the mic.
- **Windows**: [VB-Audio Virtual Cable](https://vb-audio.com/Cable/). Play into "CABLE Input" and
  select "CABLE Output" as the mic.

## Troubleshooting

- **`aft status` says `stale`**: the player or a module went away unexpectedly. Run `aft stop` (or
  just `aft toggle`) to repair it.
- **App doesn't list AFT Microphone**: restart the app's device list (reopen settings). Check that
  `aft devices` shows `aft_mic`.
- **Silence**: check `aft status`. Look in `$XDG_RUNTIME_DIR/aft/player.log` for ffmpeg errors.
  Make sure the app isn't muted, and that the media actually has an audio track
  (`aft extract file.mp4` reports "no audio stream" otherwise).
- **Web pages don't play**: install or update `yt-dlp`. Some sites need `yt-dlp` updates.
- **Exit code 7**: no audio server answers. Check `pactl info`. If the server went away during a
  session, `aft` keeps its saved state; run `aft stop` once the server is back.
- **Exit code 75**: another `aft` call is running. Key repeat is dropped on purpose.
- **Something is still on AFT after a crash**: `aft stop` cleans up modules even without state.
  Verify with `pactl list short modules | grep aft_`.

## Development

```sh
shellcheck bin/aft install.sh tests/*.sh tests/mock/*
tests/gate.sh       # ShellCheck, the hermetic tests and the improvement ratchet
tests/run.sh        # hermetic: mocked pactl/ffmpeg, touches no audio (needs jq)
# Real server: plays a tone, records it, checks the levels and that everything is restored.
AFT_INTEGRATION=1 tests/private-server.sh tests/integration.sh   # throwaway PipeWire
AFT_INTEGRATION=1 tests/integration.sh                           # your own session
```

Scratch files go to `$TMPDIR`, or to `~/.cache` when it is not set.

`tests/subtitle.py` tests `aft-subtitle` and needs Python with numpy, and ffmpeg. With `AFT_INTEGRATION=1` it also
plays a clip through `aft` and checks that the recording lines up.

## Releasing

The [release workflow](.github/workflows/release.yml) publishes to npm and GitHub Releases. It is a
dry run unless you tick both **execute** and **yes**: it packs `aft`, installs it, runs it and stops.
The npm package is `allience-frontier-transcription`, because `aft` is taken there. The command is
still `aft`.

Once, with npm 12 and an npm account that has 2FA:

1. `npm login`, then `npm stage publish` in this directory, and approve it on npmjs.com. npm needs the
   package to exist before a workflow can be trusted with it.
2. Create an environment named `npm` in the repository settings.
3. `npm trust github allience-frontier-transcription --file release.yml --repo VeigaPunk/allience-frontier-transcription --env npm --allow-stage-publish`

Each release: raise the version in `bin/aft` and `package.json`, merge it, run the workflow from `main`
once dry and once with both boxes ticked, then approve the staged version on npmjs.com.

## Improvement loop

`tests/gate.sh` measures the axes in [`tests/axes.tsv`](tests/axes.tsv), such as how many audio
server calls each command makes, and fails if any is worse than on `main`. When one gets better,
`tests/gate.sh --update` records it as the new floor, so gains are kept. Agents can run the loop
with the [`improve`](skill/improve/SKILL.md) skill, which also covers improving the gate itself.

## Agent skill

In Claude Code on Linux, install `aft` as a plugin. It puts the `aft` command on Claude's path and
adds a skill that teaches Claude to use it:

```
/plugin marketplace add VeigaPunk/ds4cc-marketplace
/plugin install allience-frontier-transcription@ds4cc
```

The [requirements](#quick-start) still apply. The plugin has no hooks or servers and collects no
data; it uses the network only for a URL that you play. For `aft` in your own shell or on a hotkey,
use `./install.sh` as well.

An OMP/Skillshare skill package for agents lives in [`skill/aft/`](skill/aft/SKILL.md) (`@veigapunk/aft`).

## License

MIT © 2026 VeigaPunk
