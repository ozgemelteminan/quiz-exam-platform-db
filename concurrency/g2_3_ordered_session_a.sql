-- G2.3 fix: both clerks lock the two session rows first, in ascending session_id
-- order, then change them. Session A (student 101: 7 -> 8).
\set ECHO queries
BEGIN;
SELECT session_id FROM g2.exam_session WHERE session_id IN (7, 8) ORDER BY session_id FOR UPDATE;
UPDATE g2.exam_session SET free_seats = free_seats - 1 WHERE session_id = 8;
\! sleep 1
UPDATE g2.exam_session SET free_seats = free_seats + 1 WHERE session_id = 7;
UPDATE g2.registration SET session_id = 8 WHERE student_id = 101;
COMMIT;
