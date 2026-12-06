-- G2.4 on the real schema, session B: instructor 5 withdraws at the same time;
-- its trigger waits for A's lock on the session, then counts 0 other proctors.
\set ECHO none
SELECT v AS sess FROM g2.fixture WHERE k = 'ws_session' \gset
\! sleep 0.5
\set ECHO queries
BEGIN;
UPDATE exam.proctor_assignment SET status = 'WITHDRAWN', withdrawn_at = now()
WHERE session_id = :sess AND instructor_id = 5;
ROLLBACK;
SELECT instructor_id, status FROM exam.proctor_assignment WHERE session_id = :sess ORDER BY instructor_id;
