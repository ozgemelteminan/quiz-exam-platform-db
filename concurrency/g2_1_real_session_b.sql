-- G2.1 on the real schema, session B: waits for A's lock on the session row,
-- then sees 0 free seats.
\set ECHO none
SELECT v AS sess FROM g2.fixture WHERE k = 'lu_session' \gset
SELECT v AS student FROM g2.fixture WHERE k = 'student_3' \gset
\! sleep 0.5
\set ECHO queries
BEGIN;
CALL exam.register_for_session(:student, :sess);
ROLLBACK;
SELECT o.capacity, o.free_seats, o.ledger_balance, o.registered
FROM exam.v_session_occupancy o WHERE o.session_id = :sess;
