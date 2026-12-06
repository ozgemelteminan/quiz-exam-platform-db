-- G2.1 on the real schema: register_for_session locks the session row first
-- (requirements.md §4.1). Session A registers student_2 for the last seat.
\set ECHO none
SELECT v AS sess FROM g2.fixture WHERE k = 'lu_session' \gset
SELECT v AS student FROM g2.fixture WHERE k = 'student_2' \gset
\set ECHO queries
BEGIN;
CALL exam.register_for_session(:student, :sess);
\! sleep 2
COMMIT;
