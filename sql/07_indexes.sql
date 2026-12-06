-- =====================================================================
-- CMPE351 Project 03 - S2 Quiz & Exam Platform (Pusula Academy)
-- 07_indexes.sql : indexes for the slow queries (Part F)
--
-- The keys of 01_schema.sql already create unique indexes (primary keys,
-- UNIQUE constraints, the partial unique indexes of BR2/BR6). The indexes
-- below were chosen with the performance data loaded
-- (perf/generate_perf_data.sql: +315,436 answers) by measuring the 20
-- queries of 10_queries.sql; the before/after plans are in
-- perf/explain_output.txt, produced by perf/run_perf.sh, and explained in
-- docs/performance.md.
-- =====================================================================

SET search_path = exam;

-- 1. Foreign key used by joins: registration.session_id -> exam_session.
--    PostgreSQL does not index a referencing column by itself. Without this
--    index every "registrations of a session" lookup is a sequential scan of
--    registration: Q19 (seat-ledger history of one session) runs it once per
--    ledger row (about 34,000 times); Q1, finalize_session, check-in and the
--    occupancy view use the same lookup. Column order: session_id first, the
--    column that is searched by equality; registration_id second, so that the
--    lookup "which registrations belong to this session" (Q19's subquery)
--    is answered from the index alone (index-only scan, no heap access).
CREATE INDEX registration_session_idx ON registration (session_id, registration_id);

-- 2. Composite foreign key: exam_question (question_id, version_no) ->
--    question_version. Every "which exam questions use this question
--    version" lookup needs it: Q1 and exam_item_analysis per version, the
--    answer-key DELETE guard (trg_answer_key_in_use), and the foreign-key
--    check when a version row is referenced. Both columns are compared by
--    equality; question_id comes first because joins on question_id alone
--    (Q7, Q18: exam questions of a question) can use the leading column, and
--    version_no alone is not selective (most questions have only version 1).
CREATE INDEX exam_question_version_idx ON exam_question (question_id, version_no);

-- 3. Partial index: lecturers' marking passes. About 90 % of all passes are
--    automatic (marker_id NULL, A13/A18); Q6 (instructors with more passes
--    than the average) and marking reports only look at the others. The
--    partial index holds only those rows, so it is about a tenth of a full
--    index on marker_id and Q6 can count from it without reading the table.
CREATE INDEX marking_pass_marker_idx ON marking_pass (marker_id) WHERE marker_id IS NOT NULL;

-- 4. Expression index: the month of grading in local time, exactly the
--    expression that v_monthly_results groups by. A filter on one month of
--    the view (SELECT ... FROM v_monthly_results WHERE month = '2026-06-01')
--    is pushed below the grouping and can use this index. Q4, which reads
--    the whole year, does not use it (see docs/performance.md): nearly every
--    row qualifies, and a sequential scan is cheaper.
CREATE INDEX registration_graded_month_idx
  ON registration (((date_trunc('month', graded_at AT TIME ZONE 'Europe/Istanbul'))::date));
