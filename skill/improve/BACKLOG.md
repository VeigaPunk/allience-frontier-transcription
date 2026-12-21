# Backlog and lessons

## Open ideas

- `aft transcribe <media>`: hand the audio to an installed Whisper CLI. Needs a test against a
  real engine before it ships.
- Play several files in a row: `aft start a.mp3 b.mp3`. Inputs can differ in format, so it needs
  a design first.
- Shell completions for bash, zsh and fish, generated from `aft --help`.
- `--loop` together with `--from`. ffmpeg's `-stream_loop` with `-ss` gave a total length that
  does not match "skip only in the first pass", so the pair is refused for now.
- Run the integration test on PipeWire in CI: `tests/private-server.sh` starts one without any
  hardware, but has not been tried on the CI image's older PipeWire.

## Lessons

- The mock server accepted arguments that real PulseAudio rejects, so `start` was broken there
  while every test passed. Run `tests/integration.sh` on a real server each round.
- A killed process can remain as a zombie in containers. Test for process state, not for `/proc/PID`.
- In a function under `set -e`, a failed `$(<file)` can end the whole script. Use `read <file`.
- `parec` buffers about two seconds by default, so a short capture looks empty. Pass
  `--latency-msec=50`.
- A stopped process does not act on TERM until it gets CONT.
- `die` inside `$(…)` or a pipeline ends only that subshell. Query the server in the main shell, or a
  dead server looks like an empty list and exits 0.
- `pactl info` translates its labels. Parse it with `LC_ALL=C`.
- The README's config example was never run, and its trailing comments broke `start`. A test now
  reads the example from the README.
- An untrapped INT, TERM or HUP runs bash's EXIT trap at once; a trapped one waits for the
  foreground command.
