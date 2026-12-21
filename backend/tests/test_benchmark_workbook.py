"""Benchmark workbook generator and the N-student seed plan (docs/BENCHMARK.md section 10) —
unit tests, no database.

The generated workbook must be deterministic, parse without issues into exactly the planned
rows, keep the 60-student layout of ``data/가상학생-60명-5개반-토6.xlsx``, and hold no personal
data patterns. The seed plan for larger sizes must stay fictional and apart from the demo seed,
while its default (60 / 5) stays the original data set."""

import importlib.util
import re
import sys
from io import BytesIO
from pathlib import Path

import pytest
from openpyxl import load_workbook

from app.modules.lesson_upload.service import LessonUploadService
from app.modules.lesson_upload.workbook import class_type_of, parse_workbook, school_of
from app.uploads import MAX_FILE_BYTES, check_xlsx_zip

BACKEND = Path(__file__).resolve().parents[1]
SCRIPTS = BACKEND / "scripts"
SAMPLE = BACKEND.parent / "data" / "가상학생-60명-5개반-토6.xlsx"
SIZES = [(60, 5), (300, 25), (1000, 50)]


def _load(name: str):
    if str(SCRIPTS) not in sys.path:  # the scripts import each other from their own folder
        sys.path.insert(0, str(SCRIPTS))
    spec = importlib.util.spec_from_file_location(name, SCRIPTS / f"{name}.py")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


gen = _load("generate_benchmark_workbook")
bench = _load("seed_benchmark")
demo = _load("seed_demo")


@pytest.fixture(scope="module")
def workbooks() -> dict[tuple[int, int], bytes]:
    return {size: gen.build_workbook(*size) for size in SIZES}


def _summary(content: bytes) -> dict:
    blocks = parse_workbook(content)
    rows = [r for b in blocks for r in b.students if not r.empty]
    return {
        "blocks": [
            (b.class_name, b.class_type, [(t.title, t.total) for t in b.tests]) for b in blocks
        ],
        "rows": sorted((b.class_name, r.name) for b in blocks for r in b.students),
        "issues": [i for b in blocks for i in b.issues] + [i for r in rows for i in r.issues],
        "sheets": LessonUploadService.sheet_summaries(blocks),
    }


# ------------------------------------------------------------------------------ determinism
def test_same_arguments_give_the_same_bytes(workbooks):
    assert gen.build_workbook(60, 5) == workbooks[(60, 5)]
    assert gen.build_workbook(1000, 50) == workbooks[(1000, 50)]
    assert gen.build_workbook(1000, 50, seed=gen.DEFAULT_SEED + 1) != workbooks[(1000, 50)]


# ------------------------------------------------------------------------------ rows
@pytest.mark.parametrize(("students", "classes"), SIZES)
def test_workbook_parses_into_exactly_the_planned_rows(workbooks, students, classes):
    content = workbooks[(students, classes)]
    check_xlsx_zip(content)  # passes the upload's ZIP checks
    assert len(content) < MAX_FILE_BYTES
    summary = _summary(content)
    planned = bench.plan(students, classes)
    assert summary["issues"] == []
    assert len(summary["blocks"]) == classes
    assert summary["rows"] == sorted((s.class_name, s.name) for s in planned)
    assert [s["student_rows"] for s in summary["sheets"]] == [students]


def test_sixty_students_parse_like_the_committed_workbook(workbooks):
    assert _summary(workbooks[(60, 5)]) == _summary(SAMPLE.read_bytes())


# ------------------------------------------------------------------------------ the plan
def test_default_plan_is_the_original_sixty():
    assert bench.plan() == bench.STUDENTS
    assert bench.class_names() == bench.CLASS_NAMES
    assert [s.name for s in bench.STUDENTS] == [f"가상학생{n:02d}" for n in range(1, 61)]


@pytest.mark.parametrize(("students", "classes"), SIZES[1:])
def test_larger_plans_match_the_upload_parser(students, classes):
    planned = bench.plan(students, classes)
    names = bench.class_names(classes)
    assert len(planned) == students and len({s.name for s in planned}) == students
    assert names[:5] == bench.CLASS_NAMES and len(set(names)) == classes
    types = [class_type_of(n) for n in names]
    assert types.count("REGULAR") * 3 == types.count("EXAM_PREP") * 2  # 2:3 as the first five
    for s in planned:
        assert s.class_type == class_type_of(s.class_name)
        assert s.school_name == school_of(s.class_name, s.class_type)
        assert re.fullmatch(r"가상학생\d{4}", s.name)
    per_class = {n: sum(s.class_name == n for s in planned) for n in names}
    assert set(per_class.values()) == {students // classes}


@pytest.mark.parametrize(("students", "classes"), [(4, 5), (10_000, 5), (100, 0), (200, 100)])
def test_impossible_sizes_are_refused(students, classes):
    with pytest.raises(bench.SeedError):
        bench.plan(students, classes)


def test_larger_plan_stays_fictional_and_apart_from_the_demo_seed():
    planned = bench.plan(1000, 50)
    emails = [s.parent_email for s in planned]
    assert len(set(emails)) == 1000
    assert all(re.fullmatch(r"bench\.parent\d{4}@example\.invalid", e) for e in emails)
    assert all(re.fullmatch(r"벤치보호자\d{4}", s.parent_name) for s in planned)
    assert not {(s.name, s.school_name) for s in planned} & {
        (s.name, s.school_name) for s in demo.STUDENTS
    }
    assert not set(bench.class_names(50)) & {c.name for c in demo.CLASSES}


# ------------------------------------------------------------------------------ privacy
PHONE = re.compile(r"01[016789][-\s]?\d{3,4}[-\s]?\d{4}")
ALLOWED_TEXT = re.compile(
    r"가상학생\d{2,4}|출결|출석|지각|결석|인정결석|예습 과제|주간 과제|[ABC]|\d{1,2}/\d{1,2}"
    r"|(어휘|문법|문법, 문학, 독서) \(\d{1,2}\)"
)


@pytest.mark.parametrize(("students", "classes"), SIZES)
def test_workbook_holds_no_personal_data_patterns(workbooks, students, classes):
    content = workbooks[(students, classes)]
    names = set(bench.class_names(classes))
    workbook = load_workbook(BytesIO(content), read_only=True)
    texts = [
        str(v)
        for sheet in workbook.worksheets
        for row in sheet.iter_rows(values_only=True)
        for v in row
        if v is not None
    ]
    workbook.close()
    assert texts
    for text in texts:
        assert "@" not in text and not PHONE.search(text)
        assert text in names or ALLOWED_TEXT.fullmatch(text) or text.isdigit(), text
    assert workbook.properties.creator == "generate_benchmark_workbook"
