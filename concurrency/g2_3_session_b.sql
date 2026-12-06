-- G2.3 deadlock, session B: clerk 2 moves student 102 from session 8 to session 7,
-- in the opposite order. A holds 8 and waits for 7, B holds 7 and waits for 8.
\! sleep 0.3
\set ECHO queries
BEGIN;
UPDATE g2.exam_session SET free_seats = free_seats - 1 WHERE session_id = 7;   -- take a seat in 7
\! sleep 1
UPDATE g2.exam_session SET free_seats = free_seats + 1 WHERE session_id = 8;   -- release the seat in 8
UPDATE g2.registration SET session_id = 7 WHERE student_id = 102;
COMMIT;
SELECT session_id, free_seats FROM g2.exam_session ORDER BY session_id;
SELECT student_id, session_id FROM g2.registration ORDER BY student_id;
