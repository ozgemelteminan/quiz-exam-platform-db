"""Generate the ER overview and the four area diagrams from the complete ER diagram.

Master: docs/diagrams/er_diagram.mmd (same as the erDiagram block in docs/er_model.md).
Run from the repository root:  python3 docs/diagrams/make_er_views.py
Then render each .mmd with mermaid-cli (see README).
"""
import re
from pathlib import Path

HERE = Path(__file__).resolve().parent
MASTER = (HERE / "er_diagram.mmd").read_text(encoding="utf-8")

# entity blocks:  NAME {\n ...attributes... \n    }
BLOCKS = dict(re.findall(r"^    ([A-Z_]+) \{\n(.*?)\n    \}", MASTER, re.S | re.M))
# relationship lines:  LEFT  card..card  RIGHT : "label"
REL_RE = re.compile(r'^    ([A-Z_]+)\s+(\S+)\s+([A-Z_]+)\s+:\s+"([^"]+)"$', re.M)
RELS = REL_RE.findall(MASTER)

AREAS = {
    "er_area_1_organization": (
        "Organization and people",
        ["CAMPUS", "ROOM", "DEPARTMENT", "INSTRUCTOR", "STUDENT", "COURSE", "ENROLMENT"],
    ),
    "er_area_2_question_bank": (
        "Question bank",
        ["TOPIC", "QUESTION", "QUESTION_VERSION", "QUESTION_OPTION", "ANSWER_KEY"],
    ),
    "er_area_3_exams_registration": (
        "Exams, sessions and registration",
        ["EXAM", "EXAM_QUESTION", "EXAM_SESSION", "PROCTOR_ASSIGNMENT",
         "REGISTRATION", "PAYMENT", "SEAT_MOVEMENT"],
    ),
    "er_area_4_attempts_marking": (
        "Attempts, marking, appeals and audit",
        ["ATTEMPT", "ANSWER", "MARKING_PASS", "APPEAL", "AUDIT_LOG"],
    ),
}


def rel_line(left, card, right, label):
    return f'    {left} {card} {right} : "{label}"'


def overview():
    lines = ["erDiagram", "    direction LR"]   # left to right reads best for the overview
    linked = {e for l, _, r, _ in RELS for e in (l, r)}
    for name in BLOCKS:                       # entities without relationships
        if name not in linked:
            lines.append(f"    {name}")
    lines += [rel_line(*r) for r in RELS]
    return "\n".join(lines) + "\n"


def area(entities):
    own = set(entities)
    # each relationship is drawn once: in the area of its right-hand (child / many-side) entity
    rels = [r for r in RELS if r[2] in own]
    lines = ["erDiagram"]
    for name in entities:                     # own entities with attributes
        lines.append(f"    {name} {{\n{BLOCKS[name]}\n    }}")
    lines += [rel_line(*r) for r in rels]     # neighbours appear without attributes
    stubs = sorted({e for l, _, r, _ in rels for e in (l, r)} - own)
    return "\n".join(lines) + "\n", rels, stubs


if __name__ == "__main__":
    (HERE / "er_overview.mmd").write_text(overview(), encoding="utf-8")
    covered = []
    for fname, (title, ents) in AREAS.items():
        text, rels, stubs = area(ents)
        (HERE / f"{fname}.mmd").write_text(text, encoding="utf-8")
        covered += rels
        print(f"{fname}: {len(ents)} entities, {len(rels)} relationships, neighbours: {', '.join(stubs) or '-'}")
    all_entities = [e for _, ents in AREAS.values() for e in ents]
    assert sorted(all_entities) == sorted(BLOCKS), "every entity must be in exactly one area"
    assert sorted(covered) == sorted(RELS), "every relationship must appear in exactly one area diagram"
    print(f"master: {len(BLOCKS)} entity boxes, {len(RELS)} relationships - all covered")
