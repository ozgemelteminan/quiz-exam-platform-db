-- G2.1 fix 1: SELECT ... FOR UPDATE. Session A locks the session row while it reads.
\set ECHO queries
BEGIN;
SELECT free_seats FROM g2.exam_session WHERE session_id = 7 FOR UPDATE \gset
\echo [A] read free_seats = :free_seats (row locked)
\! sleep 2
SELECT :free_seats > 0 AS seat_left \gset
\if :seat_left
INSERT INTO g2.registration (student_id, session_id) VALUES (201, 7);
UPDATE g2.exam_session SET free_seats = :free_seats - 1 WHERE session_id = 7;
\else
\echo [A] no seat left: no registration
\endif
COMMIT;
