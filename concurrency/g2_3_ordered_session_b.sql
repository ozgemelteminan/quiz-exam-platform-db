-- G2.3 fix, session B (student 102: 8 -> 7): waits at its first lock (session 7)
-- until A commits, holding nothing, so no cycle can form.
\! sleep 0.3
\set ECHO queries
BEGIN;
SELECT session_id FROM g2.exam_session WHERE session_id IN (7, 8) ORDER BY session_id FOR UPDATE;
UPDATE g2.exam_session SET free_seats = free_seats - 1 WHERE session_id = 7;
\! sleep 1
UPDATE g2.exam_session SET free_seats = free_seats + 1 WHERE session_id = 8;
UPDATE g2.registration SET session_id = 7 WHERE student_id = 102;
COMMIT;
SELECT session_id, free_seats FROM g2.exam_session ORDER BY session_id;
SELECT student_id, session_id FROM g2.registration ORDER BY student_id;
