-- G2.1 fix 1: SELECT ... FOR UPDATE. Session B waits for A's lock, then reads the new value.
\! sleep 0.5
\set ECHO queries
BEGIN;
SELECT free_seats FROM g2.exam_session WHERE session_id = 7 FOR UPDATE \gset
\echo [B] read free_seats = :free_seats (after waiting for A)
SELECT :free_seats > 0 AS seat_left \gset
\if :seat_left
INSERT INTO g2.registration (student_id, session_id) VALUES (202, 7);
UPDATE g2.exam_session SET free_seats = :free_seats - 1 WHERE session_id = 7;
\else
\echo [B] no seat left: no registration
\endif
COMMIT;
SELECT (SELECT free_seats FROM g2.exam_session WHERE session_id = 7) AS free_seats,
       (SELECT count(*) FROM g2.registration WHERE session_id = 7 AND student_id IN (201, 202)) AS students_of_a_and_b_registered;
