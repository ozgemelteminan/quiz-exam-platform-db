-- G2.7 (A21): the lock-then-check procedures and triggers refuse to run under
-- REPEATABLE READ or SERIALIZABLE, because their checks must see what the
-- previous lock holder committed. Session A tries under REPEATABLE READ.
\set ECHO none
SELECT v AS sess FROM g2.fixture WHERE k = 'pr_session' \gset
SELECT v AS student FROM g2.fixture WHERE k = 'student_3' \gset
\set ECHO queries
BEGIN ISOLATION LEVEL REPEATABLE READ;
CALL exam.register_for_session(:student, :sess);
ROLLBACK;
