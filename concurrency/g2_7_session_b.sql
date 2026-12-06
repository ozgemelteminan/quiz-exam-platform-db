-- G2.7 (A21), session B: the same call under READ COMMITTED succeeds.
\set ECHO none
SELECT v AS sess FROM g2.fixture WHERE k = 'pr_session' \gset
SELECT v AS student FROM g2.fixture WHERE k = 'student_3' \gset
\! sleep 0.5
\set ECHO queries
BEGIN ISOLATION LEVEL READ COMMITTED;
CALL exam.register_for_session(:student, :sess);
COMMIT;
