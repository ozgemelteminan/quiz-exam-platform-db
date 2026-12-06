-- G2.6, session B: deletes the key of the same version. trg_answer_key_in_use
-- locks the version FOR NO KEY UPDATE (conflicts with FOR SHARE), waits for A,
-- then finds the exam that now uses the version.
\set ECHO none
SELECT v AS q FROM g2.fixture WHERE k = 'tf_question' \gset
\! sleep 0.5
\set ECHO queries
BEGIN;
DELETE FROM exam.answer_key WHERE question_id = :q AND version_no = 1;
ROLLBACK;
