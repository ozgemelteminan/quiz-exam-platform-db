-- G2.4 write skew, session A: proctor 4 withdraws from session 7 (32 seats, needs
-- one proctor; two are ASSIGNED). The application checks that another proctor
-- stays assigned, then withdraws. Isolation: READ COMMITTED, or :iso if set.
\if :{?iso} \else \set iso 'READ COMMITTED' \endif
\set ECHO queries
BEGIN ISOLATION LEVEL :iso;
SELECT count(*) AS others FROM g2.proctor_assignment
WHERE session_id = 7 AND status = 'ASSIGNED' AND instructor_id <> 4 \gset
\echo [A] other assigned proctors: :others
\! sleep 1.5
SELECT :others >= 1 AS may_withdraw \gset
\if :may_withdraw
UPDATE g2.proctor_assignment SET status = 'WITHDRAWN' WHERE session_id = 7 AND instructor_id = 4;
\endif
COMMIT;
