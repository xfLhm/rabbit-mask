#!/usr/bin/env python3
"""Draw the original Rabbit Mask artwork and build the macOS icon.

The checked-in resources in Resources/ are the build inputs. Run this script
only when changing the artwork:

    python3 scripts/generate_icons.py
"""

from __future__ import annotations

import math
import subprocess
import tempfile
from pathlib import Path

import numpy as np
from PIL import Image, ImageChops, ImageDraw, ImageFilter


ROOT = Path(__file__).resolve().parent.parent
RESOURCES = ROOT / "Resources"
DESIGN_SIZE = 1024
SUPERSAMPLE = 3
CANVAS = DESIGN_SIZE * SUPERSAMPLE

TILE_BOUNDS = (82, 82, 860, 860)
TILE_RADIUS = 196
RABBIT_IVORY_TOP = (255, 250, 238)
RABBIT_IVORY_BOTTOM = (220, 205, 183)


def s(value: float) -> int:
    return int(round(value * SUPERSAMPLE))


def blank() -> Image.Image:
    return Image.new("RGBA", (CANVAS, CANVAS), (0, 0, 0, 0))


def vertical_gradient(top: tuple[int, int, int], bottom: tuple[int, int, int], size: int = DESIGN_SIZE) -> Image.Image:
    ramp = np.linspace(0.0, 1.0, size, dtype=np.float32)[:, None]
    top_pixels = np.asarray(top, dtype=np.float32)[None, :]
    bottom_pixels = np.asarray(bottom, dtype=np.float32)[None, :]
    columns = top_pixels * (1.0 - ramp) + bottom_pixels * ramp
    pixels = np.repeat(columns[:, None, :], size, axis=1).astype(np.uint8)
    return Image.fromarray(pixels, "RGB").resize((CANVAS, CANVAS), Image.Resampling.BICUBIC)


def radial_layer(center: tuple[float, float], radius: float, color: tuple[int, int, int], strength: float) -> Image.Image:
    coordinates = np.arange(DESIGN_SIZE, dtype=np.float32)
    x, y = np.meshgrid(coordinates, coordinates)
    distance = np.sqrt((x - center[0]) ** 2 + (y - center[1]) ** 2) / radius
    alpha = np.clip(1.0 - distance, 0.0, 1.0) ** 2.0 * strength
    pixels = np.zeros((DESIGN_SIZE, DESIGN_SIZE, 4), dtype=np.uint8)
    pixels[..., 0:3] = color
    pixels[..., 3] = np.clip(alpha * 255.0, 0.0, 255.0).astype(np.uint8)
    return Image.fromarray(pixels, "RGBA").resize((CANVAS, CANVAS), Image.Resampling.BICUBIC)


def rounded_mask(bounds: tuple[int, int, int, int], radius: int, offset_y: int = 0) -> Image.Image:
    x, y, width, height = bounds
    mask = Image.new("L", (CANVAS, CANVAS), 0)
    draw = ImageDraw.Draw(mask)
    draw.rounded_rectangle(
        (s(x), s(y + offset_y), s(x + width), s(y + height)),
        radius=s(radius),
        fill=255,
    )
    return mask


def ellipse_mask(center: tuple[float, float], width: float, height: float, angle: float = 0.0) -> Image.Image:
    center_x, center_y = s(center[0]), s(center[1])
    half_width, half_height = s(width / 2.0), s(height / 2.0)
    mask = Image.new("L", (CANVAS, CANVAS), 0)
    draw = ImageDraw.Draw(mask)
    draw.ellipse(
        (center_x - half_width, center_y - half_height, center_x + half_width, center_y + half_height),
        fill=255,
    )
    if angle:
        mask = mask.rotate(
            angle,
            resample=Image.Resampling.BICUBIC,
            center=(center_x, center_y),
        )
    return mask


def apply_mask(image: Image.Image, mask: Image.Image) -> Image.Image:
    result = image.copy()
    result.putalpha(ImageChops.multiply(result.getchannel("A"), mask))
    return result


def solid(color: tuple[int, int, int], alpha: int = 255) -> Image.Image:
    return Image.new("RGBA", (CANVAS, CANVAS), (*color, alpha))


def shift(mask: Image.Image, offset_x: int, offset_y: int) -> Image.Image:
    return ImageChops.offset(mask, s(offset_x), s(offset_y))


def cover_top(x: float) -> float:
    normalized = (x - 512.0) / 430.0
    return 641.0 + 82.0 * normalized * normalized


def draw_cover_mask() -> Image.Image:
    points = []
    for x in range(60, 966, 2):
        points.append((s(x), s(cover_top(float(x)))))
    points.extend([(s(966), s(990)), (s(60), s(990))])
    mask = Image.new("L", (CANVAS, CANVAS), 0)
    ImageDraw.Draw(mask).polygon(points, fill=255)
    return mask


def draw_inner_ear(target: Image.Image, center: tuple[float, float], width: float, height: float, angle: float, silhouette: Image.Image) -> None:
    mask = ImageChops.multiply(ellipse_mask(center, width, height, angle), silhouette)
    mask = mask.filter(ImageFilter.GaussianBlur(s(1.2)))
    target.alpha_composite(apply_mask(solid((205, 176, 148), 150), mask))


def draw_eye(target: Image.Image, center: tuple[float, float]) -> None:
    draw = ImageDraw.Draw(target)
    cx, cy = s(center[0]), s(center[1])
    half_width, half_height = s(17), s(22)
    draw.ellipse((cx - half_width, cy - half_height, cx + half_width, cy + half_height), fill=(15, 32, 29, 255))
    highlight = s(5.5)
    hx, hy = s(center[0] - 6.0), s(center[1] - 8.0)
    draw.ellipse((hx - highlight, hy - highlight, hx + highlight, hy + highlight), fill=(255, 248, 232, 230))
    hx, hy = s(center[0] + 7.0), s(center[1] + 8.0)
    highlight = s(2.4)
    draw.ellipse((hx - highlight, hy - highlight, hx + highlight, hy + highlight), fill=(255, 248, 232, 170))


def draw_paws(content: Image.Image, tile_mask: Image.Image) -> None:
    for center_x, angle in ((342, -5), (682, 5)):
        center = (center_x, 678)
        mask = ellipse_mask(center, 124, 88, angle)

        shadow_mask = shift(mask, 0, 9).filter(ImageFilter.GaussianBlur(s(5.0)))
        shadow_mask = ImageChops.multiply(shadow_mask, tile_mask)
        content.alpha_composite(apply_mask(solid((0, 0, 0), 120), shadow_mask))

        paw = apply_mask(
            vertical_gradient((255, 250, 238), (222, 208, 185)).convert("RGBA"),
            mask,
        )
        content.alpha_composite(paw)

        toes = blank()
        toe_draw = ImageDraw.Draw(toes)
        for offset in (-20, 20):
            x = s(center_x + offset)
            toe_draw.line(
                [(x, s(center[1] - 6)), (x - s(offset * 0.12), s(center[1] + 23))],
                fill=(154, 132, 108, 145),
                width=s(4.0),
            )
        toes = apply_mask(toes, ImageChops.multiply(mask, tile_mask))
        content.alpha_composite(toes)


def make_icon() -> tuple[Image.Image, Image.Image]:
    tile_mask = rounded_mask(TILE_BOUNDS, TILE_RADIUS)
    x, y, width, height = TILE_BOUNDS

    background = vertical_gradient((12, 35, 32), (2, 7, 8)).convert("RGBA")
    background = Image.alpha_composite(
        background,
        radial_layer((520, 470), 510, (32, 91, 76), 0.44),
    )
    content = background

    ring = blank()
    ring_draw = ImageDraw.Draw(ring)
    ring_draw.ellipse(
        (s(207), s(168), s(817), s(778)),
        outline=(119, 158, 142, 49),
        width=s(3.0),
    )
    content.alpha_composite(apply_mask(ring, tile_mask))

    ears = ImageChops.lighter(
        ellipse_mask((407, 388), 184, 535, 10),
        ellipse_mask((617, 388), 184, 535, -10),
    )
    head = ellipse_mask((512, 616), 438, 394)
    silhouette = ImageChops.lighter(ears, head)

    # A soft shadow gives the ears and cheeks depth without outlining them.
    rabbit_shadow_mask = shift(silhouette, 0, 22).filter(ImageFilter.GaussianBlur(s(15.0)))
    rabbit_shadow_mask = ImageChops.multiply(rabbit_shadow_mask, tile_mask)
    content.alpha_composite(apply_mask(solid((0, 0, 0), 110), rabbit_shadow_mask))

    rabbit_fill = vertical_gradient(RABBIT_IVORY_TOP, RABBIT_IVORY_BOTTOM).convert("RGBA")
    rabbit_fill = Image.alpha_composite(
        rabbit_fill,
        radial_layer((438, 468), 360, (255, 250, 233), 0.20),
    )
    rabbit = apply_mask(rabbit_fill, silhouette)
    content.alpha_composite(rabbit)

    draw_inner_ear(content, (414, 368), 86, 360, 10, silhouette)
    draw_inner_ear(content, (610, 368), 86, 360, -10, silhouette)

    draw_eye(content, (441, 569))
    draw_eye(content, (583, 569))
    ImageDraw.Draw(content).ellipse(
        (s(494), s(606), s(530), s(633)),
        fill=(122, 91, 76, 255),
    )
    ImageDraw.Draw(content).ellipse(
        (s(501), s(608), s(516), s(614)),
        fill=(164, 132, 111, 135),
    )

    cover_mask = ImageChops.multiply(draw_cover_mask(), tile_mask)
    cover_shadow_mask = shift(cover_mask, 0, -7).filter(ImageFilter.GaussianBlur(s(11.0)))
    cover_shadow_mask = ImageChops.multiply(cover_shadow_mask, tile_mask)
    content.alpha_composite(apply_mask(solid((0, 0, 0), 105), cover_shadow_mask))

    cover_fill = vertical_gradient((20, 64, 56), (3, 13, 14)).convert("RGBA")
    cover_fill = Image.alpha_composite(
        cover_fill,
        radial_layer((525, 688), 325, (25, 78, 66), 0.42),
    )
    content.alpha_composite(apply_mask(cover_fill, cover_mask))

    rim = blank()
    rim_draw = ImageDraw.Draw(rim)
    rim_points = [(s(x_value), s(cover_top(float(x_value)))) for x_value in range(60, 967, 2)]
    rim_draw.line(rim_points, fill=(134, 173, 155, 153), width=s(4.0), joint="curve")
    content.alpha_composite(apply_mask(rim, tile_mask))

    draw_paws(content, tile_mask)

    border = blank()
    border_draw = ImageDraw.Draw(border)
    border_draw.rounded_rectangle(
        (s(x), s(y), s(x + width), s(y + height)),
        radius=s(TILE_RADIUS),
        outline=(159, 188, 172, 76),
        width=s(2.5),
    )
    content.alpha_composite(border)

    content.putalpha(ImageChops.multiply(content.getchannel("A"), tile_mask))

    outer_shadow_mask = rounded_mask(TILE_BOUNDS, TILE_RADIUS, offset_y=24).filter(
        ImageFilter.GaussianBlur(s(22.0))
    )
    icon = blank()
    icon.alpha_composite(apply_mask(solid((0, 0, 0), 92), outer_shadow_mask))
    icon.alpha_composite(content)
    icon = icon.resize((DESIGN_SIZE, DESIGN_SIZE), Image.Resampling.LANCZOS)

    # A single-colour silhouette for the in-app mask; eyes become cut-outs.
    mark_mask = silhouette.copy()
    mark_draw = ImageDraw.Draw(mark_mask)
    for eye_x in (441, 583):
        cx, cy = s(eye_x), s(569)
        mark_draw.ellipse((cx - s(20), cy - s(26), cx + s(20), cy + s(26)), fill=0)
    bounds = mark_mask.getbbox()
    mark_mask = mark_mask.crop(bounds)
    mark_mask.thumbnail((s(472), s(472)), Image.Resampling.LANCZOS)
    mark = Image.new("RGBA", (512, 512), (0, 0, 0, 0))
    mark_mask = mark_mask.resize((round(mark_mask.width / SUPERSAMPLE), round(mark_mask.height / SUPERSAMPLE)), Image.Resampling.LANCZOS)
    offset = ((512 - mark_mask.width) // 2, (512 - mark_mask.height) // 2)
    ink = Image.new("RGBA", mark_mask.size, (255, 255, 255, 255))
    ink.putalpha(mark_mask)
    mark.alpha_composite(ink, offset)
    return icon, mark


def write_iconset(icon: Image.Image, directory: Path) -> None:
    directory.mkdir(parents=True, exist_ok=True)
    entries = {
        "icon_16x16.png": 16,
        "icon_16x16@2x.png": 32,
        "icon_32x32.png": 32,
        "icon_32x32@2x.png": 64,
        "icon_128x128.png": 128,
        "icon_128x128@2x.png": 256,
        "icon_256x256.png": 256,
        "icon_256x256@2x.png": 512,
        "icon_512x512.png": 512,
        "icon_512x512@2x.png": 1024,
    }
    for filename, size in entries.items():
        icon.resize((size, size), Image.Resampling.LANCZOS).save(directory / filename)


def main() -> None:
    RESOURCES.mkdir(parents=True, exist_ok=True)
    icon, mark = make_icon()
    icon.save(RESOURCES / "AppIcon-1024.png")
    mark.save(RESOURCES / "RabbitMark.png")

    with tempfile.TemporaryDirectory(prefix="rabbitmask-icon-") as temporary:
        iconset = Path(temporary) / "AppIcon.iconset"
        write_iconset(icon, iconset)
        subprocess.run(
            ["/usr/bin/iconutil", "-c", "icns", str(iconset), "-o", str(RESOURCES / "AppIcon.icns")],
            check=True,
            cwd=ROOT,
        )
    print(f"已生成：{RESOURCES / 'AppIcon.icns'}")
    print(f"已生成：{RESOURCES / 'RabbitMark.png'}")
    print(f"已生成：{RESOURCES / 'AppIcon-1024.png'}")


if __name__ == "__main__":
    main()
