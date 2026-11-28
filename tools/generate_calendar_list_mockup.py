"""Generate a landscape design mockup for the calendar plus personal list."""
from datetime import date
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont


ROOT = Path(__file__).resolve().parents[1]
FONTS = ROOT / "assets" / "fonts"
OUTPUT = ROOT / "preview" / "calendar-list-landscape.png"
MONTHS = ("", "ENERO", "FEBRERO", "MARZO", "ABRIL", "MAYO", "JUNIO",
          "JULIO", "AGOSTO", "SEPTIEMBRE", "OCTUBRE", "NOVIEMBRE", "DICIEMBRE")
WEEKDAYS = ("LUNES", "MARTES", "MIÉRCOLES", "JUEVES", "VIERNES", "SÁBADO", "DOMINGO")


def main():
    width, height = 1696, 1272
    image = Image.new("L", (width, height), 255)
    draw = ImageDraw.Draw(image)

    def font(px, bold=False):
        name = "NotoSans-Bold.ttf" if bold else "NotoSans-Regular.ttf"
        return ImageFont.truetype(str(FONTS / name), px)

    def centered(x, y, value, px, bold=False):
        draw.text((x, y), value, font=font(px, bold), fill=0, anchor="mm")

    today = date(2026, 11, 28)
    # Left panel: today's date first, then the month grid.
    centered(424, 112, WEEKDAYS[today.weekday()], 58, True)
    centered(424, 226, str(today.day), 174, True)
    centered(424, 339, f"{MONTHS[today.month]} {today.year}", 38, True)

    draw.line((64, 421, 784, 421), fill=0, width=2)
    draw.line((848, 72, 848, 1200), fill=0, width=3)

    xs = [103 + i * 104 for i in range(7)]
    for x, label in zip(xs, ("L", "M", "X", "J", "V", "S", "D")):
        centered(x, 486, label, 32, True)

    # November 2026, Monday-first. The highlight shows the selected date.
    weeks = ((0, 0, 0, 0, 0, 1, 2),
             (3, 4, 5, 6, 7, 8, 9),
             (10, 11, 12, 13, 14, 15, 16),
             (17, 18, 19, 20, 21, 22, 23),
             (24, 25, 26, 27, 28, 29, 30))
    for row, week in enumerate(weeks):
        y = 598 + row * 116
        for col, day in enumerate(week):
            if not day:
                continue
            x = xs[col]
            if day == today.day:
                draw.rounded_rectangle((x - 34, y - 37, x + 34, y + 37),
                                       radius=13, fill=0)
                centered(x, y, str(day), 43, True)
                # Redraw the selected numeral in white.
                draw.text((x, y), str(day), font=font(43, True), fill=255, anchor="mm")
            else:
                centered(x, y, str(day), 43)

    # Right panel: editable list, intentionally without a heading.
    items = (
        "Comprar alimento para Mora",
        "Llamar a mamá",
        "Pagar la factura de internet",
        "Preparar los documentos del viaje",
        "Regar las plantas",
        "Leer el capítulo pendiente",
    )
    mark_x, text_x = 929, 980
    first_y, step = 250, 155
    for index, item in enumerate(items):
        y = first_y + index * step
        radius, inner = 14, 4
        draw.polygon(((mark_x, y - radius), (mark_x + inner, y - inner),
                      (mark_x + radius, y), (mark_x + inner, y + inner),
                      (mark_x, y + radius), (mark_x - inner, y + inner),
                      (mark_x - radius, y), (mark_x - inner, y - inner)), fill=0)
        draw.text((text_x, y), item, font=font(39), fill=0, anchor="lm",
                  spacing=8, stroke_width=0)

    image.save(OUTPUT, format="PNG", optimize=False)
    print(OUTPUT)


if __name__ == "__main__":
    main()
