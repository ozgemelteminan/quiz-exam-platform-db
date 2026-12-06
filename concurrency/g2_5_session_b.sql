-- G2.5, session B: the login elif.sahin checks a student in. check_in locks the
-- session first and checks the assignment afterwards, so it waits for A and then
-- sees the withdrawal.
\set ECHO none
SELECT v AS reg FROM g2.fixture WHERE k = 'pr_registration' \gset
\! sleep 0.5
SET SESSION AUTHORIZATION "elif.sahin";
\set ECHO queries
SELECT session_user;
BEGIN;
CALL exam.check_in(:reg);
ROLLBACK;
