# Transactions and concurrency (Part G)

## G1. Atomic procedures

`sql/20_tests.sql` (part 3) shows for `submit_attempt` and `finalize_session` that a failure in the
middle leaves no partial change: a trigger created only for the test makes the last step fail
(after the empty answers, the submission time and the status of `submit_attempt`; after the session
status and the first grade of `finalize_session`), and the test checks that none of these changes
remains. Every procedure runs inside the caller's transaction, and an error rolls back everything
it did (Atomicity).

## G2. Four experiments with two sessions

`concurrency/run_g2.sh <db>` runs every experiment with two real psql connections at the same time
and writes the merged timeline (time in seconds, session, echoed statement or output) to
`concurrency/output/<experiment>.txt`. **Use a dedicated test database:** the experiments commit
data, so the run rebuilds the database before and after (about 40 seconds in all); a preflight stops
it before any change if a schema `g2` exists that the project did not create.

The scripts order their steps with short client-side sleeps (`\! sleep`). This is not strictly
deterministic: on a very slow or busy machine a step could start late and the order could change.
The runner therefore checks every experiment instead of trusting the timing: both psql processes
must exit with 0, every `ERROR` in the timeline must be one the experiment expects and every
expected error must appear, every transaction a session opens must end with `COMMIT` or `ROLLBACK`
and each session's last transaction must end the way the experiment expects (e.g. B with
`ROLLBACK` after its error; PostgreSQL reports a `COMMIT` of a failed transaction as `ROLLBACK`),
and a final-state query must hold (e.g. "two students got the one seat"
for the lost update, "one did" for its fixes). The result is the last line of each timeline file, and
the run exits with 1 if any experiment fails. `concurrency/run_g2.sh --selftest <db>` shows that this
works: it runs the lost-update scripts against the outcome of the fix, an experiment whose second
script does not exist, and the lost update with session B expected to roll back; the runner reports
all three as FAIL (their timelines are kept as
`concurrency/output/selftest_*.txt`). Times below are cut to 0.1 s; they
vary by a few hundredths of a second from run to run. All outputs quoted below are from those files.

**Why a sandbox.** On schema `exam` the naive anomalies cannot happen: no role may write
`free_seats` or change proctor rows without the triggers, and the triggers lock first and check
afterwards (requirements.md §4.1). Experiments 1–4 therefore run the "naive application" on schema
`g2` (`concurrency/g2_setup.sql`): copies of the columns involved (seats of sessions 7 and 8,
registrations, proctor assignments) without triggers. Experiments 1 and 4 also run on the real
schema, to show how the project's own lock-then-check protocol behaves. Experiments 2 and 3 run on
the sandbox only: the project's procedures refuse REPEATABLE READ altogether (G2.7), and the
project has no "move a student" operation; its lock order (requirements.md §4.1) is the fix of
experiment 3.

### 1. Lost update (READ COMMITTED)

Two clerks read the free seats of session 7 (1 left) and write back `old - 1`
(`g2_1_session_a.sql`, `g2_1_session_b.sql`).

| t (s) | Session A | Session B |
|---:|---|---|
| 0.0 | `BEGIN`; `SELECT free_seats` → 1 | |
| 0.5 | | `BEGIN`; `SELECT free_seats` → 1 |
| 2.0 | `INSERT` registration; `UPDATE … SET free_seats = 1 - 1`; `COMMIT` | |
| 3.0 | | `INSERT` registration; `UPDATE … SET free_seats = 1 - 1`; `COMMIT` |
| 3.0 | | result: `free_seats = 0`, **2 students registered** for 1 seat |

B's write is based on a value that A has changed meanwhile, so A's decrement is lost. The CHECK of
BR1 (`0 ≤ free_seats ≤ capacity`) still holds (`free_seats = 0`), so no constraint notices; what is
broken is that seats and registrations no longer agree: two registrations took the one seat (BR2:
registering takes one seat, and only if one is free) and `free_seats` is no longer capacity minus the
seats taken (BR6: the seat ledger would give −1). The database ends in a state that violates the
rules (**Consistency**); READ COMMITTED lets it happen because each statement sees the latest
committed data but nothing stops B from writing a value computed from an older read.

**Fix 1, `SELECT … FOR UPDATE`** (`g2_1_for_update_*`): A locks the row while reading. B's
`SELECT … FOR UPDATE` waits until A commits (0.5 → 2.0 s) and then reads `free_seats = 0`:
"[B] no seat left: no registration". Result: 0 free seats, 1 student registered.

**Fix 2, one atomic `UPDATE … WHERE free_seats > 0`** (`g2_1_atomic_*`): the check and the change
are one statement. B's UPDATE waits for A's row lock; after A's commit PostgreSQL re-evaluates the
WHERE clause on the new row version (`free_seats = 0`), so B updates no row: "[B] got a seat: f".
Result: 0 free seats, 1 student registered.

**Real schema** (`g2_1_real_*`, session with capacity 2 and one seat taken): both clerks
`CALL exam.register_for_session` for the last seat. The procedure locks the session row first, so
B waits from 0.5 s until A commits at 2.0 s and then gets
`ERROR: session KDK-C301 … 09:30 is full: capacity 2, free seats 0 (BR1)`. `v_session_occupancy`:
capacity 2, free seats 0, ledger balance 0, 2 registered.

### 2. The same under REPEATABLE READ

`g2_2_session_*.sql` run experiment 1 with `BEGIN ISOLATION LEVEL REPEATABLE READ`. Both read
1 seat; A commits its decrement at 2.0 s; at 3.0 s B's UPDATE of the same row fails:

```
ERROR:  could not serialize access due to concurrent update
```

Under REPEATABLE READ, B works on the snapshot of its first statement. When it tries to update a
row that another transaction changed and committed after that snapshot, PostgreSQL cannot apply
B's change without overwriting a change B never saw, so it aborts B (first-updater-wins). B's
whole transaction, including its registration INSERT, is rolled back: 0 free seats, 1 student.
The application must retry B, which then reads 0 seats. The anomaly is prevented, at the price of a
serialization error that the caller has to handle. (This is also why the project's procedures
require READ COMMITTED, A21: their lock-then-check protocol re-reads after the lock, which a
REPEATABLE READ snapshot would not do.)

### 3. Deadlock

Two clerks move two students in opposite directions; each first takes a seat in the target session,
then releases the seat in the source (`g2_3_session_*`).

| t (s) | Session A (student 101: 7 → 8) | Session B (student 102: 8 → 7) |
|---:|---|---|
| 0.0 | `UPDATE` session 8 (−1): locks row 8 | |
| 0.3 | | `UPDATE` session 7 (−1): locks row 7 |
| 1.0 | `UPDATE` session 7 (+1): waits for B | |
| 1.3 | | `UPDATE` session 8 (+1): waits for A |
| 2.0 | `ERROR: deadlock detected` (Process … waits for ShareLock on transaction …; blocked by process …); transaction aborted, `ROLLBACK` | `UPDATE 1`; `COMMIT` |

After `deadlock_timeout` (1 s) PostgreSQL finds the cycle and aborts one transaction (here A) so the
other can finish. The deadlock is not a violation of Atomicity: A's first UPDATE (the seat taken in
session 8) is rolled back with the rest of A, so no half-done move remains; Atomicity is what makes
the abort safe. A has to retry. (Which of the two sessions is aborted can differ between runs; the
runner checks that exactly one move happened and that the seats still add up.)

**Fix: lock in a consistent order** (`g2_3_ordered_*`): both sessions first run
`SELECT … WHERE session_id IN (7, 8) ORDER BY session_id FOR UPDATE`. B waits for row 7 before it
holds anything (0.3 → 1.0 s), so no cycle can form; both moves succeed (101 in 8, 102 in 7; free
seats 1 and 2). The project's lock protocol (requirements.md §4.1) uses the same idea: every
operation locks exam → session → student → registration → answer, and several rows of one table in
ascending id order.

### 4. Write skew

Session 7 has 32 seats and needs one proctor; two are ASSIGNED. Each proctor checks that another
one stays assigned and then withdraws itself (`g2_4_session_*`).

| t (s) | Session A (proctor 4) | Session B (proctor 5) |
|---:|---|---|
| 0.0 | counts other assigned proctors → 1 | |
| 0.5 | | counts other assigned proctors → 1 |
| 1.5 | `UPDATE` own row → WITHDRAWN; `COMMIT` | |
| 2.0 | | `UPDATE` own row → WITHDRAWN; `COMMIT` |
| 2.0 | | result: **0 assigned proctors** (BR5 broken) |

- **READ COMMITTED**: both commit; 0 proctors remain.
- **REPEATABLE READ** (`g2_4_rr_*`): the same, 0 proctors remain. The two transactions update
  *different* rows, so there is no write-write conflict for REPEATABLE READ to detect; each one's
  check was true on its own snapshot. Snapshot isolation does not protect a rule that depends on
  rows the transaction only reads.
- **SERIALIZABLE** (`g2_4_serializable_*`): B's UPDATE fails at 2.0 s with
  `ERROR: could not serialize access due to read/write dependencies among transactions`
  (`Reason code: Canceled on identification as a pivot, during write.`). PostgreSQL's serializable
  snapshot isolation tracks what each transaction read: B read the row A changed and A read the row B
  is changing, a cycle that no serial order could produce. 1 proctor remains; B must retry and then
  sees that it is the last one.
- **Real schema** (`g2_4_real_*`): `trg_proctor_withdraw` locks the session row and only then
  counts the other assigned proctors. B's UPDATE waits for A's lock (0.5 → 2.0 s), then counts 0
  and fails: `ERROR: session 132 in room KDK-C301 needs 1 assigned proctor(s); without instructor 5
  only 0 would remain (BR5)`. Locking a common "parent" row turns the write skew into a plain
  conflict that READ COMMITTED handles (**Consistency**, **Isolation**).

### Two more races, closed in Part I

- **G2.5, proctor withdrawn during a check-in** (`g2_5_session_*`): A (exam_admin) withdraws
  elif.sahin from a session (another proctor stays). B acts as elif.sahin: the runner's superuser
  connection switches with `SET SESSION AUTHORIZATION "elif.sahin"`, which sets `session_user` as a
  login would (this is not a test of logging in with a password; `tests/login_demo.sh` does that) and
  calls `check_in`. `check_in` locks the session first and checks the
  assignment afterwards, so B waits for A (0.5 → 2.0 s) and then fails:
  `login elif.sahin is not an ASSIGNED proctor of session …: it cannot check students in`.
- **G2.6, a key deleted while its version is added to an exam** (`g2_6_session_*`): A adds question
  G2-TF-01 version 1 to the DRAFT exam FIN201-RET-2027 (`trg_exam_question_draft_only` locks the
  version `FOR SHARE`). B deletes the version's key; `trg_answer_key_in_use` locks the version
  `FOR NO KEY UPDATE`, which conflicts, waits for A (0.5 → 2.0 s), and then finds the exam: `the key
  of question G2-TF-01 version 1 is used by exam FIN201-RET-2027: it can be corrected, not deleted`.

### G2.7, READ COMMITTED only (A21)

The procedures and lock-then-check triggers re-read after taking their locks; under REPEATABLE READ
or SERIALIZABLE they would check against their old snapshot instead. They therefore refuse to run at
those levels (`g2_7_session_*`): session A calls `register_for_session` under REPEATABLE READ and gets
the error of `require_read_committed()`, session B makes the same call under READ COMMITTED and
registers the student.

## Summary

| experiment | anomaly / problem | ACID property involved | prevented by |
|---|---|---|---|
| 1 lost update | B overwrites A's decrement; 2 registrations for 1 seat | Consistency (BR2, BR6; the BR1 CHECK still holds), lost through weak Isolation | row lock (`FOR UPDATE`), an atomic conditional UPDATE, or REPEATABLE READ (with retry); the project: lock-then-check in READ COMMITTED |
| 2 repeatable read | none: B is aborted | Isolation (REPEATABLE READ refuses to overwrite a change B did not see) | REPEATABLE READ; the caller retries |
| 3 deadlock | lock cycle; one transaction aborted | Atomicity preserved: the aborted move is undone completely | consistent lock order |
| 4 write skew | both checks pass on stale data; 0 proctors | Consistency (BR5), lost through Isolation weaker than serializable | SERIALIZABLE (with retry), or locking a common row; the project: `trg_proctor_withdraw` locks the session |

Durability is not tested by these experiments: every committed change (e.g. A's registration in
experiment 1) stays after the other session's failure; a crash test is outside the scope.
