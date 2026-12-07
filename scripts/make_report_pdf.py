#!/usr/bin/env python3
"""Builds docs/REPORT.pdf from docs/report/REPORT.md.

Markdown -> HTML with pandoc (docs/report/report.css), HTML -> A4 PDF with headless Chrome
through Playwright (page numbers in the footer).

Usage: python3 scripts/make_report_pdf.py
Needs: pandoc, Python playwright, a Chrome/Chromium binary (CHROME env var, default
/usr/bin/google-chrome) and the DejaVu fonts.
"""
import os
import subprocess
from pathlib import Path

from playwright.sync_api import sync_playwright

ROOT = Path(__file__).resolve().parent.parent
SRC = ROOT / "docs" / "report" / "REPORT.md"
CSS = ROOT / "docs" / "report" / "report.css"
HTML = ROOT / "docs" / "report" / "REPORT.html"
OUT = ROOT / "docs" / "REPORT.pdf"

FOOTER = ('<div style="width:100%;font-family:DejaVu Sans,sans-serif;font-size:7.5pt;color:#667;'
          'padding:0 17mm;display:flex;justify-content:space-between">'
          '<span>CMPE351 Project 03 · S2 Quiz &amp; Exam Platform · Özge Meltem İnan</span>'
          '<span><span class="pageNumber"></span> / <span class="totalPages"></span></span></div>')


def main() -> None:
    subprocess.run(["pandoc", str(SRC), "-f", "markdown", "-t", "html5", "--standalone",
                    "--css", CSS.name, "--metadata", "lang=en", "-o", str(HTML)],
                   check=True, cwd=SRC.parent)
    with sync_playwright() as p:
        browser = p.chromium.launch(executable_path=os.environ.get("CHROME", "/usr/bin/google-chrome"))
        page = browser.new_page()
        page.goto(HTML.as_uri(), wait_until="networkidle")
        page.pdf(path=str(OUT), format="A4", print_background=True, prefer_css_page_size=True,
                 display_header_footer=True, header_template="<div></div>", footer_template=FOOTER,
                 margin={"top": "18mm", "bottom": "18mm", "left": "17mm", "right": "17mm"})
        browser.close()
    HTML.unlink()
    print(f"written: {OUT}")


if __name__ == "__main__":
    main()
