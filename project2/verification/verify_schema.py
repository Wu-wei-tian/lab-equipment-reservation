import argparse
from pathlib import Path
from queue import Queue
import subprocess
from threading import Thread


def require(condition, reason):
    if not condition:
        raise RuntimeError(reason)


def run_mysql(command, sql, expected_error=None):
    result = subprocess.run(
        command, input=sql, capture_output=True, encoding="utf-8", timeout=15
    )
    if expected_error is None:
        require(result.returncode == 0, result.stderr)
    else:
        require(
            result.returncode != 0 and f"ERROR {expected_error} " in result.stderr,
            f"Expected MySQL error {expected_error}. Received {result.stderr!r}.",
        )
    return result.stdout.strip()


parser = argparse.ArgumentParser(description="Verify Project 2 using the MySQL CLI.")
parser.add_argument("--mysql", type=Path, required=True, help="Path to mysql.exe")
parser.add_argument("--pipe", required=True, help="Named pipe of the disposable MySQL instance")
args = parser.parse_args()
mysql = [
    str(args.mysql), "--no-defaults", "--protocol=PIPE", f"--socket={args.pipe}",
    "--user=root", "--default-character-set=utf8mb4", "--batch", "--raw",
    "--skip-column-names", "lab_equipment_reservation",
]

require(
    run_mysql(mysql, """
        SELECT COUNT(*)
        FROM information_schema.COLUMNS
        WHERE TABLE_SCHEMA = DATABASE() AND COLUMN_COMMENT <> '';
    """) == "43",
    "Every schema field must have a column comment.",
)
require(
    run_mysql(mysql, """
        SELECT CONSTRAINT_TYPE, COUNT(*)
        FROM information_schema.TABLE_CONSTRAINTS
        WHERE TABLE_SCHEMA = DATABASE()
        GROUP BY CONSTRAINT_TYPE ORDER BY CONSTRAINT_TYPE;
    """) == "CHECK\t6\nFOREIGN KEY\t9\nPRIMARY KEY\t8\nUNIQUE\t6",
    "The constraint inventory differs from the design.",
)
print("PASS: 43 commented fields, 8 primary keys, 9 foreign keys, 6 UNIQUE and 6 CHECK constraints.")

run_mysql(mysql, """
    START TRANSACTION;
    INSERT INTO roles (role_id, role_code, role_name)
    VALUES (1, 'STUDENT', 'Student'), (2, 'LAB_ADMIN', 'Lab Administrator');
    INSERT INTO permissions (permission_id, permission_code, description)
    VALUES (1, 'RESERVATION_READ', 'Read reservations within the allowed scope');
    INSERT INTO role_permissions (role_id, permission_id) VALUES (1, 1), (2, 1);
    INSERT INTO app_users (user_id, campus_no, display_name, password_hash, role_id)
    VALUES (1, 'DEMO-A', 'Fixture Student', 'fixture-only', 1),
           (2, 'DEMO-ADMIN', 'Fixture Administrator', 'fixture-only', 2),
           (3, 'DEMO-B', 'Fixture Student 2', 'fixture-only', 1);
    INSERT INTO equipment_categories (category_id, category_code, category_name)
    VALUES (1, 'OPTICS', 'Optics');
    INSERT INTO equipment (equipment_id, asset_tag, category_id, equipment_name, location)
    VALUES (1, 'DEMO-01', 1, 'Microscope A', 'Fixture lab'),
           (2, 'DEMO-02', 1, 'Microscope B', 'Fixture lab');
    INSERT INTO equipment_unavailable_periods (equipment_id, created_by_user_id, start_at, end_at, reason)
    VALUES (1, 2, '2099-01-05 12:00:00', '2099-01-05 13:00:00', 'Fixture maintenance');
    COMMIT;
""")

negative_cases = [
    (1062, "INSERT INTO role_permissions (role_id, permission_id) VALUES (1, 1);"),
    (1452, "INSERT INTO role_permissions (role_id, permission_id) VALUES (1, 999);"),
    (
        3819,
        """INSERT INTO equipment_unavailable_periods
           (equipment_id, created_by_user_id, start_at, end_at, reason)
           VALUES (1, 2, '2099-01-05 12:00:00', '2099-01-05 12:00:00', 'Invalid');""",
    ),
    (
        3819,
        """INSERT INTO reservations
           (reservation_id, equipment_id, user_id, start_at, end_at, status)
           VALUES ('00000000-0000-4000-8000-000000000009', 1, 1,
                   '2099-01-05 10:00:00', '2099-01-05 11:00:00', 'CANCELLED');""",
    ),
]
for error_number, negative_sql in negative_cases:
    run_mysql(mysql, "START TRANSACTION;\n" + negative_sql + "\nROLLBACK;", error_number)
print("PASS: Duplicate role grant, orphan permission, empty downtime and incomplete cancellation rejected.")

reservation_id = "00000000-0000-4000-8000-000000000001"
lock_session = subprocess.Popen(
    [*mysql, "--unbuffered"], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
    stderr=subprocess.PIPE, encoding="utf-8",
)
ready = Queue()
try:
    lock_session.stdin.write(f"""
        SET SESSION TRANSACTION ISOLATION LEVEL READ COMMITTED;
        START TRANSACTION;
        SELECT equipment_id FROM equipment WHERE equipment_id=1 FOR UPDATE;
        INSERT INTO reservations (reservation_id, equipment_id, user_id, start_at, end_at)
        VALUES ('{reservation_id}', 1, 1, '2099-01-05 10:00:00', '2099-01-05 11:00:00');
        SELECT 'writer ready';
    """)
    lock_session.stdin.flush()

    def read_until_ready():
        for line in lock_session.stdout:
            if line.strip() == "writer ready":
                ready.put(True)
                return
        ready.put(False)

    Thread(target=read_until_ready, daemon=True).start()
    require(ready.get(timeout=10), "The first writer did not acquire its lock.")
    run_mysql(mysql, """
        START TRANSACTION;
        SELECT equipment_id FROM equipment WHERE equipment_id=1 FOR UPDATE NOWAIT;
        ROLLBACK;
    """, 3572)
    require(run_mysql(mysql, """
        START TRANSACTION;
        SELECT equipment_id FROM equipment WHERE equipment_id=2 FOR UPDATE NOWAIT;
        ROLLBACK;
    """) == "2", "Another equipment row must remain independently writable.")
    _, lock_errors = lock_session.communicate("COMMIT;\n", timeout=10)
    require(lock_session.returncode == 0, lock_errors)
finally:
    if lock_session.poll() is None:
        lock_session.kill()
        lock_session.wait()

require(run_mysql(mysql, """
    SET SESSION TRANSACTION ISOLATION LEVEL READ COMMITTED;
    START TRANSACTION;
    SELECT equipment_id FROM equipment WHERE equipment_id=1 FOR UPDATE;
    SELECT reservation_id FROM reservations
    WHERE equipment_id=1 AND status='CONFIRMED'
      AND start_at < '2099-01-05 11:30:00' AND end_at > '2099-01-05 10:30:00'
    FOR UPDATE;
    SELECT COUNT(*) FROM reservations
    WHERE equipment_id=1 AND status='CONFIRMED'
      AND start_at < '2099-01-05 12:00:00' AND end_at > '2099-01-05 11:00:00';
    SELECT COUNT(*) FROM equipment_unavailable_periods
    WHERE equipment_id=1
      AND start_at < '2099-01-05 12:30:00' AND end_at > '2099-01-05 11:30:00';
    ROLLBACK;
""") == f"1\n{reservation_id}\n0\n1", "Half-open interval results differ from the design.")
print("PASS: Same-device writer locked out, other device available, committed overlap found.")
print("PASS: Adjacent booking allowed by the overlap predicate and downtime overlap detected.")

require(run_mysql(mysql, f"""
    SET SESSION time_zone = '+00:00';
    START TRANSACTION;
    SELECT equipment_id FROM equipment WHERE equipment_id=1 FOR UPDATE;
    UPDATE reservations
    SET status='CANCELLED', cancelled_by_user_id=2,
        cancelled_at=UTC_TIMESTAMP(6), cancel_reason='Fixture cancellation'
    WHERE reservation_id='{reservation_id}';
    SELECT COUNT(*) FROM reservations WHERE reservation_id='{reservation_id}';
    SELECT COUNT(*) FROM reservations
    WHERE equipment_id=1 AND status='CONFIRMED'
      AND start_at < '2099-01-05 11:00:00' AND end_at > '2099-01-05 10:00:00';
    ROLLBACK;
""") == "1\n1\n0", "Cancellation must leave a history record and release the interval.")
print("PASS: Valid cancellation preserves the record and removes its interval from active occupancy.")
