# ER Model — S2 Quiz & Exam Platform

Part A3–A4 of Project 03. The relational mapping (B1) is in `normalization.md`.

## 1. Checklist against Part A3–A4

| Requirement | Where it is satisfied |
|---|---|
| At least 14 entity types, each with attributes and a PK | 21 entity types, listed in §2 |
| Cardinality and total/partial participation of every relationship | Mermaid diagrams (§3: overview, four area diagrams, complete diagram) and participation table (§4) |
| At least one weak entity | QUESTION_VERSION, QUESTION_OPTION, ANSWER, MARKING_PASS, plus ANSWER_KEY as a 1:1 dependent entity (§5) |
| At least two M:N relationships with attributes | EXAM–QUESTION_VERSION (points, position); INSTRUCTOR–EXAM_SESSION proctor assignment (role, status); STUDENT–COURSE enrolment (status, enrolled_at) (§6) |
| At least one self relationship | INSTRUCTOR coordinates INSTRUCTOR (§7) |
| Specialization/generalization decision and justification | QUESTION → four question types: EER diagram, subtype table, alternatives and decision (§8) |

## 2. Entity types

Notation:
- PK = primary key
- *partial key* = discriminator of a weak entity
- UK = alternate (unique) key
- {multi} = multi-valued attribute
- (derived) = value computed from other data and stored for performance

Foreign keys are relational details and appear only in `normalization.md`.

Abbreviations: **MC** = MULTIPLE_CHOICE, **TF** = TRUE_FALSE (the database values are always
the full names).

| # | Entity type | Kind | Key | Other attributes |
|---|---|---|---|---|
| 1 | CAMPUS | strong | PK `campus_id`; UK `name` | city, district |
| 2 | ROOM | strong | PK `room_id`; UK `room_code` | building, seat_count |
| 3 | DEPARTMENT | strong | PK `department_id`; UK `name` | — |
| 4 | INSTRUCTOR | strong | PK `instructor_id`; UK `email` | first_name, last_name, hired_on |
| 5 | STUDENT | strong | PK `student_id`; UK `student_no` | first_name, last_name, home_city, email {multi} |
| 6 | COURSE | strong | PK `course_id`; UK `course_code` | title |
| 7 | TOPIC | strong | PK `topic_id`; UK `topic_code` | name |
| 8 | QUESTION | strong, **supertype** | PK `question_id`; UK `question_code` | question_type (discriminator), difficulty, default_points, status (ACTIVE/RETIRED), created_at, retired_at |
| 9 | QUESTION_VERSION | **weak** (owner QUESTION) | *partial key* `version_no` | stem, numeric_unit (NUMERIC only), max_words (OPEN_ENDED only), created_at |
| 10 | QUESTION_OPTION | **weak** (owner QUESTION_VERSION) | *partial key* `label` (A, B, …) | option_text |
| 11 | ANSWER_KEY | **weak**, 1:1 with QUESTION_VERSION (no partial key; identified by its version) | — | correct_label (MC/TF), expected_value and tolerance (NUMERIC), model_answer (OPEN_ENDED) |
| 12 | EXAM | strong | PK `exam_id`; UK `exam_code` | exam_type, title, duration_minutes, pass_mark, total_points (derived, BR9), fee, status (DRAFT/PUBLISHED/CLOSED), created_at |
| 13 | EXAM_SESSION | strong | PK `session_id`; UK (`room`, `starts_at`) | starts_at, capacity, free_seats (derived, BR6), status, finalized_at |
| 14 | REGISTRATION | strong, **associative** (STUDENT–EXAM_SESSION) | PK `registration_id` | status, fee_amount (copied), registered_at, cancelled_at, final_score, graded_at |
| 15 | PAYMENT | strong | PK `payment_id` | amount, method, paid_at |
| 16 | SEAT_MOVEMENT | strong | PK `movement_id` | movement_type (OPEN/REGISTER/CANCEL), delta, created_at |
| 17 | ATTEMPT | strong | PK `attempt_id` | checked_in_at, submitted_at |
| 18 | ANSWER | **weak** (owners ATTEMPT and EXAM_QUESTION) | *partial key* `position`; UK `answer_id` (surrogate, for procedures) | selected_label, numeric_response, text_response, answered_at |
| 19 | MARKING_PASS | **weak** (owner ANSWER) | *partial key* `pass_no` | points, marked_at |
| 20 | APPEAL | strong | PK `appeal_id` | reason, submitted_at, status (PENDING/ACCEPTED/REJECTED), decided_at |
| 21 | AUDIT_LOG | strong, standalone | PK `log_id` | table_name, record_key, column_name, old_value, new_value, changed_by, changed_at |

Relationship types that carry attributes (not counted above):
- ENROLMENT: STUDENT–COURSE
- EXAM_QUESTION: EXAM–QUESTION_VERSION, associative with partial key `position`
- PROCTOR_ASSIGNMENT: INSTRUCTOR–EXAM_SESSION

Subtypes of QUESTION (not counted above):
- MULTIPLE_CHOICE
- TRUE_FALSE
- NUMERIC
- OPEN_ENDED

## 3. ER diagram (Mermaid)

Mermaid conventions:
- crow's-foot ends: `||` exactly one, `|o` zero or one, `|{` one or more, `o{` zero or more
- the **minimum** at the far end of a line gives the participation of the near entity: minimum 1 means total, minimum 0 means partial
- solid lines (`--`) are **identifying** relationships of weak or associative entities
- dashed lines (`..`) are non-identifying

Mermaid cannot draw specialization, multi-valued attributes, relationship attributes on a
diamond, or derived attributes. These are given in §4–§8 and as attribute comments.

The model is shown in three ways, from the easiest to read to the most detailed:
- **3.1 Overview**: all 24 entity boxes and all 35 relationships, without attributes. Start here.
- **3.2 Detail by area**: the attributes of each entity, in four smaller diagrams. Each
  relationship appears in exactly one of them: the area of its "many" (child) side. A box
  without attributes is an entity that is detailed in another area.
- **3.3 Complete diagram**: everything in one diagram. This is the master; 3.1 and 3.2 are
  generated from it with `diagrams/make_er_views.py`, which also checks that every entity
  and every relationship is covered.

### 3.1 Overview

```mermaid
erDiagram
    direction LR
    AUDIT_LOG
    CAMPUS ||..o{ ROOM : "has"
    DEPARTMENT ||..|{ INSTRUCTOR : "employs"
    INSTRUCTOR ||..o| DEPARTMENT : "heads"
    INSTRUCTOR |o..o{ INSTRUCTOR : "coordinates"
    DEPARTMENT ||..o{ COURSE : "offers"
    INSTRUCTOR ||..o{ COURSE : "teaches"
    STUDENT ||--o{ ENROLMENT : "enrols"
    COURSE ||--o{ ENROLMENT : "has"
    TOPIC ||..o{ QUESTION : "classifies"
    INSTRUCTOR ||..o{ QUESTION : "authors"
    QUESTION ||--|{ QUESTION_VERSION : "has version"
    QUESTION_VERSION ||--o{ QUESTION_OPTION : "offers"
    QUESTION_VERSION ||--o| ANSWER_KEY : "is keyed by"
    COURSE ||..o{ EXAM : "is assessed by"
    EXAM ||--o{ EXAM_QUESTION : "contains"
    QUESTION_VERSION ||..o{ EXAM_QUESTION : "is used in"
    EXAM ||..o{ EXAM_SESSION : "is held in"
    ROOM ||..o{ EXAM_SESSION : "hosts"
    EXAM_SESSION ||--o{ PROCTOR_ASSIGNMENT : "is proctored by"
    INSTRUCTOR ||--o{ PROCTOR_ASSIGNMENT : "proctors"
    STUDENT ||..o{ REGISTRATION : "makes"
    EXAM_SESSION ||..o{ REGISTRATION : "receives"
    REGISTRATION ||..o{ PAYMENT : "is paid by"
    EXAM_SESSION |o..|| SEAT_MOVEMENT : "is opened by"
    REGISTRATION |o..|{ SEAT_MOVEMENT : "moves seat"
    REGISTRATION ||..o| ATTEMPT : "produces"
    ATTEMPT ||--o{ ANSWER : "contains"
    EXAM_QUESTION ||--o{ ANSWER : "is answered in"
    ANSWER ||--o{ MARKING_PASS : "is marked by"
    INSTRUCTOR |o..o{ MARKING_PASS : "marks"
    ANSWER ||..o| APPEAL : "is appealed by"
    INSTRUCTOR |o..o{ APPEAL : "decides"
    APPEAL |o..o| MARKING_PASS : "allows"
    INSTRUCTOR ||..o{ QUESTION_VERSION : "creates"
    QUESTION_OPTION |o..o| ANSWER_KEY : "is the correct option in"
```

PNG: [`img/er_overview.png`](img/er_overview.png)

### 3.2 Detail by area

#### 3.2.1 Organization and people

Campuses and rooms, departments and instructors (with the department head and the coordinator self relationship), students, courses and enrolments.

```mermaid
erDiagram
    CAMPUS {
        int campus_id PK
        string name UK
        string city
        string district
    }
    ROOM {
        int room_id PK
        string room_code UK
        string building
        int seat_count
    }
    DEPARTMENT {
        int department_id PK
        string name UK
    }
    INSTRUCTOR {
        int instructor_id PK
        string email UK
        string first_name
        string last_name
        date hired_on
    }
    STUDENT {
        int student_id PK
        string student_no UK
        string first_name
        string last_name
        string home_city
        string email "multi-valued"
    }
    COURSE {
        int course_id PK
        string course_code UK
        string title
    }
    ENROLMENT {
        string status "ACTIVE, DROPPED, COMPLETED"
        timestamp enrolled_at
    }
    CAMPUS ||..o{ ROOM : "has"
    DEPARTMENT ||..|{ INSTRUCTOR : "employs"
    INSTRUCTOR ||..o| DEPARTMENT : "heads"
    INSTRUCTOR |o..o{ INSTRUCTOR : "coordinates"
    DEPARTMENT ||..o{ COURSE : "offers"
    INSTRUCTOR ||..o{ COURSE : "teaches"
    STUDENT ||--o{ ENROLMENT : "enrols"
    COURSE ||--o{ ENROLMENT : "has"
```

PNG: [`img/er_area_1_organization.png`](img/er_area_1_organization.png)

#### 3.2.2 Question bank

Topics, questions, versions, options and answer keys. INSTRUCTOR is shown without attributes because it is detailed in 3.2.1.

```mermaid
erDiagram
    TOPIC {
        int topic_id PK
        string topic_code UK
        string name
    }
    QUESTION {
        int question_id PK
        string question_code UK
        string question_type "MULTIPLE_CHOICE, TRUE_FALSE, NUMERIC, OPEN_ENDED"
        string difficulty
        decimal default_points
        string status "ACTIVE or RETIRED"
        timestamp created_at
        timestamp retired_at
    }
    QUESTION_VERSION {
        int version_no PK "partial key"
        string stem
        string numeric_unit "NUMERIC only"
        int max_words "OPEN_ENDED only"
        timestamp created_at
    }
    QUESTION_OPTION {
        string label PK "partial key"
        string option_text
    }
    ANSWER_KEY {
        string correct_label "MC and TF"
        decimal expected_value "NUMERIC"
        decimal tolerance "NUMERIC"
        string model_answer "OPEN_ENDED"
    }
    TOPIC ||..o{ QUESTION : "classifies"
    INSTRUCTOR ||..o{ QUESTION : "authors"
    QUESTION ||--|{ QUESTION_VERSION : "has version"
    QUESTION_VERSION ||--o{ QUESTION_OPTION : "offers"
    QUESTION_VERSION ||--o| ANSWER_KEY : "is keyed by"
    INSTRUCTOR ||..o{ QUESTION_VERSION : "creates"
    QUESTION_OPTION |o..o| ANSWER_KEY : "is the correct option in"
```

PNG: [`img/er_area_2_question_bank.png`](img/er_area_2_question_bank.png)

#### 3.2.3 Exams, sessions and registration

Exams and their questions, sessions, proctor assignments, registrations, payments and the seat ledger.

```mermaid
erDiagram
    EXAM {
        int exam_id PK
        string exam_code UK
        string exam_type "MIDTERM, FINAL, RETAKE, CERTIFICATE"
        string title
        int duration_minutes
        decimal pass_mark
        decimal total_points "derived, BR9"
        decimal fee "RETAKE and CERTIFICATE only"
        string status "DRAFT, PUBLISHED, CLOSED"
        timestamp created_at
    }
    EXAM_QUESTION {
        int position PK "partial key within exam"
        decimal points "copied at creation, BR4"
    }
    EXAM_SESSION {
        int session_id PK
        timestamp starts_at
        int capacity
        int free_seats "derived from ledger, BR6"
        string status "SCHEDULED or FINALIZED"
        timestamp finalized_at
    }
    PROCTOR_ASSIGNMENT {
        string role "CHIEF or ASSISTANT"
        string status "ASSIGNED or WITHDRAWN"
        timestamp assigned_at
        timestamp withdrawn_at
    }
    REGISTRATION {
        int registration_id PK
        string status
        decimal fee_amount "copied from exam fee"
        timestamp registered_at
        timestamp cancelled_at
        decimal final_score
        timestamp graded_at
    }
    PAYMENT {
        int payment_id PK
        decimal amount
        string method
        timestamp paid_at
    }
    SEAT_MOVEMENT {
        int movement_id PK
        string movement_type "OPEN, REGISTER, CANCEL"
        int delta
        timestamp created_at
    }
    COURSE ||..o{ EXAM : "is assessed by"
    EXAM ||--o{ EXAM_QUESTION : "contains"
    QUESTION_VERSION ||..o{ EXAM_QUESTION : "is used in"
    EXAM ||..o{ EXAM_SESSION : "is held in"
    ROOM ||..o{ EXAM_SESSION : "hosts"
    EXAM_SESSION ||--o{ PROCTOR_ASSIGNMENT : "is proctored by"
    INSTRUCTOR ||--o{ PROCTOR_ASSIGNMENT : "proctors"
    STUDENT ||..o{ REGISTRATION : "makes"
    EXAM_SESSION ||..o{ REGISTRATION : "receives"
    REGISTRATION ||..o{ PAYMENT : "is paid by"
    EXAM_SESSION |o..|| SEAT_MOVEMENT : "is opened by"
    REGISTRATION |o..|{ SEAT_MOVEMENT : "moves seat"
```

PNG: [`img/er_area_3_exams_registration.png`](img/er_area_3_exams_registration.png)

#### 3.2.4 Attempts, marking, appeals and audit

Attempts, answers, marking passes and appeals, plus the standalone AUDIT_LOG.

```mermaid
erDiagram
    ATTEMPT {
        int attempt_id PK
        timestamp checked_in_at
        timestamp submitted_at
    }
    ANSWER {
        int position PK "partial key"
        int answer_id UK "surrogate alternate key"
        string selected_label
        decimal numeric_response
        string text_response
        timestamp answered_at
    }
    MARKING_PASS {
        int pass_no PK "partial key"
        decimal points
        timestamp marked_at
    }
    APPEAL {
        int appeal_id PK
        string reason
        timestamp submitted_at
        string status "PENDING, ACCEPTED, REJECTED"
        timestamp decided_at
    }
    AUDIT_LOG {
        bigint log_id PK
        string table_name
        string record_key
        string column_name
        string old_value
        string new_value
        string changed_by
        timestamp changed_at
    }
    REGISTRATION ||..o| ATTEMPT : "produces"
    ATTEMPT ||--o{ ANSWER : "contains"
    EXAM_QUESTION ||--o{ ANSWER : "is answered in"
    ANSWER ||--o{ MARKING_PASS : "is marked by"
    INSTRUCTOR |o..o{ MARKING_PASS : "marks"
    ANSWER ||..o| APPEAL : "is appealed by"
    INSTRUCTOR |o..o{ APPEAL : "decides"
    APPEAL |o..o| MARKING_PASS : "allows"
```

PNG: [`img/er_area_4_attempts_marking.png`](img/er_area_4_attempts_marking.png)

### 3.3 Complete diagram (master)

```mermaid
erDiagram
    CAMPUS {
        int campus_id PK
        string name UK
        string city
        string district
    }
    ROOM {
        int room_id PK
        string room_code UK
        string building
        int seat_count
    }
    DEPARTMENT {
        int department_id PK
        string name UK
    }
    INSTRUCTOR {
        int instructor_id PK
        string email UK
        string first_name
        string last_name
        date hired_on
    }
    STUDENT {
        int student_id PK
        string student_no UK
        string first_name
        string last_name
        string home_city
        string email "multi-valued"
    }
    COURSE {
        int course_id PK
        string course_code UK
        string title
    }
    ENROLMENT {
        string status "ACTIVE, DROPPED, COMPLETED"
        timestamp enrolled_at
    }
    TOPIC {
        int topic_id PK
        string topic_code UK
        string name
    }
    QUESTION {
        int question_id PK
        string question_code UK
        string question_type "MULTIPLE_CHOICE, TRUE_FALSE, NUMERIC, OPEN_ENDED"
        string difficulty
        decimal default_points
        string status "ACTIVE or RETIRED"
        timestamp created_at
        timestamp retired_at
    }
    QUESTION_VERSION {
        int version_no PK "partial key"
        string stem
        string numeric_unit "NUMERIC only"
        int max_words "OPEN_ENDED only"
        timestamp created_at
    }
    QUESTION_OPTION {
        string label PK "partial key"
        string option_text
    }
    ANSWER_KEY {
        string correct_label "MC and TF"
        decimal expected_value "NUMERIC"
        decimal tolerance "NUMERIC"
        string model_answer "OPEN_ENDED"
    }
    EXAM {
        int exam_id PK
        string exam_code UK
        string exam_type "MIDTERM, FINAL, RETAKE, CERTIFICATE"
        string title
        int duration_minutes
        decimal pass_mark
        decimal total_points "derived, BR9"
        decimal fee "RETAKE and CERTIFICATE only"
        string status "DRAFT, PUBLISHED, CLOSED"
        timestamp created_at
    }
    EXAM_QUESTION {
        int position PK "partial key within exam"
        decimal points "copied at creation, BR4"
    }
    EXAM_SESSION {
        int session_id PK
        timestamp starts_at
        int capacity
        int free_seats "derived from ledger, BR6"
        string status "SCHEDULED or FINALIZED"
        timestamp finalized_at
    }
    PROCTOR_ASSIGNMENT {
        string role "CHIEF or ASSISTANT"
        string status "ASSIGNED or WITHDRAWN"
        timestamp assigned_at
        timestamp withdrawn_at
    }
    REGISTRATION {
        int registration_id PK
        string status
        decimal fee_amount "copied from exam fee"
        timestamp registered_at
        timestamp cancelled_at
        decimal final_score
        timestamp graded_at
    }
    PAYMENT {
        int payment_id PK
        decimal amount
        string method
        timestamp paid_at
    }
    SEAT_MOVEMENT {
        int movement_id PK
        string movement_type "OPEN, REGISTER, CANCEL"
        int delta
        timestamp created_at
    }
    ATTEMPT {
        int attempt_id PK
        timestamp checked_in_at
        timestamp submitted_at
    }
    ANSWER {
        int position PK "partial key"
        int answer_id UK "surrogate alternate key"
        string selected_label
        decimal numeric_response
        string text_response
        timestamp answered_at
    }
    MARKING_PASS {
        int pass_no PK "partial key"
        decimal points
        timestamp marked_at
    }
    APPEAL {
        int appeal_id PK
        string reason
        timestamp submitted_at
        string status "PENDING, ACCEPTED, REJECTED"
        timestamp decided_at
    }
    AUDIT_LOG {
        bigint log_id PK
        string table_name
        string record_key
        string column_name
        string old_value
        string new_value
        string changed_by
        timestamp changed_at
    }

    CAMPUS           ||..o{ ROOM               : "has"
    DEPARTMENT       ||..|{ INSTRUCTOR         : "employs"
    INSTRUCTOR       ||..o| DEPARTMENT         : "heads"
    INSTRUCTOR       |o..o{ INSTRUCTOR         : "coordinates"
    DEPARTMENT       ||..o{ COURSE             : "offers"
    INSTRUCTOR       ||..o{ COURSE             : "teaches"
    STUDENT          ||--o{ ENROLMENT          : "enrols"
    COURSE           ||--o{ ENROLMENT          : "has"
    TOPIC            ||..o{ QUESTION           : "classifies"
    INSTRUCTOR       ||..o{ QUESTION           : "authors"
    QUESTION         ||--|{ QUESTION_VERSION   : "has version"
    QUESTION_VERSION ||--o{ QUESTION_OPTION    : "offers"
    QUESTION_VERSION ||--o| ANSWER_KEY         : "is keyed by"
    COURSE           ||..o{ EXAM               : "is assessed by"
    EXAM             ||--o{ EXAM_QUESTION      : "contains"
    QUESTION_VERSION ||..o{ EXAM_QUESTION      : "is used in"
    EXAM             ||..o{ EXAM_SESSION       : "is held in"
    ROOM             ||..o{ EXAM_SESSION       : "hosts"
    EXAM_SESSION     ||--o{ PROCTOR_ASSIGNMENT : "is proctored by"
    INSTRUCTOR       ||--o{ PROCTOR_ASSIGNMENT : "proctors"
    STUDENT          ||..o{ REGISTRATION       : "makes"
    EXAM_SESSION     ||..o{ REGISTRATION       : "receives"
    REGISTRATION     ||..o{ PAYMENT            : "is paid by"
    EXAM_SESSION     |o..|| SEAT_MOVEMENT      : "is opened by"
    REGISTRATION     |o..|{ SEAT_MOVEMENT      : "moves seat"
    REGISTRATION     ||..o| ATTEMPT            : "produces"
    ATTEMPT          ||--o{ ANSWER             : "contains"
    EXAM_QUESTION    ||--o{ ANSWER             : "is answered in"
    ANSWER           ||--o{ MARKING_PASS       : "is marked by"
    INSTRUCTOR       |o..o{ MARKING_PASS       : "marks"
    ANSWER           ||..o| APPEAL             : "is appealed by"
    INSTRUCTOR       |o..o{ APPEAL             : "decides"
    APPEAL           |o..o| MARKING_PASS       : "allows"
    INSTRUCTOR       ||..o{ QUESTION_VERSION   : "creates"
    QUESTION_OPTION  |o..o| ANSWER_KEY         : "is the correct option in"
```

PNG export of this diagram, for reports and PDF: [`img/er_diagram.png`](img/er_diagram.png)
(rendered from this block; source copy in `diagrams/er_diagram.mmd`).

`AUDIT_LOG` has no relationships on purpose. It records changes of several tables. A foreign
key would block deleting or archiving the audited rows and could not point to several tables.

## 4. Cardinality and participation table

"Side A" and "Side B" give the participation of each entity type in the relationship.
- **total**: every instance takes part, minimum 1
- **partial**: minimum 0

"How enforced" names the mechanism for total participation that a foreign key alone cannot
guarantee.

| # | Relationship | Cardinality (A : B) | Side A participation | Side B participation | Notes / how enforced |
|---|---|---|---|---|---|
| R1 | CAMPUS has ROOM | 1 : N | CAMPUS partial | ROOM total | `room.campus_id NOT NULL` |
| R2 | DEPARTMENT employs INSTRUCTOR | 1 : N | DEPARTMENT total (at least its head) | INSTRUCTOR total | `instructor.department_id NOT NULL` |
| R3 | INSTRUCTOR heads DEPARTMENT | 1 : 1 | INSTRUCTOR partial | DEPARTMENT total | `department.head_instructor_id NOT NULL UNIQUE`. The cycle with R2 is solved with DEFERRABLE foreign keys. The composite FK (head_instructor_id, department_id) → instructor guarantees that the head belongs to the department. |
| R4 | INSTRUCTOR coordinates INSTRUCTOR (self) | 1 : N | coordinator role partial | coordinated role partial (heads have none) | `coordinator_id` nullable. Deferred constraint trigger, checked at commit: NULL ⇔ instructor is a head (A2), re-checked when a head changes. CHECK: no self-coordination. |
| R5 | DEPARTMENT offers COURSE | 1 : N | partial | COURSE total | |
| R6 | INSTRUCTOR teaches COURSE | 1 : N | INSTRUCTOR partial | COURSE total | "Every course is taught by one instructor" |
| R7 | STUDENT enrols in COURSE (ENROLMENT) | M : N | STUDENT partial | COURSE partial | attributes: status, enrolled_at |
| R8 | TOPIC classifies QUESTION | 1 : N | TOPIC partial | QUESTION total | |
| R9 | INSTRUCTOR authors QUESTION | 1 : N | partial | QUESTION total | |
| R10 | QUESTION has QUESTION_VERSION (identifying) | 1 : N | QUESTION total (≥ 1 version) | VERSION total | Version 1 is created with the question (procedure or trigger) |
| R11 | QUESTION_VERSION offers QUESTION_OPTION (identifying) | 1 : N | VERSION partial (only MC/TF) | OPTION total | Trigger: options only for MC/TF. A TF version has exactly A and B. An MC version has at least 2 options. |
| R12 | QUESTION_VERSION is keyed by ANSWER_KEY (identifying) | 1 : 1 | VERSION partial in the DB; total for every version used in an exam | KEY total | Trigger on `exam_question`: the version must have a key |
| R13 | COURSE is assessed by EXAM | 1 : N | COURSE partial | EXAM total | |
| R14 | EXAM contains QUESTION_VERSION (EXAM_QUESTION) | M : N | EXAM partial while DRAFT, total once PUBLISHED | VERSION partial | attributes: position, points (BR4, BR9) |
| R15 | EXAM is held in EXAM_SESSION | 1 : N | EXAM partial while DRAFT, total once PUBLISHED (Q1) | SESSION total | |
| R16 | ROOM hosts EXAM_SESSION | 1 : N | ROOM partial | SESSION total | capacity ≤ seat_count (BR1 trigger) |
| R17 | INSTRUCTOR proctors EXAM_SESSION (PROCTOR_ASSIGNMENT) | M : N | INSTRUCTOR partial | SESSION partial in general. A session needs ⌈capacity/40⌉ ASSIGNED proctors, checked on withdrawal (BR5). | attributes: role, status |
| R18 | STUDENT makes REGISTRATION | 1 : N | STUDENT partial | REGISTRATION total | |
| R19 | EXAM_SESSION receives REGISTRATION | 1 : N | SESSION partial | REGISTRATION total | |
| R20 | REGISTRATION is paid by PAYMENT | 1 : N | REGISTRATION partial | PAYMENT total | Σ amount ≤ fee_amount (BR9) |
| R21 | EXAM_SESSION is opened by SEAT_MOVEMENT (OPEN row) | 1 : 1 | SESSION total (exactly one OPEN row) | MOVEMENT partial (only OPEN rows) | partial unique index + AFTER INSERT trigger (BR6) |
| R22 | REGISTRATION moves seat via SEAT_MOVEMENT | 1 : 1..2 | REGISTRATION total (REGISTER row; CANCEL row if cancelled) | MOVEMENT partial | written by procedure and trigger (BR2, BR3). Crow's foot cannot show a maximum of 2; the bound comes from the partial unique index on (registration_id, movement_type). This table, not the diagram, is the reference. |
| R23 | REGISTRATION produces ATTEMPT | 1 : 1 | REGISTRATION partial (only after check-in) | ATTEMPT total | `attempt.registration_id UNIQUE NOT NULL` |
| R24 | ATTEMPT contains ANSWER (identifying) | 1 : N | ATTEMPT partial while in progress, total after submission (A13) | ANSWER total | `submit_attempt` creates missing answers |
| R25 | EXAM_QUESTION is answered in ANSWER (identifying) | 1 : N | EXAM_QUESTION partial | ANSWER total | the position must belong to the attempt's exam (trigger, see B4) |
| R26 | ANSWER is marked by MARKING_PASS (identifying) | 1 : N | ANSWER partial until marked | PASS total | finalization requires every answer to be marked (BR7) |
| R27 | INSTRUCTOR marks MARKING_PASS | 1 : N | INSTRUCTOR partial | PASS partial (auto passes have no marker) | |
| R28 | ANSWER is appealed by APPEAL | 1 : 0..1 | ANSWER partial | APPEAL total | within 7 days of finalization (trigger) |
| R29 | INSTRUCTOR decides APPEAL | 1 : N | partial | APPEAL partial (PENDING has no decider) | |
| R30 | APPEAL allows MARKING_PASS | 1 : 0..1 | APPEAL partial (only ACCEPTED, and at most one pass, A16) | PASS partial | `marking_pass.appeal_id UNIQUE`; composite FK (appeal_id, answer_id) → appeal, so the pass belongs to the appealed answer |
| R31 | INSTRUCTOR creates QUESTION_VERSION | 1 : N | INSTRUCTOR partial | VERSION total | `question_version.created_by NOT NULL` |
| R32 | QUESTION_OPTION is the correct option in ANSWER_KEY | 1 : 0..1 | OPTION partial (only the correct option of a version) | KEY partial (only MC/TF keys) | composite FK (question_id, version_no, correct_label) → question_option; checked only when `correct_label` is set |

## 5. Weak entities

| Weak entity | Identifying owner(s) | Partial key | Full identifier | Why weak |
|---|---|---|---|---|
| QUESTION_VERSION | QUESTION | `version_no` | (question, version_no) | "Version 3" has no meaning without its question. Old versions are kept for old exams (BR4). |
| QUESTION_OPTION | QUESTION_VERSION | `label` | (question, version_no, label) | Label "B" only makes sense inside one version. |
| ANSWER | ATTEMPT and EXAM_QUESTION | `position` | (attempt, position) | An answer is the response of one attempt to one exam-question position. The attempt determines the exam, so attempt + position identifies the exam question. |
| MARKING_PASS | ANSWER | `pass_no` | (answer, pass_no) | Pass numbers restart for every answer (BR8). |
| ANSWER_KEY | QUESTION_VERSION (1:1) | — | (question, version_no) | It cannot exist without its version. It is a separate entity only so it can be protected (BR12). |

**Deviation from the scenario hint.** The hint lists "question option (question + label)". This
design attaches options to the **version** instead: (question + version + label). If options
hung on the question, editing an option would silently change papers of closed exams, which
would break BR4.

**`answer_id` versus the weak key.** The required procedure `exam.mark_answer(answer_id, points)`
needs a single-column identifier. ANSWER keeps its weak-entity identifier (attempt, position)
as the primary key and has `answer_id` as an alternate key (UNIQUE). Both are candidate keys,
so this does not affect normalization (see B4).

## 6. M:N relationships with attributes

| Relationship | Entities | Attributes | Relational form |
|---|---|---|---|
| EXAM_QUESTION | EXAM M : N QUESTION_VERSION | `position`, `points` | `exam_question(exam_id, position, question_id, version_no, points)`. PK (exam_id, position), UK (exam_id, question_id). It is shown as an associative entity because ANSWER depends on it. |
| PROCTOR_ASSIGNMENT | INSTRUCTOR M : N EXAM_SESSION | `role`, `status`, `assigned_at`, `withdrawn_at` | `proctor_assignment(session_id, instructor_id, role, status, …)`. PK (session_id, instructor_id). |
| ENROLMENT | STUDENT M : N COURSE | `status`, `enrolled_at` | `enrolment(student_id, course_id, status, enrolled_at)`. PK (student_id, course_id). |

REGISTRATION is also an M:N between STUDENT and EXAM_SESSION. It is modelled as an entity with
its own identifier because:
- it has its own relationships (payments, seat movements, attempt)
- a student may re-register for the same session after a cancellation, so (student, session)
  is not unique

## 7. Self relationship

**INSTRUCTOR coordinates INSTRUCTOR**, 1 : N, with two roles: *coordinator* and *coordinated*.
- Every instructor except department heads has exactly one coordinator, who is another
  instructor.
- A coordinator may coordinate many instructors.
- Relational form: `instructor.coordinator_id → instructor.instructor_id`, nullable, with
  `CHECK (coordinator_id <> instructor_id)`.
- "NULL exactly for heads" depends on `department`, so it needs a trigger.
- Cycles (A coordinates B, B coordinates A) can be rejected by a trigger that walks up the
  chain with a recursive CTE. This is optional and decided in the DDL milestone.

## 8. Specialization: QUESTION and its four types

QUESTION is specialized by `question_type` into MULTIPLE_CHOICE, TRUE_FALSE, NUMERIC and
OPEN_ENDED.
- The specialization is **disjoint**: a question has exactly one type.
- It is **total**: every question has one of the four types.
- It is **attribute-defined**, with discriminator `question_type`.

EER view of the specialization. Mermaid's `erDiagram` cannot draw an ISA hierarchy, so it is
shown as a separate diagram in Chen/EER style:
- the circle **d** means disjoint
- the **thick line** between QUESTION and the circle means total participation (every
  question is in some subtype)
- each subtype line is labelled with the discriminator value that defines it

```mermaid
flowchart TB
    Q["<b>QUESTION</b> (supertype)<br/>question_id PK, question_code UK<br/>question_type (discriminator)<br/>difficulty, default_points, status"]
    D(("d"))
    MC["<b>MULTIPLE_CHOICE</b><br/>≥ 2 options per version<br/>key: correct_label"]
    TF["<b>TRUE_FALSE</b><br/>options A, B per version<br/>key: correct_label"]
    NUM["<b>NUMERIC</b><br/>numeric_unit per version<br/>key: expected_value, tolerance"]
    OPEN["<b>OPEN_ENDED</b><br/>max_words per version<br/>key: model_answer; manual marking"]
    Q ===|"total"| D
    D ---|"question_type = 'MULTIPLE_CHOICE'"| MC
    D ---|"question_type = 'TRUE_FALSE'"| TF
    D ---|"question_type = 'NUMERIC'"| NUM
    D ---|"question_type = 'OPEN_ENDED'"| OPEN
```

PNG export: [`img/question_specialization.png`](img/question_specialization.png)
(source copy in `diagrams/question_specialization.mmd`).

What differs between the subtypes:

| Subtype | Specific attributes (per version) | Specific relationships | Answer key form (in ANSWER_KEY) | Response column in ANSWER | Marking |
|---|---|---|---|---|---|
| MULTIPLE_CHOICE | — | has ≥ 2 QUESTION_OPTIONs (checked when the version is added to an exam, BR4) | `correct_label` | `selected_label` | automatic |
| TRUE_FALSE | — | has exactly options A, B | `correct_label` | `selected_label` | automatic |
| NUMERIC | `numeric_unit` | — | `expected_value`, `tolerance` | `numeric_response` | automatic (A18) |
| OPEN_ENDED | `max_words` | — | `model_answer` | `text_response` | manual, one or more passes |

### Alternatives

| Criterion | (1) Supertype table + four subtype tables | (2) Single table with discriminator + nullable type-specific columns + CHECK (**chosen**) |
|---|---|---|
| Tables | `question` + `question_mc`, `question_tf`, `question_numeric`, `question_open` (each also versioned) | `question` (type) + `question_version` (type-specific nullable columns) |
| Disjointness | needs a trigger, otherwise a question could have rows in two subtype tables | free: `question_type` holds exactly one value |
| Totality | needs a deferred trigger, otherwise a question could have no subtype row | free: `question_type NOT NULL CHECK (… IN 4 values)` |
| NULLs | none | type-specific columns are NULL for other types |
| Polymorphic queries (`v_exam_paper`, `exam_item_analysis`, marking) | four extra outer joins or a UNION | no subtype joins; the usual joins to `question_version`, `question_option` and `answer_key` remain |
| Number of subtype-specific attributes | worth it when there are many | here only `numeric_unit` and `max_words`; the rest lives in ANSWER_KEY and QUESTION_OPTION anyway |

**Decision: (2).**
- The subtypes differ in only two non-key attributes.
- Most type-specific data is already outside the question: options in QUESTION_OPTION, keys in
  ANSWER_KEY, which BR12 requires to be a separate structure `exam.answer_key`.
- Option (1) would add 4–8 tables and two triggers just to get back disjointness and totality,
  which the discriminator gives for free.

How the rules are enforced:
- **Intra-row rules** use CHECK:
  - the type domain
  - `answer_key`: exactly one of `correct_label`, `expected_value`, `model_answer`
  - `answer`: at most one response column
  - `tolerance` only together with `expected_value`
- **Cross-table rules** use one trigger family (`trg_question_type_consistency`). For example,
  `numeric_unit` only for NUMERIC questions, or a NUMERIC version's key must use
  `expected_value`.
  - Option counts (MC ≥ 2, TF exactly A and B) cannot be checked row by row while options
    are still being inserted. They are checked when the version is added to an exam
    (`trg_exam_question_draft_only`, BR4), which is the first moment the version matters.
  - The same rules apply to every INSERT path, because no role writes these tables except
    through the lecturer procedures and triggers.
  - A CHECK cannot do this because `question_type` lives in `question`.
  - Copying `question_type` into `question_version` or `answer_key` would create
    `question_id → question_type`. Here `question_id` is only part of the key
    (question_id, version_no), so this is a partial dependency and breaks 2NF/BCNF.
  - `answer` has no `question_id`. A copied type there would be determined by its key
    (attempt_id, position), so it would not break BCNF inside `answer`. But it would be
    redundant across tables, and keeping it equal to the question's type would itself need a
    trigger, so nothing is gained.

ANSWER_KEY stays a separate table under both alternatives. This lets privileges hide it as a
whole: SELECT only for `lecturer` and `exam_admin`. Other roles see papers through
`v_exam_paper` (BR12).
