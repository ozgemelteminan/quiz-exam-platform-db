-- G2.1 fix 2: one atomic UPDATE ... WHERE. Session B's UPDATE waits for A's row
-- lock; after A's commit it re-checks free_seats > 0 on the new row version.
\! sleep 0.5
\set ECHO queries
BEGIN;
WITH seat AS (UPDATE g2.exam_session SET free_seats = free_seats - 1
              WHERE session_id = 7 AND free_seats > 0 RETURNING free_seats)
SELECT count(*) = 1 AS got_seat FROM seat \gset
\echo [B] got a seat: :got_seat
\if :got_seat
INSERT INTO g2.registration (student_id, session_id) VALUES (202, 7);
\endif
COMMIT;
SELECT (SELECT free_seats FROM g2.exam_session WHERE session_id = 7) AS free_seats,
       (SELECT count(*) FROM g2.registration WHERE session_id = 7 AND student_id IN (201, 202)) AS students_of_a_and_b_registered;
