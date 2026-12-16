"""Generate BandNav iOS app icon (1024x1024 RGB), Assets.xcassets metadata, and 1s silent WAV."""

from pathlib import Path
import json
import math
import wave
from PIL import Image, ImageDraw

ROOT = Path(__file__).resolve().parent.parent
RES = ROOT / "BandNav" / "Resources"
ASSETS = RES / "Assets.xcassets"
APPICON = ASSETS / "AppIcon.appiconset"
ACCENT = ASSETS / "AccentColor.colorset"


def create_app_icon(path: Path) -> None:
    size = 1024
    img = Image.new("RGB", (size, size), (10, 22, 56))
    pixels = img.load()

    # Smooth diagonal deep navy -> royal blue -> electric sky gradient
    for y in range(size):
        ty = y / (size - 1)
        for x in range(size):
            tx = x / (size - 1)
            t = 0.55 * ty + 0.45 * tx
            r = int(12 + (28 - 12) * t)
            g = int(32 + (116 - 32) * t)
            b = int(98 + (242 - 98) * t)
            pixels[x, y] = (r, g, b)

    overlay = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    draw = ImageDraw.Draw(overlay)

    # Subtle radial glow behind emblem
    cx, cy = size // 2, size // 2
    for radius, alpha in [(420, 20), (340, 28), (260, 36)]:
        draw.ellipse(
            [cx - radius, cy - radius, cx + radius, cy + radius],
            fill=(56, 189, 248, alpha),
        )

    # Stylized Huawei Band vertical pill outline (representing Band 11 Pro 286x482)
    pill_w, pill_h = 460, 740
    px0, py0 = cx - pill_w // 2, cy - pill_h // 2
    px1, py1 = cx + pill_w // 2, cy + pill_h // 2
    draw.rounded_rectangle(
        [px0, py0, px1, py1],
        radius=118,
        fill=(11, 16, 28, 228),
        outline=(147, 197, 253, 180),
        width=18,
    )

    # Bold right-turn navigation glyph inside the band screen
    stem_x = cx - 64
    stem_bottom = cy + 205
    turn_y = cy - 46
    arrow_tip_x = cx + 148

    # Vertical shaft + curved elbow + horizontal stem
    stroke_w = 56
    r_turn = 78
    # Vertical segment
    draw.rounded_rectangle(
        [stem_x - stroke_w // 2, turn_y + r_turn - 20, stem_x + stroke_w // 2, stem_bottom],
        radius=stroke_w // 2,
        fill=(255, 255, 255, 255),
    )
    # Elbow arc via thick polyline points for crisp smoothness
    elbow_pts = []
    arc_cx = stem_x + r_turn
    arc_cy = turn_y + r_turn
    for deg in range(180, 271, 5):
        rad = math.radians(deg)
        elbow_pts.append((arc_cx + r_turn * math.cos(rad), arc_cy + r_turn * math.sin(rad)))
    for i in range(len(elbow_pts) - 1):
        draw.line([elbow_pts[i], elbow_pts[i + 1]], fill=(255, 255, 255, 255), width=stroke_w)
    for pt in elbow_pts:
        rr = stroke_w // 2
        draw.ellipse([pt[0] - rr, pt[1] - rr, pt[0] + rr, pt[1] + rr], fill=(255, 255, 255, 255))

    # Horizontal bar toward arrowhead
    draw.rounded_rectangle(
        [arc_cx - 10, turn_y - stroke_w // 2, arrow_tip_x - 40, turn_y + stroke_w // 2],
        radius=stroke_w // 2,
        fill=(255, 255, 255, 255),
    )

    # Crisp cyan-white arrowhead
    head = [
        (arrow_tip_x, turn_y),
        (arrow_tip_x - 112, turn_y - 94),
        (arrow_tip_x - 112, turn_y + 94),
    ]
    draw.polygon(head, fill=(56, 189, 248, 255))

    # Small cyan GPS dot at bottom of vertical shaft
    dot_r = 26
    draw.ellipse(
        [stem_x - dot_r, stem_bottom + 42 - dot_r, stem_x + dot_r, stem_bottom + 42 + dot_r],
        fill=(52, 211, 153, 255),
    )

    # Vibration arc hints outside the pill
    for offset in [44, 88]:
        draw.arc(
            [px1 + offset - 60, cy - 150 - offset // 2, px1 + offset + 60, cy + 150 + offset // 2],
            start=-42,
            end=42,
            fill=(125, 211, 252, 200 if offset == 44 else 110),
            width=18,
        )
        draw.arc(
            [px0 - offset - 60, cy - 150 - offset // 2, px0 - offset + 60, cy + 150 + offset // 2],
            start=138,
            end=222,
            fill=(125, 211, 252, 200 if offset == 44 else 110),
            width=18,
        )

    final_img = Image.alpha_composite(img.convert("RGBA"), overlay).convert("RGB")
    path.parent.mkdir(parents=True, exist_ok=True)
    final_img.save(path, format="PNG", optimize=True)


def create_asset_catalogs() -> None:
    ASSETS.mkdir(parents=True, exist_ok=True)
    APPICON.mkdir(parents=True, exist_ok=True)
    ACCENT.mkdir(parents=True, exist_ok=True)

    (ASSETS / "Contents.json").write_text(
        json.dumps({"info": {"author": "xcode", "version": 1}}, indent=2) + "\n",
        encoding="utf-8",
    )

    (APPICON / "Contents.json").write_text(
        json.dumps(
            {
                "images": [
                    {
                        "filename": "AppIcon-1024.png",
                        "idiom": "universal",
                        "platform": "ios",
                        "size": "1024x1024",
                    }
                ],
                "info": {"author": "xcode", "version": 1},
            },
            indent=2,
        )
        + "\n",
        encoding="utf-8",
    )

    (ACCENT / "Contents.json").write_text(
        json.dumps(
            {
                "colors": [
                    {
                        "color": {
                            "color-space": "srgb",
                            "components": {
                                "alpha": "1.000",
                                "blue": "0.922",
                                "green": "0.388",
                                "red": "0.145",
                            },
                        },
                        "idiom": "universal",
                    }
                ],
                "info": {"author": "xcode", "version": 1},
            },
            indent=2,
        )
        + "\n",
        encoding="utf-8",
    )

    create_app_icon(APPICON / "AppIcon-1024.png")


def create_silence_wav(path: Path) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    sample_rate = 16000
    duration_seconds = 1
    num_frames = sample_rate * duration_seconds
    with wave.open(str(path), "wb") as wf:
        wf.setnchannels(1)
        wf.setsampwidth(2)  # 16-bit PCM
        wf.setframerate(sample_rate)
        wf.writeframes(b"\x00\x00" * num_frames)


if __name__ == "__main__":
    create_asset_catalogs()
    create_silence_wav(RES / "silence.wav")
    print("Generated Assets.xcassets and silence.wav successfully.")
