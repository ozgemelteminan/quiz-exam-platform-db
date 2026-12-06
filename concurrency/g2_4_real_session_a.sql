-- G2.4 on the real schema: trg_proctor_withdraw locks the session row, then
-- counts the remaining proctors (BR5). Session A: instructor 4 withdraws.
\set ECHO none
SELECT v AS sess FROM g2.fixture WHERE k = 'ws_session' \gset
\set ECHO queries
BEGIN;
UPDATE exam.proctor_assignment SET status = 'WITHDRAWN', withdrawn_at = now()
WHERE session_id = :sess AND instructor_id = 4;
\! sleep 2
COMMIT;
