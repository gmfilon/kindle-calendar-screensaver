"""LAN-only list editor and Kindle screensaver PNG endpoint."""
import calendar
import os
import sqlite3
import sys
from contextlib import closing
from datetime import datetime
from io import BytesIO
from pathlib import Path
from zoneinfo import ZoneInfo

from flask import Flask, Response, jsonify, request, send_file
from PIL import Image, ImageDraw, ImageFont


APP_DIR = Path(__file__).resolve().parent
PROJECT_DIR = APP_DIR if (APP_DIR / "src").is_dir() else APP_DIR.parent
sys.path.insert(0, str(PROJECT_DIR / "src"))
FONT_DIR = PROJECT_DIR / "assets" / "fonts"
from kindle_calendar.generator import render as render_calendar_only
DATABASE_PATH = os.environ.get("DATABASE_PATH", "/data/calendar.sqlite3")
ZONE = ZoneInfo("America/Argentina/Buenos_Aires")
WIDTH, HEIGHT = 1696, 1272
MONTHS = ("", "ENERO", "FEBRERO", "MARZO", "ABRIL", "MAYO", "JUNIO",
          "JULIO", "AGOSTO", "SEPTIEMBRE", "OCTUBRE", "NOVIEMBRE", "DICIEMBRE")
WEEKDAYS = ("LUNES", "MARTES", "MIÉRCOLES", "JUEVES", "VIERNES", "SÁBADO", "DOMINGO")
MAX_ITEMS = 10
MAX_ITEM_LENGTH = 64

app = Flask(__name__)
app.config["MAX_CONTENT_LENGTH"] = 16 * 1024


def connect_db():
    connection = sqlite3.connect(DATABASE_PATH, timeout=5)
    connection.row_factory = sqlite3.Row
    return connection


def initialize_db():
    Path(DATABASE_PATH).parent.mkdir(parents=True, exist_ok=True)
    with closing(connect_db()) as db:
        with db:
            db.execute("""CREATE TABLE IF NOT EXISTS settings (
                id INTEGER PRIMARY KEY CHECK (id = 1), enabled INTEGER NOT NULL DEFAULT 0
            )""")
            db.execute("INSERT OR IGNORE INTO settings (id, enabled) VALUES (1, 0)")
            db.execute("""CREATE TABLE IF NOT EXISTS items (
                position INTEGER PRIMARY KEY, text TEXT NOT NULL
            )""")


def read_config():
    with closing(connect_db()) as db:
        settings = db.execute("SELECT enabled FROM settings WHERE id = 1").fetchone()
        items = db.execute("SELECT text FROM items ORDER BY position").fetchall()
    return {"enabled": bool(settings["enabled"]), "items": [row["text"] for row in items]}


def save_config(config):
    if not isinstance(config, dict) or type(config.get("enabled")) is not bool:
        raise ValueError("enabled debe ser true o false")
    items = config.get("items")
    if not isinstance(items, list) or len(items) > MAX_ITEMS:
        raise ValueError(f"items debe ser una lista de hasta {MAX_ITEMS} elementos")
    clean_items = []
    for item in items:
        if not isinstance(item, str):
            raise ValueError("Cada elemento debe ser texto")
        item = item.strip()
        if not item:
            raise ValueError("Los elementos no pueden estar vacíos")
        if len(item) > MAX_ITEM_LENGTH:
            raise ValueError(f"Cada elemento admite hasta {MAX_ITEM_LENGTH} caracteres")
        clean_items.append(item)

    display_font = font_for_item_count(len(clean_items))
    measure_draw = ImageDraw.Draw(Image.new("L", (1, 1)))
    for item in clean_items:
        if len(wrap_text(measure_draw, item, display_font, 660)) > 2:
            raise ValueError("Cada elemento debe caber en un máximo de dos renglones")

    with closing(connect_db()) as db:
        with db:
            db.execute("BEGIN IMMEDIATE")
            db.execute("UPDATE settings SET enabled = ? WHERE id = 1", (int(config["enabled"]),))
            db.execute("DELETE FROM items")
            db.executemany("INSERT INTO items (position, text) VALUES (?, ?)",
                           enumerate(clean_items))
    return {"enabled": config["enabled"], "items": clean_items}


@app.get("/")
def index():
    return send_file(APP_DIR / "index.html", mimetype="text/html")


@app.get("/api/config")
def get_config():
    response = jsonify(read_config())
    response.headers["Cache-Control"] = "no-store"
    return response


@app.put("/api/config")
def put_config():
    try:
        config = save_config(request.get_json(force=False, silent=False))
    except (ValueError, TypeError) as error:
        return jsonify({"error": str(error)}), 400
    except Exception as error:
        app.logger.exception("Could not save configuration")
        return jsonify({"error": "No se pudo guardar la configuración"}), 500
    return jsonify(config)


@app.get("/api/screensaver.png")
def screensaver_png():
    try:
        config = read_config()
        if not config["enabled"]:
            return Response(status=204, headers={"Cache-Control": "no-store"})
        image = render_screensaver(datetime.now(ZONE).date(), config["items"])
        buffer = BytesIO()
        image.save(buffer, format="PNG", optimize=False)
        buffer.seek(0)
        response = send_file(buffer, mimetype="image/png", max_age=0,
                             download_name="kindle-calendar.png")
        response.headers["Cache-Control"] = "no-store"
        return response
    except Exception:
        app.logger.exception("Could not render screensaver")
        return jsonify({"error": "No se pudo preparar la imagen"}), 503


def render_screensaver(day, items):
    """Render a landscape composition, then rotate it for native Kindle pixels."""
    if not items:
        # With an empty list, reclaim the right panel for the established
        # full-screen calendar composition, rotated to native Kindle pixels.
        return render_calendar_only(day, rotation=270)

    image = Image.new("L", (WIDTH, HEIGHT), 255)
    draw = ImageDraw.Draw(image)

    def font(px, bold=False):
        name = "NotoSans-Bold.ttf" if bold else "NotoSans-Regular.ttf"
        return ImageFont.truetype(str(FONT_DIR / name), px)

    def centered(x, y, text, size, bold=False, fill=0):
        draw.text((x, y), text, font=font(size, bold), fill=fill, anchor="mm")

    # Left half: today's date over a Monday-first monthly grid.
    centered(424, 112, WEEKDAYS[day.weekday()], 58, True)
    centered(424, 226, str(day.day), 174, True)
    centered(424, 339, f"{MONTHS[day.month]} {day.year}", 38, True)
    draw.line((64, 421, 784, 421), fill=0, width=2)
    draw.line((848, 72, 848, 1200), fill=0, width=3)

    xs = [103 + i * 104 for i in range(7)]
    for x, label in zip(xs, ("L", "M", "X", "J", "V", "S", "D")):
        centered(x, 486, label, 32, True)

    weeks = calendar.Calendar(firstweekday=calendar.MONDAY).monthdayscalendar(day.year, day.month)
    weeks.extend([[0] * 7 for _ in range(6 - len(weeks))])
    for row, week in enumerate(weeks[:6]):
        y = 598 + row * 116
        for col, number in enumerate(week):
            if not number:
                continue
            x = xs[col]
            if number == day.day:
                draw.rounded_rectangle((x - 34, y - 37, x + 34, y + 37),
                                       radius=13, fill=0)
                centered(x, y, str(number), 43, True, fill=255)
            else:
                centered(x, y, str(number), 43)

    # Right half: plain list entries. Each is marked by the same four-point star.
    mark_x, text_x = 929, 980
    max_text_width = 660
    count = len(items)
    if count:
        first_y, last_y = 250, 1025
        step = min(155, (last_y - first_y) / max(1, count - 1))
        list_font_size = 39 if count <= 7 else 33
        list_font = font(list_font_size)
        line_height = list_font_size + 9
        for index, item in enumerate(items):
            y = round((first_y + last_y) / 2) if count == 1 else round(first_y + index * step)
            lines = wrap_text(draw, item, list_font, max_text_width)
            if len(lines) > 2:
                raise ValueError("Un elemento no cabe en dos renglones")
            # `anchor="lm"` places the vertical middle of each glyph line at
            # its supplied y coordinate. Center the line centers around the
            # star instead of offsetting even a one-line item upward by half a
            # line height.
            start_y = y - ((len(lines) - 1) * line_height) // 2
            radius, inner = 14, 4
            draw.polygon(((mark_x, y - radius), (mark_x + inner, y - inner),
                          (mark_x + radius, y), (mark_x + inner, y + inner),
                          (mark_x, y + radius), (mark_x - inner, y + inner),
                          (mark_x - radius, y), (mark_x - inner, y - inner)), fill=0)
            for line_number, line in enumerate(lines):
                draw.text((text_x, start_y + line_number * line_height), line,
                          font=list_font, fill=0, anchor="lm")

    # Pillow ROTATE_90 means 90 degrees counterclockwise (270 clockwise).
    return image.transpose(Image.Transpose.ROTATE_90)


def wrap_text(draw, text, text_font, max_width):
    words = text.split()
    lines = []
    current = ""
    for word in words:
        candidate = f"{current} {word}".strip()
        if draw.textbbox((0, 0), candidate, font=text_font)[2] <= max_width:
            current = candidate
        else:
            if current:
                lines.append(current)
            current = ""
            while draw.textbbox((0, 0), word, font=text_font)[2] > max_width:
                split_at = 1
                while (split_at < len(word) and
                       draw.textbbox((0, 0), word[:split_at + 1], font=text_font)[2] <= max_width):
                    split_at += 1
                lines.append(word[:split_at])
                word = word[split_at:]
            current = word
    if current:
        lines.append(current)
    return lines


def font_for_item_count(count):
    return ImageFont.truetype(str(FONT_DIR / "NotoSans-Regular.ttf"),
                              39 if count <= 7 else 33)


initialize_db()
