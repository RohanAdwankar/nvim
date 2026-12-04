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
    workspace = tempfile.TemporaryDirectory(prefix="recursive-vim-demo-", dir="/tmp")
    socket = str(Path(workspace.name) / "editor.sock")
    process = subprocess.Popen(
        [binary, "-u", "NONE", "--listen", socket, "--cmd", f"set rtp+={project}",
         "-c", "set termguicolors laststatus=2 noshowmode noruler noshowcmd",
         "-c", "colorscheme habamax", "-c", "lua require('recursive_vim').setup(); _G.recursive_vim_demo = require('recursive_vim').open()",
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
    observations, events = [], []

    def checkpoint(title):
        lua = """(function()
          local session = _G.recursive_vim_demo
          local valid = vim.api.nvim_buf_is_valid(session.buf)
          return vim.json.encode({
            root = valid and session.root or vim.NIL,
            frames = valid and session.frames or vim.NIL,
            lines = vim.api.nvim_buf_get_lines(0, 0, -1, false),
            status = vim.api.nvim_eval_statusline(vim.wo.statusline, {maxwidth=160}).str,
            mode = vim.api.nvim_get_mode().mode,
            colors = {
              sheet = vim.api.nvim_get_hl(0, {name='RecursiveVimSheet', link=false}),
              normal = vim.api.nvim_get_hl(0, {name='Normal', link=false}),
            },
          })
        end)()"""
        expression = f"luaeval({json.dumps(lua)})"
        result = subprocess.run([binary, "--server", socket, "--remote-expr", expression], capture_output=True, text=True, check=True, timeout=5)
        observation = json.loads(result.stdout)
        observation.update(title=title, seconds=round(count / fps, 2), key_events=len(events))
        observations.append(observation)
        stem = title.lower().replace(" ", "-")
        latest.save(evidence / f"{stem}.png")
        (evidence / "acceptance.json").write_text(json.dumps(observations, indent=2, ensure_ascii=False))
        return observation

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
        events.append({"seconds": round(count / fps, 2), "label": label, "input": data if data is not None else label})
        os.write(master, (data if data is not None else label).encode())
        hold(pause)

    def type_text(value):
        events.append({"seconds": round(count / fps, 2), "label": "text", "input": value})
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
        inline = checkpoint("Inline Result")
        assert inline["root"]["cells"]["1:1"] == {"kind": "text", "text": "work"}
        chapter("Focus Same Cell", "Enter focuses the cell. Editing here changes the same text.")
        press("Enter", "\r"); press("A"); type_text(" notes"); press("Esc", "\x1b"); hold(1)
        focused = checkpoint("Focused Result")
        assert focused["lines"] == ["work notes"]
        press("s"); press("Esc", "\x1b"); hold(1)
        focused = checkpoint("Committed Text")
        assert focused["root"]["cells"]["1:1"] == {"kind": "text", "text": "work notes"}
        chapter("Create Subsheet", "Writing another position promotes the text cell to a sheet.")
        press("Enter", "\r"); press("Right", "\x1b[C")
        temporary = checkpoint("Temporary Column")
        assert temporary["lines"][0].split() == ["A", "B"] and len(temporary["lines"]) == 2
        assert temporary["root"] == focused["root"]
        press("i"); type_text("next step"); press("Esc", "\x1b"); hold(1)
        promoted = checkpoint("Promoted Content")
        sheet = promoted["root"]["cells"]["1:1"]
        assert sheet["kind"] == "sheet" and "text" not in sheet
        assert sheet["cells"]["1:1"]["text"] == "work notes" and sheet["cells"]["1:2"]["text"] == "next step"
        press("Esc", "\x1b"); hold(1)
        parent = checkpoint("Parent Label")
        assert parent["lines"][0].split() == ["A"] and len(parent["lines"]) == 2
        assert "work notes" not in parent["lines"][1] and "next step" not in parent["lines"][1]
        chapter("Name Subsheet", "From the parent, i edits the sheet name. Its text has a distinct color.")
        press("i"); type_text("Project notes"); press("Esc", "\x1b"); hold(1.5)
        named = checkpoint("Named Sheet")
        assert named["root"]["cells"]["1:1"]["cells"] == sheet["cells"]
        assert named["root"]["cells"]["1:1"]["name"] == "Project notes"
        assert named["colors"]["sheet"]["fg"] != named["colors"]["normal"]["fg"]
        press("Enter", "\r"); hold(1.5)
        chapter("Nest Another Sheet", "The same interaction works recursively. The status bar preserves the path.")
        press("l"); press("Enter", "\r"); press("Down", "\x1b[B"); press("i"); type_text("review"); press("Esc", "\x1b")
        press("Esc", "\x1b"); press("i"); type_text("Action notes"); press("Esc", "\x1b")
        press("Enter", "\r"); hold(2)
        nested = checkpoint("Nested Path")
        assert "root > A1 Project notes > B1 Action notes" in nested["status"]
        chapter("Return To Parent", "Grid Escape returns one level and restores the parent selection.")
        press("Esc", "\x1b"); hold(0.7)
        restored = checkpoint("Parent Position")
        assert restored["frames"][-1]["row"] == 1 and restored["frames"][-1]["col"] == 2
        press("Esc", "\x1b"); hold(1)
        chapter("Explore Blank Space", "Empty navigation is temporary. Only populated positions are saved.")
        press("5j", pause=0.7); press("5l", pause=0.7)
        blank = checkpoint("Temporary Navigation")
        assert blank["root"] == nested["root"]
        press("gg0", pause=0.7)
        contracted = checkpoint("Contracted Edges")
        assert contracted["lines"][0].split() == ["A"] and len(contracted["lines"]) == 2
        chapter("Insert New Cells", "]r inserts a row below. ]c inserts a column to the right.")
        press("]r"); type_text("Reading"); press("Esc", "\x1b")
        press("]c"); type_text("Queued"); press("jj", "jj", pause=0.8); hold(1)
        inserted = checkpoint("Inserted Cells")
        assert inserted["mode"] == "n" and inserted["root"]["cells"]["2:2"]["text"] == "Queued"
        chapter("Undo And Redo", "One undo reverses the insertion and its text together.")
        press("u", pause=1.2)
        undone = checkpoint("Undo Result")
        assert "2:2" not in undone["root"]["cells"]
        press("Ctrl-r", "\x12", pause=1.2)
        redone = checkpoint("Redo Result")
        assert redone["root"] == inserted["root"]
        chapter("Save And Reopen", "The saved document retains every nested sheet and its name.")
        type_text(":w demo.rsheet"); press("Enter", "\r", pause=1)
        type_text(":bwipeout"); press("Enter", "\r", pause=0.7)
        type_text(":sheet demo.rsheet"); press("Enter", "\r", pause=1)
        press("Enter", "\r"); press("l"); press("Enter", "\r"); hold(2)
        reopened = checkpoint("Reopened Content")
        assert "root > A1 Project notes > B1 Action notes" in reopened["status"]
        assert reopened["lines"][0].split() == ["A"] and len(reopened["lines"]) == 3
        latest.save(evidence / "final-frame.png")
        root = json.loads((Path(workspace.name) / "demo.rsheet").read_text())["root"]
        assert root == inserted["root"]
        assert root["cells"]["1:1"]["name"] == "Project notes"
        assert root["cells"]["1:1"]["cells"]["1:2"]["name"] == "Action notes"
        assert root["cells"]["2:2"]["text"] == "Queued"
        (evidence / "chapters.json").write_text(json.dumps(chapters, indent=2))
        print(f"Recorded {count / fps:.1f} seconds", flush=True)
    finally:
        (evidence / "keys.json").write_text(json.dumps(events, indent=2))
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
