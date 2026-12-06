-- G2.1 lost update, session A (clerk 1). Run by run_g2.sh together with g2_1_session_b.sql.
-- A naive application reads the free seats of session 7 (1 left), registers its
-- student and writes back old - 1. Isolation level: READ COMMITTED, or :iso if set
-- (g2_2_session_a.sql sets REPEATABLE READ).
\if :{?iso} \else \set iso 'READ COMMITTED' \endif
\set ECHO queries
BEGIN ISOLATION LEVEL :iso;
SELECT free_seats FROM g2.exam_session WHERE session_id = 7 \gset
\echo [A] read free_seats = :free_seats
\! sleep 2
INSERT INTO g2.registration (student_id, session_id) VALUES (201, 7);
UPDATE g2.exam_session SET free_seats = :free_seats - 1 WHERE session_id = 7;
COMMIT;
