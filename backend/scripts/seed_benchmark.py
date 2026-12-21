"""Benchmark (벤치마크) students for the weekly-upload test workbook: 60 fictional students in the
five "토6" classes, each with a fictional parent e-mail, so that uploading
``.dev-data/samples/가상학생-60명-5개반-토6.xlsx`` matches every row to a registered student
(MATCHED) and the message flow (drafts → review → mock send) can be exercised. Every parent
address is on ``example.invalid``, so no mock send of this data set fails.

Kept apart from the demo seed (``seed_demo.py``):
- students are "가상학생01"..."가상학생60" (demo: "시연학생…"), parents "벤치보호자NN",
  e-mails ``bench.parentNN@…`` on reserved ``.invalid`` domains only;
- only the five benchmark classes are used, and they must already exist (created by an admin
  in 반 관리); this script never creates, renames or ends a class or an assignment;
- demo students, classes and their records are never read for writing; ``--check`` confirms
  they are still intact.

Writes go through LearningOpsService (validation, business keys, audit rows). The student's
school follows the class exactly as the upload does (``lesson_upload.workbook.school_of``), so
the student key (name + school) is the one the upload looks for.

Re-running is safe: missing students / enrolments are created, an empty parent e-mail is filled
in (e.g. a student first created by an upload), and nothing else is changed. A different
existing e-mail is reported, never overwritten.

Usage (from ``backend``, same shell setup as seed_demo.py, see the Neon guide):
    python scripts/seed_benchmark.py          # register, then verify
    python scripts/seed_benchmark.py --check  # read-only verification

Larger data sets for the server processing-time benchmark (docs/BENCHMARK.md section 10):
``--students N --classes C`` (default 60 / 5, the data set above). The first five classes are
the ones above; more classes keep their 2:3 ratio of regular to exam-prep classes and are named
"고1 토6-NN" / "가상NN고2 토6". They must exist as well (created through the API by the
benchmark driver). Names keep two digits up to 99 students ("가상학생01"), four beyond
("가상학생0001"). ``scripts/generate_benchmark_workbook.py`` writes the matching workbook.
"""

import argparse
import os
import sys
from dataclasses import dataclass
from datetime import date
from uuid import uuid4

from psycopg import pq
from seed_demo import ALLOWED_MODES, SeedError, check_schema  # same folder (read-only reuse)
from seed_demo import STUDENTS as DEMO_STUDENTS
from sqlalchemy import func, select

from app.config import get_settings
from app.db.models.tables import (
    Classroom,
    ClassroomStaffAssignment,
    Enrollment,
    StaffUser,
    Student,
)
from app.db.safety import UnsafeDatabaseError, require_database_url
from app.db.session import create_db_engine, create_session_factory
from app.errors import CompatibilityError
from app.modules.auth.dependencies import Principal
from app.modules.learningops.schemas import (
    EnrollmentCreate,
    StudentContactUpdate,
    StudentCreate,
)
from app.modules.learningops.service import LearningOpsService
from app.modules.lesson_upload.workbook import class_type_of, school_of

SWITCH = "ACADEMY_SEED_BENCHMARK"
STUDENTS_PER_CLASS = 12
# Enrolment start: before any lesson date the workbook will be uploaded for, so every row is
# eligible (``eligible_on``) and matches instead of asking for a "new student" decision.
ENROLLED_AT = date(2026, 9, 1)
CLASS_NAMES = ("고1 토6A", "고1 토6B", "검증고2 토6", "테스트고2 토6", "가짜고2 토6")
# Every parent address uses example.invalid, which the Mock Sender always accepts: this data
# set produces no mock send failures. Domains the Mock Sender fails on (sender.py):
EMAIL_DOMAIN = "example.invalid"
FAILING_DOMAINS = frozenset({"mock-fail.invalid", "mock-retry.invalid"})


@dataclass(frozen=True)
class BenchStudent:
    no: int
    name: str
    class_name: str
    class_type: str
    school_name: str | None
    parent_name: str
    parent_email: str


DEFAULT_STUDENTS = len(CLASS_NAMES) * STUDENTS_PER_CLASS  # 60
MAX_CLASSES = 99  # class numbers keep two digits
MAX_STUDENTS = 9_999  # student numbers keep four digits


def class_names(count: int = len(CLASS_NAMES)) -> tuple[str, ...]:
    """The five classes above first; beyond them the same 2:3 ratio of regular to exam-prep
    classes ("고1 토6-06", "고1 토6-07", "가상08고2 토6", …). Every exam-prep class is named
    after its own fictional school, as the upload derives the school from the name."""
    if not 1 <= count <= MAX_CLASSES:
        raise SeedError(f"--classes must be 1..{MAX_CLASSES}")
    names = list(CLASS_NAMES[:count])
    for no in range(len(CLASS_NAMES) + 1, count + 1):
        regular = (no - 1) % len(CLASS_NAMES) < 2
        names.append(f"고1 토6-{no:02d}" if regular else f"가상{no:02d}고2 토6")
    return tuple(names)


def plan(
    students: int = DEFAULT_STUDENTS, classes: int = len(CLASS_NAMES)
) -> tuple[BenchStudent, ...]:
    """Students numbered class by class, spread evenly (the first classes take the remainder).
    The default (60 / 5) is the original data set, unchanged."""
    names = class_names(classes)
    if not classes <= students <= MAX_STUDENTS:
        raise SeedError(f"--students must be {classes}..{MAX_STUDENTS} for {classes} classes")
    width = 2 if students <= 99 else 4
    per_class, extra = divmod(students, classes)
    planned, no = [], 0
    for index, class_name in enumerate(names):
        class_type = class_type_of(class_name)
        for _ in range(per_class + (index < extra)):
            no += 1
            planned.append(
                BenchStudent(
                    no=no,
                    name=f"가상학생{no:0{width}d}",
                    class_name=class_name,
                    class_type=class_type,
                    school_name=school_of(class_name, class_type),
                    parent_name=f"벤치보호자{no:0{width}d}",
                    parent_email=f"bench.parent{no:0{width}d}@{EMAIL_DOMAIN}",
                )
            )
    return tuple(planned)


STUDENTS = plan()


# --------------------------------------------------------------------------- guards
def check_target(*, seeding: bool):
    if seeding and os.getenv(SWITCH) != "1":
        raise SeedError(f"{SWITCH}=1 explicit switch is required")
    mode = get_settings().db_mode
    if mode not in ALLOWED_MODES:
        raise SeedError("ACADEMY_DB_MODE must be production (deployment) or test")
    url = require_database_url(get_settings().database_url)
    expected = os.getenv("ACADEMY_SEED_TARGET_HOST", "").strip().lower()
    if not expected or expected != (url.host or "").lower():
        raise SeedError("ACADEMY_SEED_TARGET_HOST must equal the host of ACADEMY_DATABASE_URL")
    return url


def _student_where(name: str, school: str | None):
    return (Student.name == name, func.coalesce(Student.school_name, "") == (school or ""))


def find_classes(db, names: tuple[str, ...] = CLASS_NAMES) -> dict[str, Classroom]:
    """The benchmark classes, exactly by name and type. Never created here."""
    found, problems = {}, []
    for name in names:
        rows = list(db.scalars(select(Classroom).where(Classroom.name == name)))
        exact = [r for r in rows if r.class_type == class_type_of(name) and r.is_active]
        if len(exact) != 1:
            problems.append(f"'{name}' ({class_type_of(name)})")
            continue
        found[name] = exact[0]
    db.rollback()
    if problems:
        raise SeedError(
            "benchmark class missing, ended or of another type — create it in 반 관리 first: "
            + ", ".join(problems)
        )
    return found


def find_admin(db) -> StaffUser:
    """Actor for the audit rows: the demo admin if present, else the oldest active admin."""
    admin = db.scalar(
        select(StaffUser)
        .where(StaffUser.role == "ADMIN", StaffUser.status == "ACTIVE")
        .order_by((func.lower(StaffUser.email) != "demo.admin@example.invalid"), StaffUser.id)
    )
    db.rollback()
    if admin is None:
        raise SeedError("no ACTIVE administrator exists; run seed_demo.py or bootstrap_admin.py")
    return admin


# --------------------------------------------------------------------------- seeding
def register(
    db, classes: dict[str, Classroom], admin: StaffUser, students: tuple[BenchStudent, ...] = ()
) -> dict[str, int]:
    principal = Principal(admin.id, admin.email, "ADMIN", None, admin)  # type: ignore[arg-type]
    ops = LearningOpsService(db)
    request_id = str(uuid4())
    done = {"students": 0, "enrollments": 0, "emails_filled": 0, "emails_kept": 0}
    for plan_row in students or STUDENTS:
        STEP["name"] = f"register {plan_row.name}"
        classroom = classes[plan_row.class_name]
        student = db.scalar(
            select(Student).where(*_student_where(plan_row.name, plan_row.school_name))
        )
        if student is None:
            data = StudentCreate(
                name=plan_row.name,
                school_name=plan_row.school_name,
                parent_name=plan_row.parent_name,
                parent_email=plan_row.parent_email,
                classroom_id=classroom.id,
                enrolled_at=ENROLLED_AT,
            )
            ops.create_student(data, principal, request_id)
            done["students"] += 1
            done["enrollments"] += 1
            continue
        if student.parent_email is None:
            # e.g. created by an earlier upload ("새 학생"): only the empty fields are filled.
            fields = {"parent_email": plan_row.parent_email}
            if student.parent_name is None:
                fields["parent_name"] = plan_row.parent_name
            ops.update_student_contact(
                student.id, StudentContactUpdate(**fields), principal, request_id
            )
            done["emails_filled"] += 1
        elif student.parent_email != plan_row.parent_email:
            done["emails_kept"] += 1  # someone set another address; it is left as it is
        enrolled = db.scalar(
            select(Enrollment.id).where(
                Enrollment.student_id == student.id, Enrollment.classroom_id == classroom.id
            )
        )
        if enrolled is None:
            data = EnrollmentCreate(student_id=student.id, enrolled_at=ENROLLED_AT)
            ops.enroll(classroom.id, data, principal, request_id)
            done["enrollments"] += 1
        db.rollback()  # end the read transaction (services commit their own writes)
    return done


# --------------------------------------------------------------------------- verification
def verify(db, students: tuple[BenchStudent, ...] = ()) -> tuple[list[str], list[str]]:
    """(problems, notes). Read-only."""
    students = students or STUDENTS
    problems: list[str] = []
    notes: list[str] = []
    names = tuple(dict.fromkeys(s.class_name for s in students))
    classes = {name: db.scalar(select(Classroom).where(Classroom.name == name)) for name in names}
    domains: dict[str, int] = {}
    for row in students:
        classroom = classes[row.class_name]
        student = db.scalar(select(Student).where(*_student_where(row.name, row.school_name)))
        if student is None or classroom is None:
            problems.append(f"{row.name}: not registered")
            continue
        enrollment = db.scalar(
            select(Enrollment).where(
                Enrollment.student_id == student.id, Enrollment.classroom_id == classroom.id
            )
        )
        if enrollment is None:
            problems.append(f"{row.name}: not enrolled in {row.class_name}")
        elif enrollment.status != "ACTIVE" or enrollment.enrolled_at > ENROLLED_AT:
            notes.append(
                f"{row.name}: enrolment {enrollment.status} from {enrollment.enrolled_at} "
                "(the upload matches it only on lesson dates it covers)"
            )
        email = student.parent_email
        if email is None:
            problems.append(f"{row.name}: parent e-mail missing")
        elif not email.endswith(".invalid"):
            problems.append(f"{row.name}: parent e-mail is not a .invalid address")
        elif email.rsplit("@", 1)[-1] in FAILING_DOMAINS:
            # Kept as it is (never overwritten), but it would make a mock send fail.
            problems.append(f"{row.name}: parent e-mail is on a mock-failure domain")
        elif email != row.parent_email:
            notes.append(f"{row.name}: parent e-mail differs from the plan (kept)")
        if email:
            domain = email.rsplit("@", 1)[-1]
            domains[domain] = domains.get(domain, 0) + 1
    for name, classroom in classes.items():
        if classroom is None:
            continue
        roles = dict(
            db.execute(
                select(ClassroomStaffAssignment.assignment_role, func.count())
                .where(
                    ClassroomStaffAssignment.classroom_id == classroom.id,
                    ClassroomStaffAssignment.valid_to.is_(None),
                )
                .group_by(ClassroomStaffAssignment.assignment_role)
            ).all()
        )
        if not roles.get("TEACHER") or not roles.get("ASSISTANT"):
            notes.append(
                f"{name}: open assignments TEACHER={roles.get('TEACHER', 0)} "
                f"ASSISTANT={roles.get('ASSISTANT', 0)} (assign in 반 관리)"
            )
    # Demo data intact: the 12 demo students exist, keep .invalid e-mails, and none of them is
    # enrolled in a benchmark class.
    demo_rows = [
        db.scalar(select(Student).where(*_student_where(s.name, s.school_name)))
        for s in DEMO_STUDENTS
    ]
    present = [r for r in demo_rows if r is not None]
    bench_ids = [c.id for c in classes.values() if c is not None]
    crossed = db.scalar(
        select(func.count())
        .select_from(Enrollment)
        .where(
            Enrollment.student_id.in_([r.id for r in present] or [-1]),
            Enrollment.classroom_id.in_(bench_ids or [-1]),
        )
    )
    if present and (
        any(r.parent_email and not r.parent_email.endswith(".invalid") for r in present)
        or crossed
    ):
        problems.append("demo students were changed or enrolled in a benchmark class")
    db.rollback()
    print(
        f"benchmark students={len(students) - sum('not registered' in p for p in problems)}"
        f"/{len(students)}, e-mail domains={dict(sorted(domains.items()))}, "
        f"demo students intact={len(present)}/{len(DEMO_STUDENTS)}"
    )
    return problems, notes


# --------------------------------------------------------------------------- entry point
STEP = {"name": "start"}  # last step entered, reported if the run fails


def describe_db_error(exc: BaseException) -> str:
    """Error class and SQLSTATE only — never the message, which can hold connection details
    or row values. SQLSTATE names the cause (e.g. 42P01 / 42703 schema, 42501 privilege);
    without one the driver raised it client-side, and the module it came from is named
    (e.g. psycopg.conninfo = the connection settings were refused before connecting)."""
    orig = getattr(exc, "orig", None) or exc
    sqlstate = getattr(orig, "sqlstate", None)
    if sqlstate:
        return f"{type(exc).__name__} [{type(orig).__name__}, SQLSTATE {sqlstate}]"
    tb = orig.__traceback__
    while tb is not None and tb.tb_next is not None:
        tb = tb.tb_next
    origin = tb.tb_frame.f_globals.get("__name__", "?") if tb is not None else "?"
    return f"{type(exc).__name__} [{type(orig).__name__}, client-side, raised in {origin}]"


def check_connection_options(url) -> None:
    """Offline: the keyword arguments SQLAlchemy will hand to psycopg for this URL must all
    be libpq connection options. psycopg checks them only after resolving the host and then
    fails client-side (ProgrammingError, no SQLSTATE). Names are reported, never values."""
    _, kwargs = url.get_dialect()().create_connect_args(url)
    known = {option.keyword.decode() for option in pq.Conninfo.get_defaults()}
    unknown = sorted(str(name)[:40] for name in kwargs if name not in known)
    if unknown:
        raise SeedError(
            "ACADEMY_DATABASE_URL has query option(s) that PostgreSQL (libpq) does not know: "
            + ", ".join(unknown)
            + " — remove them; keep sslmode=require (and channel_binding=require)"
        )


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Benchmark students for the upload workbook")
    parser.add_argument("--check", action="store_true", help="read-only verification only")
    parser.add_argument("--students", type=int, default=DEFAULT_STUDENTS, help="default 60")
    parser.add_argument("--classes", type=int, default=len(CLASS_NAMES), help="default 5")
    args = parser.parse_args(argv)
    students = plan(args.students, args.classes)  # SeedError on an impossible size

    url = check_target(seeding=not args.check)
    print(f"target: {url.host} / {url.database} (mode {get_settings().db_mode})")
    print(f"plan: {len(students)} students in {args.classes} classes")
    check_connection_options(url)
    engine = create_db_engine()
    try:
        # Leaving this block closes the session, which rolls back an unfinished transaction:
        # on an error only the student being written is undone; students committed before it
        # stay complete (student + enrolment) and a re-run continues from there.
        with create_session_factory(engine)() as db:
            STEP["name"] = "schema check"
            check_schema(db)
            if not args.check:
                STEP["name"] = "benchmark classes"
                classes = find_classes(db, class_names(args.classes))
                STEP["name"] = "administrator"
                admin = find_admin(db)
                done = register(db, classes, admin, students)
                print("changes: " + ", ".join(f"{k}={v}" for k, v in done.items()))
            STEP["name"] = "verification"
            problems, notes = verify(db, students)
    finally:
        engine.dispose()
    for note in notes:
        print(f"NOTE: {note}")
    if problems:
        for problem in problems:
            print(f"CHECK FAILED: {problem}", file=sys.stderr)
        return 1
    print("Benchmark data check passed.")
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except (SeedError, UnsafeDatabaseError, CompatibilityError) as exc:
        detail = f"{exc.code}: {exc.message}" if isinstance(exc, CompatibilityError) else str(exc)
        print(f"ERROR: {detail}", file=sys.stderr)
        raise SystemExit(1) from None
    except Exception as exc:  # no exception text: it may contain connection details
        print(
            f"ERROR: benchmark seed failed at '{STEP['name']}': {describe_db_error(exc)}",
            file=sys.stderr,
        )
        raise SystemExit(1) from None
