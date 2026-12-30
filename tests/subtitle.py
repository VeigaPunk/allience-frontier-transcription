#!/usr/bin/env python3
"""Tests for bin/aft-subtitle. Needs numpy and ffmpeg.
AFT_INTEGRATION=1 also plays a clip through aft on the running audio server."""
import importlib.machinery
import importlib.util
import json
import os
import subprocess
import sys
import tempfile
import unittest
import wave
from pathlib import Path
from types import SimpleNamespace as Word

import numpy as np

sys.dont_write_bytecode = True
TOOL = Path(__file__).resolve().parent.parent / "bin/aft-subtitle"
loader = importlib.machinery.SourceFileLoader("aft_subtitle", str(TOOL))
sub = importlib.util.module_from_spec(importlib.util.spec_from_loader("aft_subtitle", loader))
loader.exec_module(sub)

SRT = "1\n00:00:00,500 --> 00:00:01,500\n{}\n\n2\n00:00:02,000 --> 00:00:03,000\n{}\n"


class Subtitle(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.dir = Path(tmp.name)
        self.clip = self.dir / "it's a clip.mp4"
        subprocess.run(["ffmpeg", "-v", "error", "-f", "lavfi", "-i", "testsrc=size=320x180:rate=10:duration=4",
                        "-f", "lavfi", "-i", "anoisesrc=duration=4:amplitude=0.3:seed=7", "-shortest",
                        "-pix_fmt", "yuv420p", self.clip], check=True)

    def srt(self, name, text):
        path = self.dir / name
        path.write_text(text, encoding="utf-8")
        return path

    def test_lag_finds_the_shift(self):
        a = (np.random.default_rng(1).normal(size=16000) * 3000).astype(np.int16)
        for shift in (0, 700):
            at, alike = sub.lag(a, np.concatenate([np.zeros(shift, np.int16), a]))
            self.assertEqual(at, shift)
            self.assertGreater(alike, 0.99)
        self.assertEqual(sub.lag(a, a[500:])[0], -500)

    def test_cues_break_at_sentences_and_pauses(self):
        words = [Word(start=0, end=1, word="a."), Word(start=1, end=2, word="b"), Word(start=4, end=5, word="c")]
        self.assertEqual(sub.cues([Word(words=words)]), [(0, 1, "a."), (1, 2, "b"), (4, 5, "c")])

    def test_srt_round_trip(self):
        path = self.dir / "x.srt"
        items = [(0.0, 1.25, "雨だった"), (3661.5, 3662.0, "two\nlines")]
        sub.write_srt(path, items)
        self.assertEqual(sub.read_srt(path), items)

    def test_bad_srt_is_refused(self):
        for text in ("hello", "1\n00:00:02,000 --> 00:00:01,000\nx\n",
                     "1\n00:00:00,000 --> 00:00:02,000\nx\n\n2\n00:00:01,000 --> 00:00:03,000\ny\n"):
            with self.assertRaises(sub.Failure):
                sub.read_srt(self.srt("bad.srt", text))

    def test_reviewed_files_become_tracks(self):
        native, english = self.srt("n.srt", SRT.format("雨", "空")), self.srt("e.srt", SRT.format("Rain", "Sky"))
        cmd = [sys.executable, TOOL, self.clip, "--native", native, "--english", english, "--language", "ja", "--burn"]
        subprocess.run(cmd, check=True, capture_output=True)
        work = self.dir / "it's a clip.aft"
        out = work / "subtitled.mp4"
        info = json.loads(subprocess.run(["ffprobe", "-v", "error", "-show_streams", "-of", "json", out],
                                         check=True, capture_output=True).stdout)["streams"]
        self.assertEqual([s["codec_type"] for s in info], ["video", "audio", "subtitle", "subtitle"])
        self.assertEqual([s["tags"]["language"] for s in info[2:]], ["eng", "jpn"])
        self.assertEqual([s["disposition"]["default"] for s in info[2:]], [1, 0])
        back = subprocess.run(["ffmpeg", "-v", "error", "-i", out, "-map", "0:s:0", "-f", "srt", "-"],
                              check=True, capture_output=True, text=True).stdout
        self.assertIn("Rain", back)
        self.assertTrue((work / "burned.mp4").stat().st_size)
        self.assertEqual([p.name for p in work.iterdir() if p.name.startswith(".")], [])

    @unittest.skipUnless(os.environ.get("AFT_INTEGRATION") == "1", "needs an audio server")
    def test_listen_lines_up_with_the_media(self):
        heard = self.dir / "heard.wav"
        sub.listen(self.clip, heard)
        with wave.open(str(heard)) as w:
            got = np.frombuffer(w.readframes(w.getnframes()), np.int16)
        want = sub.decode(self.clip)
        self.assertEqual(len(got), len(want))
        self.assertLess(abs(sub.lag(want, got)[0]), 16)  # within 1 ms

    @unittest.skipUnless(os.environ.get("AFT_INTEGRATION") == "1", "needs an audio server")
    def test_a_running_session_is_left_alone(self):
        env = os.environ | {"AFT_NOTIFY": "0"}
        subprocess.run([sub.AFT, "start", self.clip, "--no-move", "--loop"], check=True, env=env)
        try:
            with self.assertRaises(sub.Failure):
                sub.listen(self.clip, self.dir / "heard.wav")
            self.assertEqual(subprocess.run([sub.AFT, "status"], capture_output=True).returncode, 0)
        finally:
            subprocess.run([sub.AFT, "stop"], check=True, env=env)


if __name__ == "__main__":
    unittest.main()
