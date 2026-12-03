# /// script
# requires-python = ">=3.11"
# dependencies = ["pyte>=0.8", "pillow>=11", "imageio-ffmpeg>=0.6"]
# ///
"""Record real editor keystrokes with a visible key history and chapter captions."""
import fcntl
import json
import os
from pathlib import Path
import pty
import select
import struct
import subprocess
import tempfile
import termios
import time

import imageio_ffmpeg
from PIL import Image, ImageDraw, ImageFont
import pyte

from capture import FONT_PATH, terminal_image


def record(binary, output, evidence):
    project = Path(__file__).resolve().parents[1]
    columns, rows, fps = 100, 26, 12
    width, height = columns * 11, rows * 25 + 170
    master, slave = pty.openpty()
    fcntl.ioctl(slave, termios.TIOCSWINSZ, struct.pack("HHHH", rows, columns, 0, 0))
    workspace = tempfile.TemporaryDirectory(prefix="recursive-vim-demo-")
    process = subprocess.Popen(
        [binary, "-u", "NONE", "--cmd", f"set rtp+={project}",
         "-c", "set termguicolors laststatus=2 noshowmode noruler noshowcmd",
         "-c", "colorscheme habamax", "-c", "lua require('recursive_vim').setup()", "-c", "RecursiveVim",
         "-c", "lua assert(vim.bo.filetype == 'recursive-vim'); vim.fn.writefile({'ready'}, 'ready')"],
        stdin=slave, stdout=slave, stderr=slave, cwd=workspace.name,
        env=dict(os.environ, TERM="xterm-256color", NVIM_NOTTYFAST="1"), start_new_session=True,
    )
    os.close(slave)
    screen, history, chapters = pyte.Screen(columns, rows), [], []
    stream = pyte.ByteStream(screen)
    heading, explanation = "Recursive Vim Demo", "Real Neovim. Every action is driven by the keys shown below."
    font = ImageFont.truetype(FONT_PATH, 21)
    small = ImageFont.truetype(FONT_PATH, 17)
    output.parent.mkdir(parents=True, exist_ok=True)
    evidence.mkdir(parents=True, exist_ok=True)
    encoder = subprocess.Popen(
        [imageio_ffmpeg.get_ffmpeg_exe(), "-y", "-loglevel", "error", "-f", "rawvideo",
         "-pixel_format", "rgb24", "-video_size", f"{width}x{height}", "-framerate", str(fps),
         "-i", "-", "-an", "-c:v", "libx264", "-preset", "fast", "-crf", "19",
         "-pix_fmt", "yuv420p", "-movflags", "+faststart", str(output)], stdin=subprocess.PIPE,
    )
    count = 0
    latest = None

    def drain(timeout=0):
        while select.select([master], [], [], timeout)[0]:
            stream.feed(os.read(master, 65536))
            timeout = 0

    def frame():
        nonlocal count, latest
        drain()
        image = Image.new("RGB", (width, height), "#121212")
        image.paste(terminal_image(screen), (0, 50))
        draw = ImageDraw.Draw(image)
        draw.text((20, 10), heading, font=font, fill="#e7e7e7")
        draw.line((0, 49, width, 49), fill="#333333")
        draw.text((20, rows * 25 + 64), explanation, font=small, fill="#bbbbbb")
        x, y = 20, rows * 25 + 100
        for index, token in enumerate(history[-12:]):
            label = token.replace(" ", "·")
            token_width = int(draw.textlength(label, font=font)) + 20
            if x + token_width > width - 20:
                x, y = 20, y + 34
            if y + 30 > height:
                break
            active = index == len(history[-12:]) - 1
            draw.rectangle((x, y, x + token_width, y + 29), fill="#d5d5d5" if active else "#282828")
            draw.text((x + 10, y), label, font=font, fill="#121212" if active else "#bcbcbc")
            x += token_width + 8
        if not screen.cursor.hidden:
            x, y = screen.cursor.x * 11, 50 + screen.cursor.y * 25
            draw.rectangle((x, y + 23, x + 10, y + 24), fill="#eeeeee")
        encoder.stdin.write(image.tobytes())
        latest, count = image, count + 1

    def hold(seconds):
        for _ in range(round(seconds * fps)):
            frame()
            time.sleep(1 / fps)

    def press(label, data=None, pause=0.45):
        history.append(label)
        os.write(master, (data if data is not None else label).encode())
        hold(pause)

    def type_text(value):
        history.append("")
        for char in value:
            history[-1] += char
            os.write(master, char.encode())
            hold(1 / fps)

    def chapter(title, description):
        nonlocal heading, explanation, history
        if latest is not None:
            latest.save(evidence / f"chapter-{len(chapters):02}.png")
        heading, explanation, history = title, description, []
        chapters.append({"title": title, "seconds": round(count / fps, 2)})
        print(title, flush=True)
        hold(0.7)

    try:
        deadline = time.monotonic() + 5
        while not (Path(workspace.name) / 'ready').exists() and time.monotonic() < deadline:
            drain(0.1)
        assert (Path(workspace.name) / 'ready').exists(), 'Editor did not initialize'
        drain()
        chapter("Edit Inline", "i edits a cell. Esc returns to cell navigation.")
        press("i"); type_text("work"); press("Esc", "\x1b"); hold(1)
        chapter("Focus Same Cell", "Enter focuses the cell. Editing here changes the same text.")
        press("Enter", "\r"); press("a"); type_text(" notes"); press("Esc", "\x1b"); hold(1)
        press("Esc", "\x1b"); hold(1)
        chapter("Create Subsheet", "Writing another position promotes the text cell to a sheet.")
        press("Enter", "\r"); press("l"); press("i"); type_text("next step"); press("Esc", "\x1b"); hold(1)
        press("Esc", "\x1b"); hold(1)
        chapter("Name Subsheet", "From the parent, i edits the sheet name. Its text has a distinct color.")
        press("i"); type_text("Project notes"); press("Esc", "\x1b"); hold(1.5)
        press("Enter", "\r"); hold(1.5)
        chapter("Nest Another Sheet", "The same interaction works recursively. The status bar preserves the path.")
        press("l"); press("Enter", "\r"); press("j"); press("i"); type_text("review"); press("Esc", "\x1b")
        press("Esc", "\x1b"); press("i"); type_text("Action notes"); press("Esc", "\x1b")
        press("Enter", "\r"); hold(2)
        chapter("Return To Parent", "Each Esc returns one level and restores the parent selection.")
        press("Esc", "\x1b"); hold(0.7); press("Esc", "\x1b"); hold(1)
        chapter("Explore Blank Space", "Empty navigation is temporary. Only populated positions are saved.")
        press("5j", pause=0.7); press("5l", pause=0.7); press("gg0", pause=0.7)
        chapter("Insert New Cells", "o inserts a row below. O inserts a column to the right.")
        press("o"); type_text("Reading"); press("Esc", "\x1b")
        press("O"); type_text("Queued"); press("jj", "jj", pause=0.8); hold(1)
        chapter("Undo And Redo", "One undo reverses the insertion and its text together.")
        press("u", pause=1.2); press("Ctrl-r", "\x12", pause=1.2)
        chapter("Save And Reopen", "The saved document retains every nested sheet and its name.")
        type_text(":w demo.rsheet"); press("Enter", "\r", pause=1)
        type_text(":bwipeout"); press("Enter", "\r", pause=0.7)
        type_text(":RecursiveVim demo.rsheet"); press("Enter", "\r", pause=1)
        press("Enter", "\r"); press("l"); press("Enter", "\r"); hold(2)
        latest.save(evidence / "final-frame.png")
        root = json.loads((Path(workspace.name) / "demo.rsheet").read_text())["root"]
        assert root["cells"]["1:1"]["name"] == "Project notes"
        assert root["cells"]["1:1"]["cells"]["1:2"]["name"] == "Action notes"
        assert root["cells"]["2:2"]["text"] == "Queued"
        (evidence / "chapters.json").write_text(json.dumps(chapters, indent=2))
        print(f"Recorded {count / fps:.1f} seconds", flush=True)
    finally:
        encoder.stdin.close()
        encoder.wait(timeout=30)
        os.write(master, b"\x1b:qa!\r")
        try:
            process.wait(timeout=3)
        except subprocess.TimeoutExpired:
            process.terminate()
            process.wait(timeout=3)
        os.close(master)
        workspace.cleanup()
    assert encoder.returncode == 0, "Video encoding failed"


if __name__ == "__main__":
    import sys
    record(sys.argv[1], Path(sys.argv[2]), Path(sys.argv[3]))
