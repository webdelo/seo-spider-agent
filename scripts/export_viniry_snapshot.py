#!/usr/bin/env python3
"""Export the persisted "Виниры - Legstom" ShareSpider analysis to XLSX."""

from __future__ import annotations

import json
from pathlib import Path
from urllib.parse import urlparse

from openpyxl import Workbook
from openpyxl.styles import Alignment, Border, Font, PatternFill, Side
from openpyxl.utils import get_column_letter


ANALYSIS_PATH = Path.home() / "Library/Application Support/ShareSpider/seo-text-analyses.json"
OUTPUT_PATH = Path.home() / "Downloads/Виниры — ShareSpider.xlsx"
ANALYSIS_NAME = "Виниры - Legstom"
MAX_CELL_TEXT = 32_000


def cell_text(value: str | None) -> str:
    value = value or ""
    if len(value) <= MAX_CELL_TEXT:
        return value
    return value[:31_850] + "\n\n[Текст обрезан для лимита Excel; полный текст сохранён в приложении.]"


def host(url: str) -> str:
    return urlparse(url).netloc or url


def apply_table_style(worksheet, last_row: int, last_column: int) -> None:
    blue = PatternFill("solid", fgColor="1D4ED8")
    pale_blue = PatternFill("solid", fgColor="DBEAFE")
    gray = PatternFill("solid", fgColor="E5E7EB")
    thin = Side(style="thin", color="D1D5DB")
    border = Border(left=thin, right=thin, top=thin, bottom=thin)

    worksheet.merge_cells(start_row=1, start_column=1, end_row=1, end_column=last_column)
    worksheet["A1"] = "Виниры — данные из ShareSpider"
    worksheet["A1"].fill = blue
    worksheet["A1"].font = Font(bold=True, color="FFFFFF", size=16)
    worksheet["A1"].alignment = Alignment(vertical="center")
    worksheet.row_dimensions[1].height = 30

    worksheet.merge_cells(start_row=2, start_column=1, end_row=2, end_column=last_column)
    worksheet["A2"].fill = pale_blue
    worksheet["A2"].font = Font(italic=True, color="1E3A8A")
    worksheet["A2"].alignment = Alignment(vertical="center")
    worksheet.row_dimensions[2].height = 24

    for cell in worksheet[4]:
        cell.fill = gray
        cell.font = Font(bold=True, color="111827")
        cell.alignment = Alignment(horizontal="center", vertical="center", wrap_text=True)
        cell.border = border
    worksheet.row_dimensions[4].height = 30

    for row in worksheet.iter_rows(min_row=5, max_row=last_row, min_col=1, max_col=last_column):
        for cell in row:
            cell.alignment = Alignment(vertical="top", wrap_text=True)
            cell.border = border
        row[0].font = Font(bold=True)
        worksheet.row_dimensions[row[0].row].height = 120


def main() -> None:
    analyses = json.loads(ANALYSIS_PATH.read_text(encoding="utf-8"))
    analysis = next((item for item in analyses if item.get("name") == ANALYSIS_NAME), None)
    if analysis is None:
        raise SystemExit(f"Analysis not found: {ANALYSIS_NAME}")

    documents = sorted(
        analysis.get("documents", []),
        key=lambda item: (not item.get("isOwnPage", False), item.get("url", "")),
    )

    workbook = Workbook()
    sources = workbook.active
    sources.title = "Виниры — источники"
    sources.sheet_view.showGridLines = False
    sources["A2"] = f"Анализ: {analysis['name']} · Основной запрос: {analysis.get('mainQuery', '')} · Снимок сохранённых источников"
    headers = ["Тип", "HTTP", "Слов", "Лемм", "Домен", "URL", "Заголовок", "Очищенный текст", "Лемматизированный текст"]
    sources.append([])
    sources.append(headers)
    for document in documents:
        url = document.get("url", "")
        sources.append([
            "My Website" if document.get("isOwnPage") else "Конкурент",
            document.get("statusCode") or "—",
            document.get("wordCount") or 0,
            document.get("meaningfulWordCount") or 0,
            host(url),
            url,
            document.get("title") or "—",
            cell_text(document.get("cleanText")),
            cell_text(document.get("normalizedText")),
        ])
    widths = [15, 10, 10, 10, 27, 52, 44, 72, 72]
    for index, width in enumerate(widths, start=1):
        sources.column_dimensions[get_column_letter(index)].width = width
    sources.freeze_panes = "A5"
    apply_table_style(sources, 4 + len(documents), len(headers))

    summary = workbook.create_sheet("Сводка")
    summary.sheet_view.showGridLines = False
    summary["A2"] = f"Анализ: {analysis['name']}"
    summary.append([])
    summary.append(["Параметр", "Значение"])
    competitors = [item for item in documents if not item.get("isOwnPage")]
    own = next((item for item in documents if item.get("isOwnPage")), None)
    values = [
        ["Конкурентных URL", len(analysis.get("competitorURLs", []))],
        ["Успешно извлечено", sum(1 for item in competitors if item.get("wordCount", 0) > 0)],
        ["Недоступно или пусто", sum(1 for item in competitors if item.get("wordCount", 0) == 0)],
        ["Слов в My Website", (own or {}).get("wordCount", 0)],
        ["Лемм в My Website", (own or {}).get("meaningfulWordCount", 0)],
    ]
    for row in values:
        summary.append(row)
    summary.column_dimensions["A"].width = 30
    summary.column_dimensions["B"].width = 20
    apply_table_style(summary, 4 + len(values), 2)
    summary.freeze_panes = "A5"

    workbook.save(OUTPUT_PATH)
    print(OUTPUT_PATH)


if __name__ == "__main__":
    main()
