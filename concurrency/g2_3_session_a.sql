-- G2.3 deadlock, session A: clerk 1 moves student 101 from session 7 to session 8.
-- It first takes the seat in the target session, then releases the seat in the source.
\set ECHO queries
BEGIN;
UPDATE g2.exam_session SET free_seats = free_seats - 1 WHERE session_id = 8;   -- take a seat in 8
\! sleep 1
UPDATE g2.exam_session SET free_seats = free_seats + 1 WHERE session_id = 7;   -- release the seat in 7
UPDATE g2.registration SET session_id = 8 WHERE student_id = 101;
COMMIT;
