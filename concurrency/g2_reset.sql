-- g2_reset.sql : the sandbox state before each naive experiment (run by run_g2.sh)
\set ON_ERROR_STOP on
BEGIN;
TRUNCATE g2.registration RESTART IDENTITY;
DELETE FROM g2.proctor_assignment;
UPDATE g2.exam_session SET free_seats = 1 WHERE session_id = 7;     -- one seat left
UPDATE g2.exam_session SET free_seats = 2 WHERE session_id = 8;
INSERT INTO g2.registration (student_id, session_id) VALUES (101, 7), (102, 8);   -- the two students that experiment 3 moves
INSERT INTO g2.proctor_assignment VALUES (7, 4, 'ASSIGNED'), (7, 5, 'ASSIGNED');  -- session 7 needs one proctor (32 seats), has two
COMMIT;
