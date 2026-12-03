# /// script
# requires-python = ">=3.11"
# dependencies = ["pyte>=0.8", "pillow>=11"]
# ///
"""Capture the actual terminal editor for private visual inspection."""
import fcntl
import os
from pathlib import Path
import pty
import select
import struct
import subprocess
import termios
import time
from functools import lru_cache

from PIL import Image, ImageDraw, ImageFont
import pyte

FONT_PATH = "/usr/share/fonts/truetype/dejavu/DejaVuSansMono.ttf"
FONT = ImageFont.truetype(FONT_PATH, 18)
ANSI = {"black": "000000", "red": "cc6666", "green": "b5bd68", "brown": "f0c674",
        "blue": "81a2be", "magenta": "b294bb", "cyan": "8abeb7", "white": "c5c8c6",
        "brightblack": "666666", "brightwhite": "ffffff"}


@lru_cache(maxsize=4096)
def glyph(data, foreground, background, reverse):
    fg = "#" + ANSI.get(foreground, foreground) if foreground != "default" else "#bcbcbc"
    bg = "#" + ANSI.get(background, background) if background != "default" else "#1c1c1c"
    if reverse:
        fg, bg = bg, fg
    tile = Image.new("RGB", (11, 25), bg)
    ImageDraw.Draw(tile).text((0, 2), data, font=FONT, fill=fg)
    return tile


def terminal_image(screen):
    image = Image.new("RGB", (screen.columns * 11, screen.lines * 25), "#1c1c1c")
    for row in range(screen.lines):
        for col in range(screen.columns):
            char = screen.buffer[row][col]
            image.paste(glyph(char.data, char.fg, char.bg, char.reverse), (col * 11, row * 25))
    return image


def capture(binary, destination, columns, rows, variant):
    master, slave = pty.openpty()
    fcntl.ioctl(slave, termios.TIOCSWINSZ, struct.pack("HHHH", rows, columns, 0, 0))
    env = dict(os.environ, TERM="xterm-256color", NVIM_NOTTYFAST="1", RV_PREVIEW_VARIANT=variant)
    process = subprocess.Popen(
        [binary, "-u", "NONE", "--cmd", "set rtp+=.", "-c", "luafile tests/preview.lua"],
        stdin=slave, stdout=slave, stderr=slave, env=env, start_new_session=True,
        cwd=Path(__file__).resolve().parents[1],
    )
    os.close(slave)
    screen = pyte.Screen(columns, rows)
    stream = pyte.ByteStream(screen)
    deadline = time.monotonic() + 1.5
    while time.monotonic() < deadline:
        if select.select([master], [], [], 0.1)[0]:
            stream.feed(os.read(master, 65536))
    destination.mkdir(parents=True, exist_ok=True)
    terminal_image(screen).save(destination / f"{variant}-{columns}.png")
    (destination / f"{variant}-{columns}.txt").write_text("\n".join(screen.display))
    os.write(master, b"\x1b:qa!\r")
    try:
        process.wait(timeout=3)
    except subprocess.TimeoutExpired:
        process.terminate()
        process.wait(timeout=3)
    os.close(master)


if __name__ == "__main__":
    import sys
    for columns, rows, variant in [(120, 34, "root"), (80, 24, "nested"), (40, 16, "root"), (70, 20, "text")]:
        capture(sys.argv[1], Path(sys.argv[2]), columns, rows, variant)
