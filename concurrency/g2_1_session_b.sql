-- G2.1 lost update, session B (clerk 2): the same as session A, half a second later.
\if :{?iso} \else \set iso 'READ COMMITTED' \endif
\! sleep 0.5
\set ECHO queries
BEGIN ISOLATION LEVEL :iso;
SELECT free_seats FROM g2.exam_session WHERE session_id = 7 \gset
\echo [B] read free_seats = :free_seats
\! sleep 2.5
INSERT INTO g2.registration (student_id, session_id) VALUES (202, 7);
UPDATE g2.exam_session SET free_seats = :free_seats - 1 WHERE session_id = 7;
COMMIT;
SELECT (SELECT free_seats FROM g2.exam_session WHERE session_id = 7) AS free_seats,
       (SELECT count(*) FROM g2.registration WHERE session_id = 7 AND student_id IN (201, 202)) AS students_of_a_and_b_registered;
