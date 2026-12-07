#!/usr/bin/env python3
"""Builds docs/ER.pdf from the PNG exports in docs/img (the Mermaid sources are in
docs/diagrams). One diagram per page; each page is sized to its diagram (long side
42 cm, the length of A3) so that large diagrams stay readable when zoomed.

Usage: python3 scripts/make_er_pdf.py      (needs reportlab, Pillow and the DejaVu fonts)
"""
from pathlib import Path

from PIL import Image
from reportlab.lib.units import cm
from reportlab.pdfbase import pdfmetrics
from reportlab.pdfbase.ttfonts import TTFont
from reportlab.pdfgen import canvas

# DejaVu Sans has the Turkish letters (İ, ş, ğ) that the built-in Helvetica lacks
FONT_DIR = Path("/usr/share/fonts/truetype/dejavu")
pdfmetrics.registerFont(TTFont("Sans", str(FONT_DIR / "DejaVuSans.ttf")))
pdfmetrics.registerFont(TTFont("Sans-Bold", str(FONT_DIR / "DejaVuSans-Bold.ttf")))

ROOT = Path(__file__).resolve().parent.parent
IMG = ROOT / "docs" / "img"
OUT = ROOT / "docs" / "ER.pdf"

PAGES = [
    ("er_overview.png", "1. Overview: the 21 entity types and their relationships"),
    ("er_diagram.png", "2. Complete ER diagram (attributes, keys, cardinality and participation)"),
    ("er_area_1_organization.png", "3. Area 1: organization and people"),
    ("er_area_2_question_bank.png", "4. Area 2: question bank"),
    ("er_area_3_exams_registration.png", "5. Area 3: exams, sessions and registration"),
    ("er_area_4_attempts_marking.png", "6. Area 4: attempts, marking, appeals and audit"),
    ("question_specialization.png", "7. Specialization: QUESTION and its four question types"),
    ("relational_schema.png", "8. Relational schema (mapping of the ER model, Part B1)"),
]
LONG_SIDE = 42 * cm
MARGIN = 1.2 * cm
CAPTION = 1.6 * cm


def main() -> None:
    c = canvas.Canvas(str(OUT))
    c.setTitle("ER model - CMPE351 Project 03, S2 Quiz & Exam Platform")
    c.setAuthor("Özge Meltem İnan")
    # title page
    c.setPageSize((29.7 * cm, 21 * cm))
    c.setFont("Sans-Bold", 22)
    c.drawString(2 * cm, 15 * cm, "ER model")
    c.setFont("Sans", 14)
    c.drawString(2 * cm, 13.8 * cm, "CMPE351 Project 03 - Scenario S2: Quiz & Exam Platform (Pusula Academy)")
    c.drawString(2 * cm, 13.0 * cm, "Özge Meltem İnan, 123200086")
    c.setFont("Sans", 11)
    y = 11.2 * cm
    for _, title in PAGES:
        c.drawString(2.4 * cm, y, title)
        y -= 0.62 * cm
    c.drawString(2 * cm, 2 * cm, "Explanations: docs/er_model.md (entities, cardinality table, weak entities, "
                                 "specialization) and docs/normalization.md (mapping).")
    c.showPage()
    for name, title in PAGES:
        w, h = Image.open(IMG / name).size
        scale = (LONG_SIDE - 2 * MARGIN) / max(w, h)
        dw, dh = w * scale, h * scale
        c.setPageSize((dw + 2 * MARGIN, dh + 2 * MARGIN + CAPTION))
        c.setFont("Sans-Bold", 14)
        c.drawString(MARGIN, dh + MARGIN + 0.6 * cm, title)
        c.drawImage(str(IMG / name), MARGIN, MARGIN, width=dw, height=dh)
        c.showPage()
    c.save()
    print(f"written: {OUT}")


if __name__ == "__main__":
    main()
