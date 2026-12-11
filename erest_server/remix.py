"""EREST remix: ek video ki awaaz + ready animation effects, doosri (apni) video par.

Sirf standard library + ffmpeg/ffprobe. Server (app.py) isse use karta hai.
"""
from __future__ import annotations

import json
import subprocess
from dataclasses import dataclass
from pathlib import Path

# Effects is order me lagte hain (size badalne wale pehle, fade sabse aakhir me).
EFFECTS = ("shake", "zoom_pulse", "color_pop", "vignette", "flash", "fade")

MAX_SIDE = 1280          # CPU bachane ke liye isse bada output nahi
MAX_OWN_SECONDS = 600    # apni video max 10 minute
FADE_SECONDS = 0.7


class RemixError(Exception):
    """User ko dikhane layak error message."""


@dataclass
class MediaInfo:
    duration: float
    has_audio: bool
    width: int
    height: int
    fps: float = 30.0


def probe(path: Path) -> MediaInfo:
    cmd = [
        "ffprobe", "-v", "error",
        "-show_entries",
        "stream=codec_type,width,height,avg_frame_rate:stream_side_data=rotation:format=duration",
        "-of", "json", str(path),
    ]
    try:
        out = subprocess.run(cmd, capture_output=True, text=True, timeout=60, check=True).stdout
        data = json.loads(out)
    except Exception as e:  # noqa: BLE001
        raise RemixError("Video file padhi nahi ja saki (kharab ya galat format).") from e

    width = height = 0
    fps = 30.0
    has_audio = False
    for s in data.get("streams", []):
        if s.get("codec_type") == "audio":
            has_audio = True
        elif s.get("codec_type") == "video" and not width:
            width, height = int(s.get("width") or 0), int(s.get("height") or 0)
            try:
                n, d = str(s.get("avg_frame_rate") or "30/1").split("/")
                fps = float(n) / float(d) if float(d) else 30.0
            except (ValueError, ZeroDivisionError):
                fps = 30.0
            for sd in s.get("side_data_list", []) or []:
                rot = sd.get("rotation")
                if rot is not None and abs(int(float(rot))) % 180 == 90:
                    width, height = height, width  # ffmpeg khud autorotate karta hai
    try:
        duration = float(data.get("format", {}).get("duration") or 0)
    except ValueError:
        duration = 0.0
    return MediaInfo(duration, has_audio, width, height, min(60.0, max(1.0, fps)))


def _even(n: float) -> int:
    return max(2, int(n) // 2 * 2)


def parse_effects(raw: str | list[str] | None) -> list[str]:
    if raw is None:
        return []
    items = raw.split(",") if isinstance(raw, str) else list(raw)
    wanted = {i.strip() for i in items if i and i.strip()}
    unknown = wanted - set(EFFECTS)
    if unknown:
        raise RemixError(f"Ye effect nahi mila: {', '.join(sorted(unknown))}")
    return [e for e in EFFECTS if e in wanted]


def _video_filter(effects: list[str], w: int, h: int, duration: float, fps: float) -> str:
    chain = [f"scale={w}:{h}", "setsar=1"]
    for e in effects:
        if e == "shake":
            sw, sh = _even(w * 1.1), _even(h * 1.1)
            chain.append(
                f"scale={sw}:{sh},"
                f"crop={w}:{h}:x='(iw-ow)/2*(1+sin(40*t))':y='(ih-oh)/2*(1+sin(53*t+1))'"
            )
        elif e == "zoom_pulse":
            # Har ~0.75s par halka zoom-in/out (zoompan, d=1 => har frame alag zoom).
            fps_i = max(1, round(fps))
            chain.append(
                f"zoompan=z='1+0.12*abs(sin(PI*on/{fps_i * 0.75:.2f}))'"
                f":x='iw/2-(iw/zoom/2)':y='ih/2-(ih/zoom/2)':d=1:s={w}x{h}:fps={fps_i}"
            )
        elif e == "color_pop":
            chain.append("eq=saturation=1.5:contrast=1.08")
        elif e == "vignette":
            chain.append("vignette=angle=PI/5")
        elif e == "flash":
            chain.append("eq=brightness='0.45*exp(-7*mod(t,1.5))':eval=frame")
        elif e == "fade" and duration > 2 * FADE_SECONDS + 0.5:
            chain.append(
                f"fade=t=in:st=0:d={FADE_SECONDS},"
                f"fade=t=out:st={duration - FADE_SECONDS:.3f}:d={FADE_SECONDS}"
            )
    chain.append("format=yuv420p")
    return ",".join(chain)


def build_command(
    own: Path,
    sound: Path,
    out: Path,
    effects: list[str],
    keep_original: bool,
    original_volume: float,
) -> list[str]:
    own_i, snd_i = probe(own), probe(sound)
    if not own_i.width:
        raise RemixError("Aapki file me video nahi mili.")
    if own_i.duration <= 0:
        raise RemixError("Aapki video ki length pata nahi chali.")
    if own_i.duration > MAX_OWN_SECONDS:
        raise RemixError(f"Aapki video {MAX_OWN_SECONDS // 60} minute se chhoti honi chahiye.")
    if not snd_i.has_audio:
        raise RemixError("Jis video se awaaz leni hai usme awaaz (audio) nahi hai.")

    w, h = own_i.width, own_i.height
    if max(w, h) > MAX_SIDE:
        f = MAX_SIDE / max(w, h)
        w, h = int(w * f), int(h * f)
    w, h = _even(w), _even(h)

    vf = _video_filter(effects, w, h, own_i.duration, own_i.fps)
    dur = own_i.duration

    af = "apad"
    if "fade" in effects and dur > 2 * FADE_SECONDS + 0.5:
        fade_a = (
            f",afade=t=in:st=0:d={FADE_SECONDS},"
            f"afade=t=out:st={dur - FADE_SECONDS:.3f}:d={FADE_SECONDS}"
        )
    else:
        fade_a = ""

    if keep_original and own_i.has_audio:
        vol = min(1.0, max(0.05, original_volume))
        audio = (
            f"[0:a]volume={vol:.2f}[oa];[1:a]apad[sa];"
            f"[oa][sa]amix=inputs=2:duration=first:normalize=0{fade_a}[a]"
        )
    else:
        audio = f"[1:a]{af}{fade_a}[a]"

    graph = f"[0:v]{vf}[v];{audio}"
    return [
        "ffmpeg", "-y", "-hide_banner", "-loglevel", "error",
        "-i", str(own), "-i", str(sound),
        "-filter_complex", graph,
        "-map", "[v]", "-map", "[a]",
        "-t", f"{dur:.3f}",
        "-c:v", "libx264", "-preset", "veryfast", "-crf", "26",
        "-c:a", "aac", "-b:a", "160k",
        "-movflags", "+faststart",
        str(out),
    ]


def run_remix(
    own: Path,
    sound: Path,
    out: Path,
    effects: list[str],
    keep_original: bool = False,
    original_volume: float = 0.3,
    timeout: int = 1500,
) -> None:
    cmd = build_command(own, sound, out, effects, keep_original, original_volume)
    try:
        res = subprocess.run(cmd, capture_output=True, text=True, timeout=timeout)
    except subprocess.TimeoutExpired as e:
        raise RemixError("Video banane me bahut der lag gayi (timeout).") from e
    if res.returncode != 0 or not out.exists():
        tail = (res.stderr or "").strip().splitlines()[-3:]
        raise RemixError("Video banane me error: " + " | ".join(tail)[:300])
