-- G2.4 write skew, session B: proctor 5 does the same at the same time.
\if :{?iso} \else \set iso 'READ COMMITTED' \endif
\! sleep 0.5
\set ECHO queries
BEGIN ISOLATION LEVEL :iso;
SELECT count(*) AS others FROM g2.proctor_assignment
WHERE session_id = 7 AND status = 'ASSIGNED' AND instructor_id <> 5 \gset
\echo [B] other assigned proctors: :others
\! sleep 1.5
SELECT :others >= 1 AS may_withdraw \gset
\if :may_withdraw
UPDATE g2.proctor_assignment SET status = 'WITHDRAWN' WHERE session_id = 7 AND instructor_id = 5;
\endif
COMMIT;
SELECT count(*) FILTER (WHERE status = 'ASSIGNED') AS assigned_proctors_left FROM g2.proctor_assignment WHERE session_id = 7;
