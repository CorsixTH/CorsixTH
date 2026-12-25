#!/usr/bin/env python3
"""Download Google Material Icons and recolor them for CorsixTH."""

import argparse
import io
import sys
import urllib.error
import urllib.request
from pathlib import Path

from PIL import Image

RAW_BASE = 'https://raw.githubusercontent.com/google/material-design-icons/master/png'

CATEGORIES = [
    'action',
    'alert',
    'av',
    'communication',
    'content',
    'device',
    'editor',
    'file',
    'hardware',
    'home',
    'image',
    'maps',
    'navigation',
    'notification',
    'places',
    'search',
    'social',
    'toggle',
]

DEFAULT_COLOR = (170, 48, 0)


def icon_url(name: str, category: str) -> str:
    return f'{RAW_BASE}/{category}/{name}/materialicons/48dp/2x/baseline_{name}_black_48dp.png'


def resolve_category(name: str) -> str:
    for category in CATEGORIES:
        request = urllib.request.Request(
            icon_url(name, category), method='HEAD')
        try:
            urllib.request.urlopen(request, timeout=30)
        except urllib.error.HTTPError:
            continue
        return category
    raise ValueError(f'icon {name!r} not found')


def download(name: str, category: str | None = None) -> Image.Image:
    if category is None:
        category = resolve_category(name)

    request = urllib.request.Request(icon_url(name, category))
    with urllib.request.urlopen(request, timeout=60) as response:
        data = response.read()

    img = Image.open(io.BytesIO(data))
    img.load()
    return img.convert('RGBA')


def recolor(img: Image.Image, color: tuple[int, int, int]) -> Image.Image:
    """Set every pixel of `img` to `color`, keeping only the alpha.

    Fully transparent pixels must carry the icon RGB as well: the engine
    samples textures with straight (non-premultiplied) alpha linear
    filtering, so any other RGB under alpha 0 bleeds into the scaled edges.
    """
    out = Image.new('RGBA', img.size, color + (255,))
    out.putalpha(img.getchannel('A'))
    return out


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        description='Download Material Icons and recolor them for CorsixTH.')
    parser.add_argument(
        '-c', '--color', type=int, nargs=3, metavar=('R', 'G', 'B'),
        default=DEFAULT_COLOR, help='icon RGB color (default: %(default)s)')
    parser.add_argument(
        '-f', '--force', action='store_true', help='overwrite existing files')
    parser.add_argument(
        'icons', nargs='+', metavar='SPEC', help='Icon name(s)')
    args = parser.parse_args(argv)

    force: bool = args.force
    r, g, b = args.color
    color: tuple[int, int, int] = (r, g, b)
    icons: list[str] = args.icons

    failures = 0
    for name in icons:
        target = Path(f'{name}.png')
        if target.exists() and not force:
            print(f'skip {target} (exists, use -f to overwrite)')
            continue

        try:
            img = recolor(download(name), color)
            img.save(target)
            print(f'downloaded {target}')
        except (ValueError, OSError, urllib.error.URLError) as exc:
            print(f'error: {name}: {exc}', file=sys.stderr)
            failures += 1

    return 1 if failures else 0


if __name__ == '__main__':
    sys.exit(main())
