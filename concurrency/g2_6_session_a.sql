-- G2.6 (race closed in Part I): a version is added to a DRAFT exam while its key
-- is deleted. Session A (lecturer): adds question G2-TF-01 to FIN201-RET-2027;
-- trg_exam_question_draft_only locks the version FOR SHARE.
\set ECHO none
SELECT v AS q FROM g2.fixture WHERE k = 'tf_question' \gset
SELECT v AS e FROM g2.fixture WHERE k = 'draft_exam' \gset
\set ECHO queries
BEGIN;
INSERT INTO exam.exam_question (exam_id, position, question_id, version_no)
SELECT :e, max(position) + 1, :q, 1 FROM exam.exam_question WHERE exam_id = :e;
\! sleep 2
COMMIT;
