-- G2.5 (race closed in Part I): a proctor is withdrawn while it checks a student in.
-- Session A (exam_admin, here the build user): withdraws elif.sahin (instructor 3)
-- from the session; instructor 6 stays, so BR5 allows it.
\set ECHO none
SELECT v AS sess FROM g2.fixture WHERE k = 'pr_session' \gset
\set ECHO queries
BEGIN;
UPDATE exam.proctor_assignment SET status = 'WITHDRAWN', withdrawn_at = now()
WHERE session_id = :sess AND instructor_id = 3;
\! sleep 2
COMMIT;
