# Part B — Relational Schema and Normalization

Schema: `exam`. Notation:
- <u>underlined</u> or **PK** = primary key
- UK = alternate key
- FK → = foreign key
- `X → Y` = functional dependency (FD)
- `X⁺` = attribute closure

---

## B1. Relational schema (ER → relations)

### B1.1 Mapping rules used

| ER construct | Rule applied | Applied to |
|---|---|---|
| Strong entity | One relation; simple attributes become columns. A surrogate identity PK is used; the natural identifier becomes a UK. | campus, room, department, instructor, student, course, topic, question, exam, exam_session, registration, payment, seat_movement, attempt, appeal, audit_log |
| Multi-valued attribute | Separate relation (owner PK + value). The general rule gives PK = both columns. If the value alone is unique, as for e-mails under A3, the smaller candidate key is chosen as PK. | `student_email(email, student_id)`, PK `email` |
| Weak entity | Relation whose PK = a candidate key of the owner + partial key; FK to the owner, NOT NULL (identifying relationship, total participation). Normally the owner's PK is used. For `marking_pass` the owner ANSWER's alternate key `answer_id` is used instead of its PK (attempt_id, position). Both are candidate keys of `answer`, so the identification is the same. | question_version, question_option, answer, marking_pass, answer_key (1:1, PK = owner PK) |
| 1 : N relationship | FK on the N side; NOT NULL if the N side participates totally | e.g. `room.campus_id`, `course.instructor_id`, `exam_session.room_id` |
| 1 : 1 relationship | FK + UNIQUE on one side (the side with total participation where possible) | `department.head_instructor_id UNIQUE NOT NULL`, `attempt.registration_id UNIQUE NOT NULL`, `appeal.answer_id UNIQUE NOT NULL`, `marking_pass.appeal_id UNIQUE` |
| M : N relationship with attributes | Separate relation with both FKs plus the relationship attributes. PK = both FKs, or a partial key if the same pair may repeat. | `enrolment`, `proctor_assignment`, `exam_question` (PK exam_id + position; UK exam_id + question_id) |
| Self (recursive) relationship | FK from the relation to itself, nullable when participation is partial | `instructor.coordinator_id → instructor` |
| Specialization | Single relation with a discriminator column; type-specific columns nullable; CHECK for intra-row rules, trigger for cross-table rules (justified in `er_model.md` §8) | `question.question_type`; type-specific columns in `question_version`, `answer_key`, `answer` |
| Derived attributes | Stored only where a business rule needs them and maintained by triggers | `exam.total_points` (BR9), `exam_session.free_seats` (BR6) |

### B1.2 Relations

Cross-table rules that need triggers or procedures are listed in `requirements.md` §4.

| Relation | Columns | Keys and constraints |
|---|---|---|
| `campus` | <u>campus_id</u>, name, city, district | UK(name) |
| `room` | <u>room_id</u>, campus_id, room_code, building, seat_count | UK(room_code); FK campus_id → campus; CHECK seat_count > 0 |
| `department` | <u>department_id</u>, name, head_instructor_id | UK(name); UK(head_instructor_id); FK (head_instructor_id, department_id) → instructor (instructor_id, department_id) DEFERRABLE INITIALLY DEFERRED, so the head must belong to the department |
| `instructor` | <u>instructor_id</u>, department_id, coordinator_id, first_name, last_name, email, hired_on | UK(email); UK(instructor_id, department_id) (target of the department head FK); FK department_id → department (deferrable); FK coordinator_id → instructor (nullable); CHECK coordinator_id <> instructor_id; deferred constraint trigger: coordinator_id IS NULL exactly for heads (A2) |
| `student` | <u>student_id</u>, student_no, first_name, last_name, home_city | UK(student_no) |
| `student_email` | <u>email</u>, student_id | FK student_id → student (NOT NULL). Under A3 an e-mail belongs to one student, so `email` alone is the candidate key; (student_id, email) would be a superkey but not minimal. |
| `course` | <u>course_id</u>, course_code, title, department_id, instructor_id | UK(course_code); FK → department; FK → instructor (NOT NULL) |
| `enrolment` | <u>student_id, course_id</u>, status, enrolled_at | FKs → student, course; CHECK status ∈ {ACTIVE, DROPPED, COMPLETED} |
| `topic` | <u>topic_id</u>, topic_code, name | UK(topic_code) |
| `question` | <u>question_id</u>, question_code, topic_id, author_id, question_type, difficulty, default_points, status, created_at, retired_at | UK(question_code); FK → topic; FK author_id → instructor; CHECK type ∈ 4 values; CHECK default_points > 0; CHECK (status='RETIRED') ⇔ retired_at NOT NULL |
| `question_version` | <u>question_id, version_no</u>, stem, numeric_unit, max_words, created_by, created_at | FK question_id → question; FK created_by → instructor; CHECK version_no ≥ 1, max_words > 0 |
| `question_option` | <u>question_id, version_no, label</u>, option_text | FK (question_id, version_no) → question_version; CHECK label ~ '^[A-Z]$' |
| `answer_key` | <u>question_id, version_no</u>, correct_label, expected_value, tolerance, model_answer | FK (question_id, version_no) → question_version; FK (question_id, version_no, correct_label) → question_option (MATCH SIMPLE: checked only when a label is given); CHECK exactly one of correct_label / expected_value / model_answer is not NULL; CHECK `(expected_value IS NULL) = (tolerance IS NULL)` and `tolerance ≥ 0`, so every numeric key has a tolerance (0 = exact, A18) |
| `exam` | <u>exam_id</u>, exam_code, course_id, exam_type, title, duration_minutes, pass_mark, total_points, fee, status, created_at | UK(exam_code); FK → course; CHECK exam_type ∈ 4 values; CHECK (exam_type ∈ {RETAKE, CERTIFICATE}) ⇔ fee NOT NULL; CHECK status ∈ {DRAFT, PUBLISHED, CLOSED} |
| `exam_question` | <u>exam_id, position</u>, question_id, version_no, points | UK(exam_id, question_id); FK exam_id → exam **ON DELETE CASCADE** (BR10); FK (question_id, version_no) → question_version; CHECK points > 0 |
| `exam_session` | <u>session_id</u>, exam_id, room_id, starts_at, capacity, free_seats, status, finalized_at | UK(room_id, starts_at); FK exam_id → exam **ON DELETE RESTRICT**; FK → room; CHECK free_seats BETWEEN 0 AND capacity (BR1); CHECK (status='FINALIZED') ⇔ finalized_at NOT NULL |
| `proctor_assignment` | <u>session_id, instructor_id</u>, role, status, assigned_at, withdrawn_at | FKs → exam_session, instructor; partial UK(session_id) WHERE role='CHIEF' AND status='ASSIGNED' |
| `registration` | <u>registration_id</u>, student_id, session_id, status, fee_amount, registered_at, cancelled_at, final_score, graded_at | FKs → student, exam_session; partial UK(student_id, session_id) WHERE status IN ('REGISTERED','CHECKED_IN','SUBMITTED','GRADED') (A11); CHECK status ∈ 6 values; `CHECK ((status = 'CANCELLED') = (cancelled_at IS NOT NULL))`; `CHECK ((status = 'GRADED') = (final_score IS NOT NULL))` and `CHECK ((status = 'GRADED') = (graded_at IS NOT NULL))`. Two separate CHECKs, because one combined CHECK `= (final_score IS NOT NULL AND graded_at IS NOT NULL)` would accept a non-GRADED row with only one of the two columns filled. |
| `payment` | <u>payment_id</u>, registration_id, amount, method, paid_at | FK → registration; CHECK amount > 0 |
| `seat_movement` | <u>movement_id</u>, session_id, registration_id, movement_type, delta, created_at | FK session_id → exam_session (nullable); FK registration_id → registration (nullable); CHECK: OPEN ⇒ session_id set, registration_id NULL, delta > 0; REGISTER ⇒ registration_id set, session_id NULL, delta = −1; CANCEL ⇒ registration_id set, session_id NULL, delta = +1; partial UK(session_id) WHERE OPEN; partial UK(registration_id, movement_type) |
| `attempt` | <u>attempt_id</u>, registration_id, checked_in_at, submitted_at | UK(registration_id); FK → registration |
| `answer` | <u>attempt_id, position</u>, answer_id, selected_label, numeric_response, text_response, answered_at | `answer_id` is an identity column, therefore NOT NULL, and UNIQUE (alternate key); FK attempt_id → attempt; CHECK at most one response column is not NULL |
| `marking_pass` | <u>answer_id, pass_no</u>, marker_id, points, marked_at, appeal_id | FK answer_id → answer(answer_id); FK marker_id → instructor (nullable = automatic); UK(appeal_id); FK (appeal_id, answer_id) → appeal (appeal_id, answer_id), MATCH SIMPLE, so an appeal pass must belong to the appealed answer |
| `appeal` | <u>appeal_id</u>, answer_id, reason, submitted_at, status, decided_by, decided_at | UK(answer_id); UK(appeal_id, answer_id) (target of the marking_pass FK); FK → answer(answer_id); FK decided_by → instructor; `CHECK ((status = 'PENDING') = (decided_at IS NULL))` and `CHECK ((status = 'PENDING') = (decided_by IS NULL))` |
| `audit_log` | <u>log_id</u>, table_name, record_key, column_name, old_value, new_value, changed_by, changed_at | no FKs (by design) |

25 relations. All 12 required table names are present.

**Relational schema diagram:** [`img/relational_schema.png`](img/relational_schema.png)
(source: `diagrams/relational_schema.mmd`).
- It was generated from the PostgreSQL catalog after creating exactly the tables, keys and
  foreign keys listed above.
- Every table and column in it matches this table.
- It shows PK, FK and UK columns, nullable columns and one line per foreign key.
- Partial unique indexes, CHECK constraints and triggers are not drawn; they are listed above
  and in `requirements.md` §4.

**Design choice in `seat_movement`.** The anchor is **either** `session_id` (OPEN row) **or**
`registration_id` (REGISTER/CANCEL rows), never both. Storing `session_id` on every row would make it
redundant on the REGISTER/CANCEL rows: there `registration_id` determines `session_id`, and
`registration_id` is not a key. Strictly, this is a **conditional** dependency, not a global FD:
OPEN rows have a NULL `registration_id` with different session ids. It causes the same update
anomaly as a 3NF violation on that subset of rows, so the design avoids it. The per-session ledger sum is computed by joining REGISTER/CANCEL rows to
`registration` (in `v_session_occupancy`).

---

## B2. Normalization of `legacy_results`

### B2.1 Abbreviations and given FDs

| Abbr. | Attribute | Abbr. | Attribute |
|---|---|---|---|
| E | exam_code | R | room_code |
| D | exam_date | B | room_building |
| C | course_code | Q | question_code |
| T | course_title | P | question_topic |
| S | student_no | K | bank_points |
| N | student_name | X | exam_points |
| M | student_emails | A | awarded_points |

R0 = (E, D, C, T, S, N, M, R, B, Q, P, K, X, A)

| FD | |
|---|---|
| f1 | E → D, C |
| f2 | C → T |
| f3 | S → N, M |
| f4 | E, S → R |
| f5 | R → B |
| f6 | Q → P, K |
| f7 | E, Q → X |
| f8 | E, S, Q → A |

Precondition: the decomposition is lossless only if these FDs really hold in the data. The
check script verifies each FD on the sample with a `GROUP BY … HAVING count(DISTINCT …) > 1`
query, which must return no rows (`sql/b2_lossless_check.sql`, step 1).

### B2.2 Removing the 1NF violation

`student_emails` (M) holds a list, for example `"ayse.kaya@pusula.example, ayse.k@mail.example"`,
so R0 is not in 1NF. There are two ways to fix this.

**Option (a), flatten in place (rejected).** Replace M by a single-valued `student_email` and
repeat the row once per e-mail.
- Every (exam, student, question) row of a student with *k* e-mails appears *k* times. With
  the sample in §B2.8, 13 rows become 13 + 5 + 5 = **23** rows (Ayşe and Zeynep each have 5 rows
  and 2 e-mails).
- `S → email` no longer holds. It becomes a multivalued dependency S ↠ email.
- The only candidate key grows to {E, S, Q, email}, because none of these four attributes
  appears on any right-hand side and {E, S, Q, email}⁺ = all.
- An FD-only BCNF decomposition of this relation ends with an all-key relation (E, S, Q, email),
  which still repeats each e-mail for every exam question. It is in BCNF but not in 4NF.
- A row-count or EXCEPT ALL comparison with the original export also stops matching unless the
  e-mails are re-aggregated.

**Option (b), split the multi-valued attribute off (chosen).**
- Because f3 gives S → M, R0 = π<sub>R0−M</sub>(R0) ⋈ π<sub>S,M</sub>(R0). This split is lossless
  by Heath's theorem: the common attribute S is a key of π<sub>S,M</sub>.
- π<sub>S,M</sub> is then unnested into `student_email(student_no, email_pos, email)`, one row per
  list element. `email_pos` is the element's position (WITH ORDINALITY).
  - FDs: (S, email_pos) → email, and (S, email) → email_pos, because an e-mail appears at most
    once in a student's list.
  - Candidate keys: {S, email_pos} and {S, email}. Both determinants are keys, so the relation
    is in BCNF.
  - If the order of the e-mails does not matter, `email_pos` can be dropped, which gives
    `student_email(S, email)`, all-key, also BCNF.
- The original string is rebuilt with `string_agg(email, ', ' ORDER BY email_pos)`. This round
  trip is exact only if the legacy values are **canonical**:
  - the separator is always `", "`
  - there is no extra whitespace and no empty element
  - no e-mail is repeated within one list
  - the column is never NULL

  The sample satisfies all four. For real legacy data, normalize both sides (or compare sorted
  arrays) before the EXCEPT ALL check.

Result of 1NF:
- **LR** = (E, D, C, T, S, N, R, B, Q, P, K, X, A), with the same number of rows as R0
  (13 in the sample)
- **student_email**(S, email_pos, email), with one row per (student, e-mail) (5 in the sample)

No row multiplication occurs. FDs on LR are f1, f2, f4–f8 and f3′: S → N.

### B2.3 Candidate keys with attribute closures

Attributes that never appear on a right-hand side are E, S and Q, so **every key of LR contains
{E, S, Q}**.

Closure of {E, S, Q} (applying FDs until nothing changes):

| Step | FD used | Closure so far |
|---|---|---|
| 0 | — | {E, S, Q} |
| 1 | f1 E → D, C | {E, S, Q, D, C} |
| 2 | f2 C → T | {E, S, Q, D, C, T} |
| 3 | f3′ S → N | {E, S, Q, D, C, T, N} |
| 4 | f4 E,S → R | {E, S, Q, D, C, T, N, R} |
| 5 | f5 R → B | {E, S, Q, D, C, T, N, R, B} |
| 6 | f6 Q → P, K | {E, S, Q, D, C, T, N, R, B, P, K} |
| 7 | f7 E,Q → X | {E, S, Q, D, C, T, N, R, B, P, K, X} |
| 8 | f8 E,S,Q → A | {E, S, Q, D, C, T, N, R, B, P, K, X, A} = **all 13 attributes** |

So {E, S, Q} is a superkey. Minimality, checked on its 2-element subsets:

| Set | Closure | All attributes? |
|---|---|---|
| {E, S} | {E, S, D, C, T, N, R, B} | no (Q, P, K, X, A missing) |
| {E, Q} | {E, Q, D, C, T, P, K, X} | no (S, N, R, B, A missing) |
| {S, Q} | {S, Q, N, P, K} | no |

Every key must contain E, S and Q, and {E, S, Q} is already a key. Any other superkey is a
proper superset of {E, S, Q} and therefore not minimal. **The only candidate key is
{E, S, Q}** = (exam_code, student_no, question_code). The same holds for the original R0: step
3 then also adds M, giving all 14 attributes.

Prime attributes: E, S, Q. All others are non-prime.

### B2.4 2NF

A 2NF violation is a non-prime attribute that depends on a *proper subset* of the key.

| FD (with transitive consequences) | Left side ⊂ key? | Violation |
|---|---|---|
| E → D, C (and T via f2) | {E} ⊂ {E,S,Q} | yes |
| S → N | {S} ⊂ key | yes |
| E,S → R (and B via f5) | {E,S} ⊂ key | yes |
| Q → P, K | {Q} ⊂ key | yes |
| E,Q → X | {E,Q} ⊂ key | yes |
| E,S,Q → A | full key | no |

Decomposition. At each step, an FD X → Y that holds in the current relation is used to split it
into (X ∪ Y) and (rest − Y). By **Heath's theorem** this binary split is lossless because the
common attributes X are a key of (X ∪ Y).

| Step | Relation split | FD used | New relation (key) | Remainder | Common attributes |
|---|---|---|---|---|---|
| 1 | LR | E → D, C, T | R1(<u>E</u>, D, C, T) | (E, S, N, R, B, Q, P, K, X, A) | {E}, key of R1 |
| 2 | remainder | S → N | student(<u>S</u>, N) | (E, S, R, B, Q, P, K, X, A) | {S}, key of student |
| 3 | remainder | E,S → R, B | R3(<u>E, S</u>, R, B) | (E, S, Q, P, K, X, A) | {E,S}, key of R3 |
| 4 | remainder | Q → P, K | question(<u>Q</u>, P, K) | (E, S, Q, X, A) | {Q}, key of question |
| 5 | remainder | E,Q → X | exam_question(<u>E, Q</u>, X) | result(<u>E, S, Q</u>, A) | {E,Q}, key of exam_question |

After step 5 every non-prime attribute depends on the whole key of its relation, so all
relations are in **2NF**. R1 and R3 still contain transitive dependencies.

### B2.5 3NF

A 3NF violation is X → A with X not a superkey and A non-prime.

| Relation | FD | Why it violates | Split (Heath) |
|---|---|---|---|
| R1(E, D, C, T) | C → T | C is not a key of R1; T is non-prime (E → C → T is transitive) | exam(<u>E</u>, D, C) + course(<u>C</u>, T); common {C} is the key of course |
| R3(E, S, R, B) | R → B | R is not a key of R3; B is non-prime | exam_seating(<u>E, S</u>, R) + room(<u>R</u>, B); common {R} is the key of room |

The whole decomposition (1NF, 2NF and 3NF steps) as a tree. Green boxes are the final
relations.

![B2 decomposition tree](img/b2_decomposition.png)

### B2.6 BCNF check and final relations

BCNF requires every non-trivial FD X → Y in the relation, including FDs implied by F and
projected onto it, to have a superkey X. For each relation, the closures of its attribute
subsets were computed under F and intersected with the relation's attributes.

| Final relation | Key | Non-trivial projected FDs | BCNF? |
|---|---|---|---|
| exam(E, D, C) | E | E → D, C. {D}⁺∩ = {D}, {C}⁺∩ = {C} (T is not in the relation), {D,C}⁺∩ = {D,C} | yes |
| course(C, T) | C | C → T | yes |
| student(S, N) | S | S → N | yes |
| student_email(S, email_pos, email) | (S, email_pos) and (S, email) | S,email_pos → email; S,email → email_pos | yes |
| room(R, B) | R | R → B | yes |
| question(Q, P, K) | Q | Q → P, K. P and K determine nothing. | yes |
| exam_seating(E, S, R) | (E, S) | E,S → R. {R}⁺∩ = {R}, {E,R}⁺∩ = {E,R}, {S,R}⁺∩ = {S,R}. No FD has R on the left that reaches E or S. | yes |
| exam_question(E, Q, X) | (E, Q) | E,Q → X. {E}⁺∩ = {E}, {Q}⁺∩ = {Q} | yes |
| result(E, S, Q, A) | (E, S, Q) | E,S,Q → A. No proper subset of {E,S,Q} reaches A ({E,S}⁺, {E,Q}⁺ and {S,Q}⁺ do not contain A; see §B2.3). | yes |

The 3NF relations were already in BCNF, so no further split was needed. This is expected: a
relation can be in 3NF but not BCNF only if some FD X → A has a **prime** A and a non-superkey
X. Here no FD determines E, S or Q, so that cannot happen. (B3 shows a case where it does.)

**Cross-check.** The 3NF synthesis algorithm gives the same schema. F has no redundant FD and
no extraneous left-hand-side attribute, so it is a canonical cover. Written with single-attribute
right-hand sides it is a minimal cover. Grouping by left-hand side gives one relation per group: (E,D,C), (C,T), (S,N), (E,S,R), (R,B), (Q,P,K),
(E,Q,X), (E,S,Q,A). It also contains a relation with the key {E,S,Q}.

**Mapping to the project schema.**

| B2 relation | Project table(s) | Notes |
|---|---|---|
| exam | exam, exam_session | the date belongs to the session |
| course | course | |
| student | student | |
| student_email | student_email | |
| room | room | |
| question | question | `bank_points` = `default_points` |
| exam_question | exam_question | `exam_points` = `points`; plus the version |
| exam_seating | registration + exam_session.room_id | |
| result | answer + marking_pass | |

### B2.7 Lossless join and dependency preservation

**Lossless join.** The final schema is produced by 7 binary splits: §B2.4 steps 1–5 and §B2.5
two splits. Each split uses an FD X → Y that holds in the relation being split, and the common
attributes X are a key of one of the two parts (Heath's theorem). A sequence of lossless binary
decompositions is lossless, so

`LR = result ⋈ exam_seating ⋈ exam_question ⋈ exam ⋈ course ⋈ student ⋈ room ⋈ question`

The join attributes are exactly the shared columns: (E,S), (E,Q), E, C, S, R, Q. Together with
the 1NF step (§B2.2), R0 can be rebuilt from LR and student_email.

**Dependency preservation.** Each FD of F′ = {f1, f2, f3′, f4, …, f8} lies entirely inside one
final relation:

| FD | Relation |
|---|---|
| f1 | exam |
| f2 | course |
| f3′ | student |
| f4 | exam_seating |
| f5 | room |
| f6 | question |
| f7 | exam_question |
| f8 | result |

So the union of the projected FD sets implies F′, and every FD can be enforced by the PK of a
single table, with no join needed. The e-mail part of f3 is no longer an FD after 1NF. It is
represented by `student_email` (one row per e-mail).

### B2.8 EXCEPT ALL check on sample data

Full runnable script: `sql/b2_lossless_check.sql`. It uses TEMP tables only.

Sample (13 rows): exams FA-MID-2026 (3 students × 3 questions) and WP-FIN-2026 (2 students × 2
questions).
- Ayşe Kaya and Zeynep Aydın have 2 e-mails each; Mehmet Demir has 1.
- Q-GEN-001 appears in both exams with `bank_points = 4`, but `exam_points = 5` in FA-MID-2026
  and `3` in WP-FIN-2026.

Core of the check:

```sql
-- rebuild LR from the BCNF relations
CREATE TEMP VIEW reconstructed AS
SELECT exam_code, exam_date, course_code, course_title, student_no, student_name,
       room_code, room_building, question_code, question_topic,
       bank_points, exam_points, awarded_points
FROM b_result
JOIN b_exam_seating  USING (exam_code, student_no)
JOIN b_exam_question USING (exam_code, question_code)
JOIN b_exam          USING (exam_code)
JOIN b_course        USING (course_code)
JOIN b_student       USING (student_no)
JOIN b_room          USING (room_code)
JOIN b_question      USING (question_code);

-- multiset difference in both directions
SELECT 'r_1nf EXCEPT ALL reconstructed' AS direction, count(*) AS rows_left
FROM (SELECT * FROM r_1nf EXCEPT ALL SELECT * FROM reconstructed) d
UNION ALL
SELECT 'reconstructed EXCEPT ALL r_1nf', count(*)
FROM (SELECT * FROM reconstructed EXCEPT ALL SELECT * FROM r_1nf) d;
```

`EXCEPT ALL` is used instead of `EXCEPT` because the reconstruction must give the same
**multiset**. Plain `EXCEPT` removes duplicates, so it would hide extra copies of a row, for
example from a wrong join. Script step 7b shows this with a deliberately duplicated row. Script
step 6 repeats the two-way check against the **original** export, rebuilding `student_emails`
with `string_agg … ORDER BY email_pos`. Step 7a shows that joining the un-aggregated e-mail
table gives 23 rows instead of 13.

Recorded run:
- Date: 2026-11-27, fresh database, using the command in `README.md` (`ON_ERROR_STOP=1`,
  `pipefail`)
- Server: PostgreSQL 16.15
- Exit code 0, no `ERROR` lines, assertion NOTICE "all assertions passed"
- Raw output: `docs/b2_output.txt`. Its last line is the `select version()` result.

| Script step | Expected result | Recorded output |
|---|---|---|
| 1 — FD checks | 0 rows | `(0 rows)` |
| 2 — row counts | legacy 13, r_1nf 13, student_email 5, flattened in place 23 | 13, 13, 5, 23 |
| 3 — `ADD PRIMARY KEY` on 8 relations | all succeed | 8 × `ALTER TABLE`, no error |
| 5 — EXCEPT ALL both directions vs r_1nf | 0 and 0; row counts 13 = 13 | 0 and 0; 13 and 13 |
| 6 — EXCEPT ALL both directions vs original export | 0 and 0 | 0 and 0 |
| 7a — join with un-aggregated e-mails | 23 vs 13 | 23 vs 13 |
| 7b — EXCEPT vs EXCEPT ALL on a duplicated row | 0 vs 1 | 0 vs 1 |
| 8 — assertions (raise an exception on any non-zero difference) | NOTICE, exit code 0 | `NOTICE: B2 lossless check: all assertions passed`, exit code 0 |

Negative control: a copy of the script with one row deleted from `b_room` before the rejoin
failed as intended. Step 5 showed 2 rows left, step 8 raised
`ERROR: r_1nf EXCEPT ALL reconstructed: 2 rows`, and the command exited with code 3 without
writing the version line.

`tests/b2_negative_check.sh` runs the check and such controls in one command (output:
`docs/b2_negative_output.txt`, ending with a summary table). It runs the unchanged script first,
which must pass, and then seven broken copies. In each copy the change is inserted just before
the assertions of step 8, followed by a difference report: for each of the four EXCEPT ALL
comparisons it prints the number of differing rows and every key (exam_code, student_no,
question_code) involved. It then classifies the keys of each pair (1NF vs rejoin, export vs
rebuilt export) as **lost** (only on the source side), **extra** (only on the rebuilt side) or
**changed** (on both sides, with different rows or multiplicity). The classification checks
itself: the categories must not overlap and their counts must add up to the number of differing
keys, printed as "total"; otherwise the copy stops with "categories inconsistent".

| Change | Assertion raised | Exit code |
|---|---|---|
| one value of the source export: an awarded point in `legacy_results` lowered by 1 | `legacy EXCEPT ALL reconstructed_original: 1 rows` | 3 |
| one value of a decomposed relation: the building of room KDK-A101 in `b_room` | `r_1nf EXCEPT ALL reconstructed: 8 rows` | 3 |
| one row of a decomposed relation: room KDK-A101 deleted from `b_room` | `r_1nf EXCEPT ALL reconstructed: 8 rows` | 3 |
| one row of the source export duplicated with all field values kept | `legacy EXCEPT ALL reconstructed_original: 1 rows` | 3 |
| two different keys at the same time: an awarded point of (FA-MID-2026, 2026001, Q-ACC-002) and of (FA-MID-2026, 2026003, Q-ACC-001) lowered by 1 | `legacy EXCEPT ALL reconstructed_original: 2 rows` | 3 |
| a new source key (FA-MID-2026, 2026001, Q-ACC-003) added to the export, `r_1nf`, `b_question` and `b_result`, but not to `b_exam_question` | `r_1nf EXCEPT ALL reconstructed: 1 rows` | 3 |
| one lost and one changed key together: the change above plus an awarded point of (FA-MID-2026, 2026003, Q-ACC-001) changed in `b_result` | `r_1nf EXCEPT ALL reconstructed: 2 rows` | 3 |

KDK-A101 appears in 8 of the 13 rows, so 8 rows no longer rejoin. The source change affects one
row of the original export, so only the round trip to the original (step 6) differs.

The duplicate tests the reason for using EXCEPT ALL (step 7b). Before the assertions, the copy
prints and checks that nothing but the multiplicity changed:

```
NOTICE:  duplicated row key (exam_code, student_no, question_code) = (FA-MID-2026, 2026001, Q-ACC-002): multiplicity 1 -> 2
NOTICE:  EXCEPT ALL export -> rebuilt: 1 row, key (FA-MID-2026, 2026001, Q-ACC-002); rebuilt -> export: 0 rows
NOTICE:  set EXCEPT: 0 / 0 rows (a set-based check would pass)
ERROR:   legacy EXCEPT ALL reconstructed_original: 1 rows
```

If the multiplicity were not 1 → 2, the EXCEPT ALL difference were another key or more than one
row, or set EXCEPT found a difference, the copy would stop with another message and the case
would fail. A run with a duplicate whose awarded points were also changed was tried and stopped
with "duplicate case is not a pure multiplicity change" as intended.

The two-key case checks that the report names every differing key, not only the first one:

```
NOTICE:  difference report: r_1nf -> reconstructed: 0 row(s)
NOTICE:  difference report: reconstructed -> r_1nf: 0 row(s)
NOTICE:  difference report: legacy -> rebuilt original: 2 row(s), 2 key(s): (FA-MID-2026, 2026001, Q-ACC-002); (FA-MID-2026, 2026003, Q-ACC-001)
NOTICE:  difference report: rebuilt original -> legacy: 2 row(s), 2 key(s): (FA-MID-2026, 2026001, Q-ACC-002); (FA-MID-2026, 2026003, Q-ACC-001)
ERROR:   legacy EXCEPT ALL reconstructed_original: 2 rows
```

Both keys must appear in both directions of the round trip, and the 1NF rejoin must show no
difference; otherwise the case fails. A run with a report that kept only one key per comparison
was tried and failed this case as intended.

The last case checks that a key lost in the rejoin is reported separately. The new key has no
row in `b_exam_question`, so the natural join drops it:

```
NOTICE:  difference report: r_1nf -> reconstructed: 1 row(s), 1 key(s): (FA-MID-2026, 2026001, Q-ACC-003)
NOTICE:  difference report: reconstructed -> r_1nf: 0 row(s)
NOTICE:  difference report: r_1nf vs reconstructed keys: lost 1 key(s): (FA-MID-2026, 2026001, Q-ACC-003); extra 0 key(s); changed 0 key(s)
NOTICE:  difference report: legacy vs rebuilt original keys: lost 1 key(s): (FA-MID-2026, 2026001, Q-ACC-003); extra 0 key(s); changed 0 key(s)
ERROR:   r_1nf EXCEPT ALL reconstructed: 1 rows
```

The other cases are classified as expected: a changed value or a duplicate gives a changed key,
a deleted room loses its 8 keys. A run with a classification that reported lost keys as changed
was tried and failed the lost-key case and the deleted-room case as intended.

The mixed case checks that the categories and their counts stay apart when a lost and a changed
key occur together:

```
NOTICE:  difference report: r_1nf -> reconstructed: 2 row(s), 2 key(s): (FA-MID-2026, 2026001, Q-ACC-003); (FA-MID-2026, 2026003, Q-ACC-001)
NOTICE:  difference report: reconstructed -> r_1nf: 1 row(s), 1 key(s): (FA-MID-2026, 2026003, Q-ACC-001)
NOTICE:  difference report: r_1nf vs reconstructed keys: lost 1 key(s): (FA-MID-2026, 2026001, Q-ACC-003); extra 0 key(s); changed 1 key(s): (FA-MID-2026, 2026003, Q-ACC-001); total 2 differing key(s)
NOTICE:  difference report: legacy vs rebuilt original keys: lost 1 key(s): (FA-MID-2026, 2026001, Q-ACC-003); extra 0 key(s); changed 1 key(s): (FA-MID-2026, 2026003, Q-ACC-001); total 2 differing key(s)
ERROR:   r_1nf EXCEPT ALL reconstructed: 2 rows
```

The lost key has a row on one side only, the changed key on both sides, so the two directions
count 2 and 1 rows while the classification counts 1 lost + 1 changed = 2 keys. A run with a
classification that also counted lost keys as changed was tried: the self-check stopped it with
"categories inconsistent: lost 1, extra 0, changed 1, total 1, overlapping 1" and the lost-key,
mixed and deleted-room cases failed as intended.

Conclusion:
- On the sample, the given FDs hold.
- The BCNF decomposition rejoins to exactly the 1NF relation as a multiset.
- Adding the e-mail lists back gives exactly the original export.
- So the decomposition is lossless for this data, which agrees with the Heath-theorem argument
  in §B2.7.

### B2.9 Additional question: why are `bank_points` and `exam_points` different attributes?

They have **different determinants**, so they are different facts:

- `bank_points` depends on the question alone: `question_code → bank_points`. It is the
  question bank's default value *now*.
- `exam_points` depends on the question *within an exam*: `exam_code, question_code →
  exam_points`. It is the value the exam was built and marked with.

Merging them into one attribute would force `question_code → exam_points`. Every exam would then
have to use the bank value, and changing the bank value would change the totals of every past
exam. BR4 forbids exactly that: an exam question stores the version and the points *as they were
when the exam was created*. Revising the question or changing its default points must not change
old exams, attempts or grades. In the sample, Q-GEN-001 has `bank_points = 4` but is worth 5 in
FA-MID-2026 and 3 in WP-FIN-2026. If the bank value later changes to 6, both exams keep 5 and 3.
In the project schema this is `question.default_points` versus `exam_question.points`, the latter
copied when the row is inserted.

---

## B3. `grader_assignment(exam_id, topic_id, grader_id)` — 3NF but not BCNF

Abbreviations: E = exam_id, T = topic_id, G = grader_id.

**FDs from the description**

| FD | From the text |
|---|---|
| g1: E, T → G | "For one exam and topic, exactly one grader marks the open-ended answers" |
| g2: G → T | "Each grader specializes in exactly one topic" |
| — | "A grader may work in several exams", so G ↛ E. Also E ↛ T and E ↛ G (an exam has several topics). |

**Candidate keys**
- E never appears on a right-hand side, so every key contains E. {E}⁺ = {E}, so E alone is not
  a key.
- {E, T}⁺: {E, T} → (g1) {E, T, G} = all. It is a key, because {E} and {T} alone are not.
- {E, G}⁺: {E, G} → (g2) {E, G, T} = all. It is a key, because {E}⁺ = {E} and {G}⁺ = {G, T}.
- {T, G}⁺ = {T, G}. It does not contain E, so it is not a key.

**Candidate keys: {E, T} and {E, G}.** Prime attributes: E, T, G, which means all attributes are
prime.

**3NF.** For every non-trivial FD X → A, either X is a superkey or A is prime.
- g1: {E, T} is a superkey. ✓
- g2: {G} is not a superkey, but T is prime (T ∈ {E, T}). ✓

The relation **is in 3NF**.

**Not BCNF.** BCNF requires every non-trivial FD to have a superkey on the left. For g2, {G}⁺ =
{G, T} ≠ {E, T, G}, so G is not a superkey. **g2 violates BCNF.** Effect on the data: the fact
"grader g teaches topic t" is repeated for every exam g works in. If it is changed in one row and
not the others, the data becomes inconsistent.

**BCNF decomposition on g2**
- `grader_topic(G, T)`: key G, FD g2
- `exam_grader(E, G)`: key {E, G}, no non-trivial FD (E ↛ G, G ↛ E)

Lossless by Heath's theorem: the common attribute G is the key of `grader_topic`. Both relations
are in BCNF.

**Lost dependency.** g1 (E, T → G) needs E, T and G together, which are now in different tables.
The projected FDs are {G → T} on `grader_topic` and none on `exam_grader`. Under {G → T},
{E, T}⁺ = {E, T}, which does not contain G. So g1 is **not implied** by the projections: the
decomposition is **not dependency-preserving**. No single table can enforce "at most one grader
per (exam, topic)".

![B3 decomposition](img/b3_decomposition.png)

**How to enforce g1 after BCNF**
1. **Trigger (keeps BCNF).** A BEFORE INSERT/UPDATE trigger on `exam_grader` rejects the row if
   another grader with the same topic is already assigned to the same exam:
   `EXISTS (SELECT 1 FROM exam_grader eg JOIN grader_topic gt USING (grader_id) WHERE eg.exam_id
   = NEW.exam_id AND gt.topic_id = (SELECT topic_id FROM grader_topic WHERE grader_id =
   NEW.grader_id) AND eg.grader_id <> NEW.grader_id AND NOT (TG_OP = 'UPDATE' AND eg.exam_id =
   OLD.exam_id AND eg.grader_id = OLD.grader_id))`.
   - The last condition excludes the row being updated, which is still visible in a BEFORE
     UPDATE trigger.
   - A matching trigger on `grader_topic` must reject a topic change that would create a
     duplicate in **any** exam the grader works in.
   - Concurrency: under READ COMMITTED, two concurrent writes could both pass the check.
     Per-row locks are not enough, because the conflicting writes can touch **different**
     graders. Example: G1 (topic T1) works in E1, and G2 has topic T2.
     - T1 changes G1's topic to T2 and sees no other T2 grader in E1.
     - At the same time, T2 assigns G2 to E1 and still sees G1 with topic T1.
     - Both commit, and E1 now has two T2 graders.

     Two correct options:
     - **One serialization point**: every `exam_grader` write and every topic change on
       `grader_topic` first takes the same transaction-level lock,
       `pg_advisory_xact_lock(hashtext('grader_assignment'))`, and only then checks. This
       serializes all such changes, which is acceptable for a table that changes rarely.
     - **SERIALIZABLE** isolation for these transactions, with a retry on serialization failure
       (SQLSTATE 40001).

2. **Declarative alternative (controlled redundancy).** Keep the topic in the assignment table,
   `exam_grader(E, G, T)`, with:
   - `UNIQUE (grader_id, topic_id)` on `grader_topic`
   - a composite FK `(grader_id, topic_id) → grader_topic (grader_id, topic_id) ON UPDATE CASCADE`
   - `UNIQUE (exam_id, topic_id)`, which enforces g1

   The FK guarantees that the copied topic always equals the grader's topic, so the redundancy
   cannot become inconsistent. The price is that this table is again 3NF but not BCNF. This is
   the usual 3NF-versus-BCNF trade-off: 3NF can always be made dependency-preserving, BCNF cannot.

**Note.** The FD g1 says **at most one** grader per (exam, topic). The story's "exactly one" also
needs existence: every exam/topic that has open-ended answers must have a grader. No FD expresses
that. It would need a separate check, for example before marking starts.

*(B3 is a standalone exercise. The S2 project schema has no grader–topic specialization rule, so
these tables are not part of `exam`.)*

---

## B4. FDs and BCNF for four project tables

Method: list the FDs that follow from the business meaning, determine the candidate keys, and
check that every non-trivial FD's left side is a superkey. Cross-table rules (derived totals,
consistency with other tables) are not FDs *inside* the relation and are handled by triggers.

### B4.1 `answer` (line/detail table)

`answer(answer_id, attempt_id, position, selected_label, numeric_response, text_response, answered_at)`

- FDs:
  - attempt_id, position → answer_id, selected_label, numeric_response, text_response,
    answered_at
  - answer_id → attempt_id, position, selected_label, numeric_response, text_response,
    answered_at
- Candidate keys: {attempt_id, position} (weak-entity identifier, PK) and {answer_id}
  (surrogate, UK).
- No other FDs:
  - `position` alone determines nothing, because position 3 is a different question in each
    exam.
  - A response value does not determine its row.
  - Awarded points are **not** stored here. They are the sum of `marking_pass.points`, so there
    is no stored derived value that could depend on the response.
- Every non-trivial FD has a key on the left → **BCNF**.
- Design note: `exam_id` is deliberately **not** stored in `answer`.
  - Adding it, for example to allow an FK (exam_id, position) → exam_question, would add
    attempt_id → exam_id with a non-key left side, which is a partial dependency and breaks 2NF.
  - The rule "position must exist in the attempt's exam" is therefore enforced by a trigger.
    This is the same trade-off as in B3.
  - The trigger is only sufficient if the attempt's exam cannot change later. So
    `attempt.registration_id`, `registration.session_id` and `exam_session.exam_id` are
    immutable after insert (`requirements.md` §4.1).

### B4.2 `exam_question`

`exam_question(exam_id, position, question_id, version_no, points)`

- FDs:
  - exam_id, position → question_id, version_no, points
  - exam_id, question_id → position, version_no, points (a question appears at most once per
    exam, A8)
- Candidate keys: {exam_id, position} (PK) and {exam_id, question_id} (UK).
- Dependencies that do **not** hold:
  - question_id ↛ version_no, because different exams may use different versions
  - question_id ↛ points and (question_id, version_no) ↛ points, because the points are copied
    per exam (BR4)
  - position ↛ anything
- All non-trivial FDs have a candidate key on the left → **BCNF**.

### B4.3 `registration`

`registration(registration_id, student_id, session_id, status, fee_amount, registered_at, cancelled_at, final_score, graded_at)`

- FDs: registration_id → all other attributes.
- Candidate key: {registration_id} only.
  - (student_id, session_id) is **not** a key: after a CANCELLED registration the student may
    register again for the same session. Uniqueness is only partial (WHERE status IN
    ('REGISTERED','CHECKED_IN','SUBMITTED','GRADED'), A11).
- Dependencies that do not hold:
  - session_id ↛ fee_amount, because the fee is **copied at registration time** (A10). If the
    exam fee changes, two registrations for the same session can carry different fees, so the
    value is a fact about the registration, not the session.
  - session_id ↛ status and student_id ↛ anything.
  - `exam_id` is not stored. It would add session_id → exam_id, a transitive dependency. The
    "one active registration per exam" rule (BR2) is enforced in the procedure and a trigger.
- **BCNF**.

### B4.4 `exam_session`

`exam_session(session_id, exam_id, room_id, starts_at, capacity, free_seats, status, finalized_at)`

- FDs:
  - session_id → all
  - room_id, starts_at → all (a room hosts at most one session starting at a given time)
- Candidate keys: {session_id} and {room_id, starts_at}.
- Dependencies that do not hold:
  - room_id ↛ capacity, because a session may use fewer seats than the room has (BR1: capacity
    ≤ seat_count, enforced by a cross-table trigger)
  - exam_id ↛ room_id or starts_at, because an exam has several sessions
- `free_seats` is a derived value (= Σ ledger rows, BR6). The derivation is a cross-table
  aggregate, not an FD inside this relation. Within the relation it depends only on the key.
- **BCNF**.

The same reasoning applies to the other relations listed in B1.2. This claim depends on three
conditions:
- it covers the FDs that follow from the stated business rules and assumptions A1–A23
- every alternate key column is NOT NULL
- a few rules hold only on a subset of rows and are therefore enforced by CHECKs or partial
  unique indexes, not treated as FDs. Examples: `movement_type → delta` for REGISTER/CANCEL
  rows; `appeal_id` unique only where it is not NULL; at most one ASSIGNED CHIEF.

Under these conditions each relation has only FDs whose left side is one of its candidate keys. The two places where a non-key FD would have appeared
(`exam_id` in `answer`/`registration`, `session_id` on every `seat_movement` row) were designed
out on purpose.
