"""Isolated PostgreSQL E2E seed script (synthetic data only).

Enforces ``ACADEMY_DB_MODE=test`` and ``ACADEMY_DB_TEST_MODE=1`` via ``require_database_url`` so
it can never target development or production databases. Outputs non-secret synthetic IDs as JSON
and writes a synthetic Excel workbook for upload E2E tests.
"""

import json
import os
import sys
from datetime import timedelta
from decimal import Decimal
from pathlib import Path
from uuid import uuid4

from alembic.config import Config
from openpyxl import Workbook
from sqlalchemy import text

from alembic import command

BACKEND_DIR = Path(__file__).resolve().parents[1]
REPO_ROOT = BACKEND_DIR.parent
if str(BACKEND_DIR) not in sys.path:
    sys.path.insert(0, str(BACKEND_DIR))

from app.clock import business_today  # noqa: E402
from app.config import get_settings  # noqa: E402
from app.db.models.tables import NotificationTemplate, StaffUser  # noqa: E402
from app.db.safety import UnsafeDatabaseError, require_database_url  # noqa: E402
from app.db.schema import EXPECTED_TABLES, assert_expected_schema  # noqa: E402
from app.db.session import create_db_engine, create_session_factory  # noqa: E402
from app.modules.academics.schemas import (  # noqa: E402
    AssessmentCreate,
    AttendanceBulk,
    AttendanceItem,
    GradeBulk,
    GradeItem,
    LessonCreate,
)
from app.modules.academics.service import AcademicsService  # noqa: E402
from app.modules.auth.dependencies import Principal  # noqa: E402
from app.modules.auth.service import hash_password  # noqa: E402
from app.modules.learningops.schemas import (  # noqa: E402
    AssignmentCreate,
    ClassroomCreate,
    EnrollmentCreate,
    StaffCreate,
    StudentCreate,
)
from app.modules.learningops.service import LearningOpsService  # noqa: E402

E2E_PASSWORD_ENV = "ACADEMY_E2E_PASSWORD"
E2E_UPLOAD_ENV = "ACADEMY_E2E_UPLOAD_FILE"
ALEMBIC_INI = BACKEND_DIR / "alembic.ini"


def _write_upload_workbook(path: Path) -> None:
    book = Workbook()
    sheet = book.active
    assert sheet is not None
    sheet.title = "10시"
    sheet.append(["중3 토10", "출결", "예습 과제", "주간 과제", "어휘 (10)"])
    sheet.append(["학생A", "출석", "A", "A", 9])
    path.parent.mkdir(parents=True, exist_ok=True)
    book.save(path)


def main() -> int:
    if os.getenv("ACADEMY_DB_MODE") != "test" or os.getenv("ACADEMY_DB_TEST_MODE") != "1":
        raise UnsafeDatabaseError(
            "seed_e2e.py requires ACADEMY_DB_MODE=test and ACADEMY_DB_TEST_MODE=1"
        )

    password = os.getenv(E2E_PASSWORD_ENV)
    if not password or len(password) < 12:
        raise RuntimeError(f"{E2E_PASSWORD_ENV} must be set with at least 12 characters")

    settings = get_settings()
    url = require_database_url(settings.database_url)
    engine = create_db_engine(url.render_as_string(hide_password=False))

    command.upgrade(Config(str(ALEMBIC_INI)), "head")
    with engine.begin() as conn:
        assert_expected_schema(conn)
        table_list = ", ".join(sorted(EXPECTED_TABLES))
        conn.execute(text(f"TRUNCATE TABLE {table_list} RESTART IDENTITY CASCADE"))

    upload_path = Path(os.getenv(E2E_UPLOAD_ENV) or (REPO_ROOT / "frontend" / "e2e-upload.xlsx"))
    _write_upload_workbook(upload_path)

    session_factory = create_session_factory(engine)
    request_id = str(uuid4())
    # The services commit their own transactions (as they do behind the API), so the seed uses a
    # plain session instead of wrapping everything in one transaction.
    db = session_factory()
    try:
        admin_user = StaffUser(
            email="e2e-admin@example.invalid",
            display_name="관리자A",
            password_hash=hash_password(password),
            role="ADMIN",
            status="ACTIVE",
        )
        db.add(admin_user)
        db.commit()

        principal = Principal(
            user_id=admin_user.id,
            email=admin_user.email,
            role=admin_user.role,
            auth_session=None,  # type: ignore[arg-type]  # seed runs outside a login session
            user=admin_user,
        )
        ops = LearningOpsService(db)
        academics = AcademicsService(db, principal, request_id)

        def staff(email: str, name: str) -> StaffUser:
            return ops.create_staff(
                StaffCreate(email=email, display_name=name, password=password, role="TEACHER"),
                principal,
                request_id,
            )

        teacher1 = staff("e2e-teacher1@example.invalid", "교사A")
        teacher2 = staff("e2e-teacher2@example.invalid", "교사B")

        class_a = ops.create_classroom(
            ClassroomCreate(name="중3 토10", class_type="REGULAR"), principal, request_id
        )
        class_b = ops.create_classroom(
            ClassroomCreate(name="고1 토10", class_type="REGULAR"), principal, request_id
        )

        today = business_today()
        yesterday = today - timedelta(days=1)
        for classroom, teacher in ((class_a, teacher1), (class_b, teacher2)):
            ops.assign(
                classroom.id,
                AssignmentCreate(
                    staff_user_id=teacher.id, assignment_role="TEACHER", valid_from=yesterday
                ),
                principal,
                request_id,
            )

        student_a = ops.create_student(
            StudentCreate(
                name="학생A",
                school_name="가상중학교",
                parent_name="학부모A",
                parent_email="parent-a@example.invalid",
            ),
            principal,
            request_id,
        )
        student_b = ops.create_student(
            StudentCreate(
                name="학생B",
                school_name="가상고등학교",
                parent_name="학부모B",
                parent_email="parent-b@example.invalid",
            ),
            principal,
            request_id,
        )
        enroll_a = ops.enroll(
            class_a.id,
            EnrollmentCreate(student_id=student_a.id, enrolled_at=yesterday),
            principal,
            request_id,
        )
        enroll_b = ops.enroll(
            class_b.id,
            EnrollmentCreate(student_id=student_b.id, enrolled_at=yesterday),
            principal,
            request_id,
        )

        lesson_a = academics.create_lesson(
            class_a.id, LessonCreate(lesson_date=today, session_no=1, topic="E2E 수업 A")
        )
        # A held lesson from yesterday with no attendance (the analytics drill-down E2E opens it).
        lesson_a_unrecorded = academics.create_lesson(
            class_a.id,
            LessonCreate(
                lesson_date=yesterday, session_no=1, topic="E2E 미입력 수업", status="COMPLETED"
            ),
        )
        lesson_b = academics.create_lesson(
            class_b.id, LessonCreate(lesson_date=today, session_no=1, topic="E2E 수업 B")
        )

        for lesson, enrollment in ((lesson_a, enroll_a), (lesson_b, enroll_b)):
            academics.save_attendance(
                lesson.id,
                AttendanceBulk(
                    items=[AttendanceItem(enrollment_id=enrollment.id, status="PRESENT")]
                ),
            )

        assess_a = academics.create_assessment(
            class_a.id,
            AssessmentCreate(
                title="E2E 단원평가 A",
                assessment_date=today,
                max_score=Decimal("100"),
                lesson_id=lesson_a.id,
            ),
        )
        academics.save_grades(
            assess_a.id,
            GradeBulk(
                items=[
                    GradeItem(
                        enrollment_id=enroll_a.id, result_status="SCORED", score=Decimal("92")
                    )
                ]
            ),
        )

        db.add(
            NotificationTemplate(
                name="E2E 기본 템플릿",
                # Only variables from app.modules.notifications.engine.VARIABLES; the seed writes
                # the row directly, so the API's template validation does not run here.
                body="[{분반명}] {학생명} 학생 {수업일자} 출결:{출결} 성적:{성적요약}",
                is_active=True,
                default_for_class_type="REGULAR",
                created_by_staff_user_id=admin_user.id,
            )
        )
        db.commit()

        payload = {
            "admin": {"id": admin_user.id, "email": admin_user.email},
            "teacher1": {"id": teacher1.id, "email": teacher1.email},
            "teacher2": {"id": teacher2.id, "email": teacher2.email},
            "class_a": {"id": class_a.id, "name": class_a.name},
            "class_b": {"id": class_b.id, "name": class_b.name},
            "student_a": {"id": student_a.id, "name": student_a.name},
            "student_b": {"id": student_b.id, "name": student_b.name},
            "lesson_a": {"id": lesson_a.id},
            "lesson_a_unrecorded": {"id": lesson_a_unrecorded.id},
            "lesson_b": {"id": lesson_b.id},
            "assessment_a": {"id": assess_a.id},
            "upload_file": str(upload_path),
        }
    finally:
        db.close()
    engine.dispose()
    # ASCII-only JSON (\uXXXX escapes) so the output is valid UTF-8 whatever the console code page.
    print(json.dumps(payload))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
