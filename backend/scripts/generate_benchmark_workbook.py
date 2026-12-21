"""Benchmark workbook generator: a fictional weekly workbook of N students in C classes, laid out
like ``data/가상학생-60명-5개반-토6.xlsx`` (one sheet "토6", one block per class, a blank row
between blocks, the same test columns per class type), for the server processing-time benchmark
in docs/BENCHMARK.md section 10.

Students, classes and schools come from ``seed_benchmark.plan`` so every row matches a student
that ``seed_benchmark.py --students N --classes C`` registers. Values are drawn from a fixed
seed: the same arguments always give the same bytes (cell values, the document timestamps and
the ZIP entry dates are all fixed). Names are "가상학생NN[NN]" only; there are no contacts in the
workbook.

Usage (from ``backend``):
    python scripts/generate_benchmark_workbook.py --students 1000 --classes 50
    # -> ../.dev-data/benchmark/가상학생-1000명-50개반-토6.xlsx (Git-ignored; never commit it)
"""

import argparse
import random
import re
import sys
from datetime import datetime
from io import BytesIO
from pathlib import Path
from zipfile import ZIP_DEFLATED, ZipFile, ZipInfo

from openpyxl import Workbook
from seed_benchmark import CLASS_NAMES, DEFAULT_STUDENTS, BenchStudent, plan  # same folder
from seed_demo import SeedError

BACKEND = Path(__file__).resolve().parents[1]
OUT_DIR = BACKEND.parent / ".dev-data" / "benchmark"
SHEET = "토6"
DEFAULT_SEED = 20261221
# Test columns per class type, as in the 60-student workbook.
TESTS = {
    "REGULAR": (("어휘", 20), ("문법", 15)),
    "EXAM_PREP": (("문법, 문학, 독서", 15), ("어휘", 10)),
}
ATTENDANCE = (("출석", 82), ("지각", 8), ("결석", 6), ("인정결석", 4))
GRADES = (("A", 50), ("B", 30), ("C", 12), (None, 8))  # None = not entered
FIXED_TIME = datetime(2026, 12, 1, 0, 0, 0)
CORE_DATES = re.compile(rb"(<dcterms:(?:created|modified)[^>]*>)[^<]*(</dcterms:)")


def _pick(rng: random.Random, weighted):
    values, weights = zip(*weighted, strict=True)
    return rng.choices(values, weights=weights)[0]


def _student_row(rng: random.Random, student: BenchStudent, tests, first: bool) -> list:
    attendance = _pick(rng, ATTENDANCE)
    if attendance in ("결석", "인정결석"):
        return [student.name, attendance, None, None, *([None] * len(tests))]
    scores: list = [rng.randint(total * 3 // 10, total) for _, total in tests]
    if first:  # the 60-student workbook writes the first score of each block as "12/20"
        scores[0] = f"{scores[0]}/{tests[0][1]}"
    return [student.name, attendance, _pick(rng, GRADES), _pick(rng, GRADES), *scores]


def _deterministic(content: bytes) -> bytes:
    """openpyxl stamps the save time into docProps/core.xml and the ZIP entries; fix both."""
    stamp = FIXED_TIME.strftime("%Y-%m-%dT%H:%M:%SZ").encode()
    out = BytesIO()
    with ZipFile(BytesIO(content)) as source, ZipFile(out, "w", ZIP_DEFLATED) as target:
        for info in source.infolist():
            data = source.read(info.filename)
            if info.filename == "docProps/core.xml":
                data = CORE_DATES.sub(rb"\g<1>" + stamp + rb"\g<2>", data)
            entry = ZipInfo(info.filename, date_time=FIXED_TIME.timetuple()[:6])
            entry.compress_type = ZIP_DEFLATED
            target.writestr(entry, data)
    return out.getvalue()


def build_workbook(
    students: int = DEFAULT_STUDENTS, classes: int = len(CLASS_NAMES), seed: int = DEFAULT_SEED
) -> bytes:
    planned = plan(students, classes)
    rng = random.Random(seed)
    workbook = Workbook()
    sheet = workbook.active
    sheet.title = SHEET
    workbook.properties.creator = "generate_benchmark_workbook"
    workbook.properties.created = FIXED_TIME
    for index, class_name in enumerate(dict.fromkeys(s.class_name for s in planned)):
        members = [s for s in planned if s.class_name == class_name]
        tests = TESTS[members[0].class_type]
        if index:
            sheet.append([])  # blank row between blocks
        sheet.append(
            [class_name, "출결", "예습 과제", "주간 과제"] + [f"{t} ({n})" for t, n in tests]
        )
        for position, student in enumerate(members):
            sheet.append(_student_row(rng, student, tests, first=position == 0))
    buffer = BytesIO()
    workbook.save(buffer)
    return _deterministic(buffer.getvalue())


def default_path(students: int, classes: int) -> Path:
    return OUT_DIR / f"가상학생-{students}명-{classes}개반-{SHEET}.xlsx"


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Fictional benchmark workbook (N students)")
    parser.add_argument("--students", type=int, default=DEFAULT_STUDENTS)
    parser.add_argument("--classes", type=int, default=len(CLASS_NAMES))
    parser.add_argument("--seed", type=int, default=DEFAULT_SEED)
    parser.add_argument("--out", type=Path, help="default: .dev-data/benchmark/<name>.xlsx")
    args = parser.parse_args(argv)
    try:
        content = build_workbook(args.students, args.classes, args.seed)
    except SeedError as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        return 1
    path = args.out or default_path(args.students, args.classes)
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(content)
    size = f"{args.students} students, {args.classes} classes, {len(content):,} bytes"
    print(f"wrote {path.name}: {size}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
