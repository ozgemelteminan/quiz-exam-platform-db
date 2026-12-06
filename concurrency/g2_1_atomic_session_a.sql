-- G2.1 fix 2: one atomic UPDATE ... WHERE that checks the condition. Session A.
\set ECHO queries
BEGIN;
WITH seat AS (UPDATE g2.exam_session SET free_seats = free_seats - 1
              WHERE session_id = 7 AND free_seats > 0 RETURNING free_seats)
SELECT count(*) = 1 AS got_seat FROM seat \gset
\echo [A] got a seat: :got_seat
\if :got_seat
INSERT INTO g2.registration (student_id, session_id) VALUES (201, 7);
\endif
\! sleep 2
COMMIT;
