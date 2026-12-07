#!/usr/bin/env python3
"""
scripts/generate_seed.py - generate sql/06_seed.sql (Part D sample data).

Usage:  python3 scripts/generate_seed.py            # writes sql/06_seed.sql
        python3 scripts/generate_seed.py --check    # exit 1 if the file is not up to date

Deterministic: a fixed random seed, so the same script always writes the
same file. The data simulates the 2026 academic year of Pusula Academy:

  * spring courses: midterms in April, finals in June, retakes at the end of June
  * fall courses:   midterms in November, finals in December; three finals
                    and one certificate exam are in January 2027 (registration
                    is open in December), so they are the "upcoming" sessions
  * certificate exams in May, November, December and January
  * the question bank exists since autumn 2025; questions of topics shared
    by a spring and a fall course were revised in July 2026 (version 2),
    and some default points were changed in August 2026 (BR4)

Everything that happens is consistent with the business rules: the seat
ledger, exam totals, automatic marking, marking passes, grades, appeals,
payments and the audit log (see tests/invariants.sql and tests/seed_checks.sql).

The triggers of sql/03_triggers.sql maintain free_seats, exam totals and the
audit log for new changes. This file writes the finished history with its
final values directly, so it switches the user triggers off while loading
(ALTER TABLE ... DISABLE TRIGGER USER) and on again at the end;
tests/invariants.sql and tests/seed_checks.sql then check the loaded data.
"""
import datetime as dt
import json
import math
import os
import random
import sys
import unicodedata
from decimal import Decimal, ROUND_HALF_UP

sys.dont_write_bytecode = True     # no __pycache__ folder in the repository
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from seed_content import (APPEAL_REASONS_NUMERIC, APPEAL_REASONS_OPEN, CAMPUSES, CITIES, COURSES,  # noqa: E402
                          DEPARTMENTS, EXTRA_TOPICS, FIRST_NAMES, INSTRUCTOR_NAMES, LAST_NAMES, ROOMS, TOPICS)

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, 'sql', '06_seed.sql')

R = random.Random(20260351)
DATA_END = dt.datetime(2026, 12, 31, 23, 59)
POINTS_CHANGE = dt.datetime(2026, 8, 3, 10, 0)     # some default points changed (BR4)
TWO = Decimal('0.01')


def D(x):
    return Decimal(str(x))


def q2(x):
    return Decimal(x).quantize(TWO, ROUND_HALF_UP)


def half(x):
    """round to the nearest 0.5"""
    return (Decimal(str(x)) * 2).quantize(Decimal('1'), ROUND_HALF_UP) / 2


def ts(t):
    return t.strftime('%Y-%m-%d %H:%M:%S') + '+03'


def rand_time(a, b):
    """uniform datetime in [a, b], rounded to the minute"""
    if b <= a:
        return a.replace(second=0, microsecond=0)
    t = a + dt.timedelta(seconds=R.uniform(0, (b - a).total_seconds()))
    return t.replace(second=0, microsecond=0)


def office_time(day, lo=9, hi=17):
    return dt.datetime(day.year, day.month, day.day, R.randint(lo, hi - 1), R.choice([0, 10, 15, 20, 30, 40, 45, 50]))


def ascii_name(s):
    s = s.replace('ı', 'i').replace('İ', 'I')
    return unicodedata.normalize('NFKD', s).encode('ascii', 'ignore').decode().lower().replace(' ', '')


def clamp(x, lo, hi):
    return max(lo, min(hi, x))


# =====================================================================
# Organization and people
# =====================================================================
instructors = []          # dicts
for d_id, _ in DEPARTMENTS:
    base = (d_id - 1) * 6
    for k in range(6):
        iid = base + k + 1
        first, last = INSTRUCTOR_NAMES[base + k]
        coord = None if k == 0 else (base + 1 if k in (1, 2) else base + 2 + (k - 3) % 2)
        year = R.randint(2010, 2015) if k == 0 else (R.randint(2015, 2020) if k <= 2 else R.randint(2021, 2025))
        instructors.append(dict(id=iid, dept=d_id, coord=coord, first=first, last=last,
                                login=f'{ascii_name(first)}.{ascii_name(last)}',
                                hired=dt.date(year, R.choice([2, 9]), R.randint(1, 20))))
INSTR = {i['id']: i for i in instructors}


def dept_staff(d_id):
    return [i['id'] for i in instructors if i['dept'] == d_id]


courses = []
for cid, (code, title, d_id, off, term, ctx) in enumerate(COURSES, start=1):
    courses.append(dict(id=cid, code=code, title=title, dept=d_id, instr=dept_staff(d_id)[off], term=term, ctx=ctx))
COURSE = {c['code']: c for c in courses}

# students: 212 regular students and 8 who join in December 2026
city_pool = [c for c, _, w in CITIES for _ in range(w)]
CITY_CAMPUS = {c: cmp for c, cmp, _ in CITIES}
students, emails, used_local = [], [], set()
seq = {2024: 0, 2025: 0, 2026: 0}
for sid in range(1, 221):
    year = 2024 if sid <= 70 else (2025 if sid <= 150 else 2026)
    seq[year] += 1
    while True:
        first, last = R.choice(FIRST_NAMES), R.choice(LAST_NAMES)
        local = f'{ascii_name(first)}.{ascii_name(last)}'
        if local not in used_local:
            break
    used_local.add(local)
    city = R.choice(city_pool)
    students.append(dict(id=sid, no=f'{year}{seq[year]:03d}', first=first, last=last, city=city,
                         campus=CITY_CAMPUS[city], skill=clamp(R.gauss(0.68, 0.14), 0.25, 0.97), late=sid > 212))
    emails.append((f'{local}@pusula.example', sid))
    if R.random() < 0.4:
        emails.append((f'{ascii_name(first)}{ascii_name(last)[0]}{R.randint(10, 99)}@mail.example', sid))
assert len({e for e, _ in emails}) == len(emails)
STUD = {s['id']: s for s in students}

# enrolments
spring = [c['code'] for c in courses if c['term'] == 'spring']
fall = [c['code'] for c in courses if c['term'] == 'fall']
enrolments = {}           # (student, course code) -> dict
for s in students:
    if s['late']:
        for code in R.sample(['FIN201', 'HRM101', 'UXD101'], R.randint(1, 2)):
            enrolments[(s['id'], code)] = dict(status='ACTIVE', at=office_time(dt.date(2026, 12, R.randint(1, 10))))
        continue
    for code in R.sample(spring, 2):
        dropped = R.random() < 0.05
        enrolments[(s['id'], code)] = dict(status='DROPPED' if dropped else 'COMPLETED',
                                           at=office_time(dt.date(2026, 1, 12) + dt.timedelta(days=R.randint(0, 32))))
    for code in R.sample(fall, 2):
        dropped = R.random() < 0.05
        enrolments[(s['id'], code)] = dict(status='DROPPED' if dropped else 'ACTIVE',
                                           at=office_time(dt.date(2026, 9, 14) + dt.timedelta(days=R.randint(0, 25))))


def enrolled(code, when):
    """students with a non-dropped enrolment in the course that started before `when`"""
    return [sid for (sid, c), e in enrolments.items() if c == code and e['status'] != 'DROPPED' and e['at'] < when]


# =====================================================================
# Question bank
# =====================================================================
def german_number(n):
    ones = ['', 'eins', 'zwei', 'drei', 'vier', 'fünf', 'sechs', 'sieben', 'acht', 'neun']
    teens = {10: 'zehn', 11: 'elf', 12: 'zwölf', 13: 'dreizehn', 14: 'vierzehn', 15: 'fünfzehn',
             16: 'sechzehn', 17: 'siebzehn', 18: 'achtzehn', 19: 'neunzehn'}
    tens = ['', '', 'zwanzig', 'dreißig', 'vierzig', 'fünfzig', 'sechzig', 'siebzig', 'achtzig', 'neunzig']
    h, rest = divmod(n, 100)
    word = (('ein' if h == 1 else ones[h]) + 'hundert') if h else ''
    if rest in teens:
        word += teens[rest]
    elif rest:
        t, o = divmod(rest, 10)
        if o and t:
            word += ('ein' if o == 1 else ones[o]) + 'und' + tens[t]
        else:
            word += tens[t] if t else ones[o]
    return word


def numeric_item(kind, variant, rng):
    """returns (stem, expected Decimal, tolerance Decimal, unit or None, difficulty)"""
    if kind == 'acc_bs':
        if variant == 0:
            a = rng.randrange(400, 900) * 1000; l = rng.randrange(150, 350) * 1000
            return (f'A company reports total assets of {a:,} TRY and total liabilities of {l:,} TRY. What is its equity in TRY?',
                    D(a - l), D(0), 'TRY', 'MEDIUM')
        ca = rng.randrange(120, 300) * 1000; cl = rng.randrange(60, 160) * 1000
        return (f'Current assets are {ca:,} TRY and current liabilities are {cl:,} TRY. What is the current ratio? Give two decimals.',
                q2(D(ca) / D(cl)), D('0.01'), 'ratio', 'MEDIUM')
    if kind == 'acc_is':
        if variant == 0:
            rv = rng.randrange(500, 900) * 1000; c = rng.randrange(200, 350) * 1000; o = rng.randrange(80, 150) * 1000
            return (f'Revenue is {rv:,} TRY, cost of goods sold is {c:,} TRY and operating expenses are {o:,} TRY. What is the operating profit in TRY?',
                    D(rv - c - o), D(0), 'TRY', 'MEDIUM')
        n = rng.choice([4, 5, 8]); res = rng.randrange(2, 8) * 1000; cost = res + n * rng.randrange(5, 15) * 1000
        return (f'A machine costs {cost:,} TRY, has a useful life of {n} years and a residual value of {res:,} TRY. What is the annual straight-line depreciation in TRY?',
                D((cost - res) // n), D(0), 'TRY', 'HARD')
    if kind == 'acc_cb':
        if variant == 0:
            f = rng.randrange(20, 60) * 1000; v = rng.randrange(15, 60); q = rng.randrange(8, 20) * 100
            return (f'Fixed costs are {f:,} TRY per month and the variable cost is {v} TRY per unit. What is the total cost of {q:,} units in TRY?',
                    D(f + v * q), D(0), 'TRY', 'MEDIUM')
        v = rng.randrange(12, 40); x = rng.randrange(30, 60) * 1000
        return (f'Total cost is {x:,} TRY at 1,000 units and {x + 500 * v:,} TRY at 1,500 units. What is the variable cost per unit in TRY?',
                D(v), D(0), 'TRY', 'HARD')
    if kind == 'acc_be':
        if variant == 0:
            cm = rng.randrange(20, 60); units = rng.randrange(10, 40) * 100; v = rng.randrange(30, 90)
            return (f'A product sells for {v + cm} TRY, its variable cost is {v} TRY and fixed costs are {cm * units:,} TRY. How many units must be sold to break even?',
                    D(units), D(0), 'units', 'MEDIUM')
        p = rng.randrange(80, 200); v = rng.randrange(30, p - 20)
        return (f'The selling price is {p} TRY and the variable cost is {v} TRY per unit. What is the contribution margin ratio in percent? Give one decimal.',
                (D(p - v) / D(p) * 100).quantize(Decimal('0.1'), ROUND_HALF_UP), D('0.1'), '%', 'HARD')
    if kind == 'fin_tv':
        p = rng.randrange(10, 50) * 1000; r = rng.choice([8, 10, 12, 15]); n = rng.choice([2, 3, 4])
        if variant == 0:
            return (f'You deposit {p:,} TRY at {r} % interest compounded yearly. What is the value after {n} years, to the nearest TRY?',
                    (D(p) * (1 + D(r) / 100) ** n).quantize(Decimal('1'), ROUND_HALF_UP), D(1), 'TRY', 'MEDIUM')
        return (f'What is the present value of {p:,} TRY received in {n} years at a discount rate of {r} %? Give the nearest TRY.',
                (D(p) / (1 + D(r) / 100) ** n).quantize(Decimal('1'), ROUND_HALF_UP), D(1), 'TRY', 'HARD')
    if kind == 'fin_cb':
        if variant == 0:
            c = rng.randrange(20, 60) * 1000; years = rng.choice([D('2.5'), D('3'), D('3.5'), D('4'), D('5')])
            return (f'A project costs {int(c * years):,} TRY and brings {c:,} TRY of cash every year. What is the payback period in years?',
                    years, D('0.01'), 'years', 'MEDIUM')
        i = rng.randrange(80, 150) * 1000; c = i + rng.randrange(10, 40) * 1000; r = rng.choice([10, 12, 15])
        return (f'An investment of {i:,} TRY returns {c:,} TRY after one year. What is its net present value at {r} %, to the nearest TRY?',
                (D(c) / (1 + D(r) / 100) - D(i)).quantize(Decimal('1'), ROUND_HALF_UP), D(1), 'TRY', 'HARD')
    if kind == 'web_hc':
        if variant == 0:
            w = rng.randrange(20, 60) * 10; p = rng.choice([8, 10, 12, 16, 20]); b = rng.choice([1, 2, 3, 4])
            return (f'An element has width: {w}px, padding: {p}px and border: {b}px solid, with box-sizing: content-box. What is its rendered width in px?',
                    D(w + 2 * p + 2 * b), D(0), 'px', 'MEDIUM')
        k = rng.choice(['1.5', '2.25', '0.75', '1.25', '3'])
        return (f'The root font size is 16px. How many pixels is {k}rem?', D(16) * D(k), D(0), 'px', 'EASY')
    if kind == 'web_js':
        if variant == 0:
            a = rng.randrange(20, 99); b = rng.randrange(3, 9)
            return (f'What does console.log({a} % {b}) print?', D(a % b), D(0), None, 'EASY')
        arr = [rng.randrange(1, 30) for _ in range(7)]; t = rng.randrange(8, 20)
        return (f'How many elements does [{", ".join(map(str, arr))}].filter(x => x > {t}) return?',
                D(sum(1 for x in arr if x > t)), D(0), None, 'MEDIUM')
    if kind == 'db_sql':
        if variant == 0:
            m = rng.randrange(5, 30); n = rng.randrange(4, 25)
            return (f'Table A has {m} rows and table B has {n} rows. How many rows does A CROSS JOIN B return?', D(m * n), D(0), 'rows', 'EASY')
        n = rng.randrange(100, 500); k = rng.randrange(5, 60)
        return (f'A table has {n} rows; {k} of them have NULL in column phone. What does SELECT COUNT(phone) return?', D(n - k), D(0), 'rows', 'MEDIUM')
    if kind == 'net_ip':
        if variant == 0:
            p = rng.choice([24, 25, 26, 27, 28, 29])
            return (f'How many usable host addresses does an IPv4 /{p} subnet have?', D(2 ** (32 - p) - 2), D(0), 'hosts', 'MEDIUM')
        p = rng.choice([22, 23, 24]); q = rng.choice([26, 27, 28])
        return (f'How many /{q} subnets fit into one /{p} network?', D(2 ** (q - p)), D(0), 'subnets', 'HARD')
    if kind == 'net_prt':
        svc, port = [('HTTPS', 443), ('SSH', 22), ('DNS', 53), ('SMTP', 25), ('HTTP', 80), ('PostgreSQL', 5432)][rng.randrange(6)]
        return (f'Which port number does {svc} use by default?', D(port), D(0), None, 'EASY')
    if kind == 'ger_num':
        n = rng.randrange(101, 999)
        return (f'Schreiben Sie die Zahl in Ziffern: "{german_number(n)}".', D(n), D(0), None, 'MEDIUM' if variant == 0 else 'HARD')
    if kind == 'mgt_pl':
        if variant == 0:
            a, b, c = rng.randrange(3, 12), rng.randrange(2, 9), rng.randrange(4, 15)
            return (f'A project has three tasks that must be done one after another: {a}, {b} and {c} working days. How many working days does the project take?',
                    D(a + b + c), D(0), 'days', 'EASY')
        n = rng.randrange(40, 130); s = rng.choice([6, 7, 8, 9, 10])
        return (f'A branch has {n} employees and every supervisor can lead at most {s} of them. How many supervisors are needed?',
                D(math.ceil(n / s)), D(0), None, 'MEDIUM')
    if kind == 'mkt_mm':
        if variant == 0:
            c = rng.randrange(40, 300); m = rng.choice([20, 25, 30, 40, 50])
            return (f'A product costs {c} TRY to make and the company adds a {m} % markup on cost. What is the selling price in TRY?',
                    q2(D(c) * (1 + D(m) / 100)), D('0.01'), 'TRY', 'MEDIUM')
        total = rng.randrange(20, 90) * 1000; own = rng.randrange(2, 15) * 1000
        return (f'The market size is {total:,} units per year and the company sells {own:,} units. What is its market share in percent? Give one decimal.',
                (D(own) / D(total) * 100).quantize(Decimal('0.1'), ROUND_HALF_UP), D('0.1'), '%', 'MEDIUM')
    if kind == 'hrm_rec':
        if variant == 0:
            a = rng.randrange(80, 400); h = rng.randrange(3, 15)
            return (f'{a} people applied for a position and {h} were hired. What is the selection ratio in percent? Give one decimal.',
                    (D(h) / D(a) * 100).quantize(Decimal('0.1'), ROUND_HALF_UP), D('0.1'), '%', 'MEDIUM')
        n = rng.randrange(5, 20); d = rng.choice([2, 3, 4])
        return (f'Recruiting {n} agents takes {d} interview days per agent. How many interview days are needed in total?',
                D(n * d), D(0), 'days', 'EASY')
    if kind == 'hrm_pay':
        if variant == 0:
            w = rng.randrange(150, 400); h = rng.randrange(4, 20)
            return (f'The hourly wage is {w} TRY and overtime is paid at 150 %. What is the pay for {h} overtime hours in TRY?',
                    q2(D(w) * D('1.5') * h), D('0.01'), 'TRY', 'MEDIUM')
        g = rng.randrange(30, 90) * 1000; dd = rng.choice([15, 20, 25, 30])
        return (f'A gross monthly salary is {g:,} TRY and total deductions are {dd} %. What is the net salary in TRY?',
                q2(D(g) * (1 - D(dd) / 100)), D('0.01'), 'TRY', 'HARD')
    if kind == 'grd_ty':
        if variant == 0:
            s = rng.choice([10, 11, 12, 14, 16]); lh = rng.choice([120, 125, 150])
            return (f'Body text is set in {s} pt with a line height of {lh} %. What is the leading in pt? Give one decimal.',
                    (D(s) * D(lh) / 100).quantize(Decimal('0.1'), ROUND_HALF_UP), D('0.1'), 'pt', 'MEDIUM')
        k = rng.choice([2, 3, 4, 5])
        return (f'How many points are in {k} inches?', D(72 * k), D(0), 'pt', 'EASY')
    if kind == 'pho_ex':
        if variant == 0:
            i = rng.choice([100, 200]); k = rng.choice([2, 3, 4])
            return (f'You start at ISO {i} and increase the sensitivity by {k} stops. What is the new ISO value?', D(i * 2 ** k), D(0), 'ISO', 'MEDIUM')
        s = rng.choice([60, 125, 250, 500]); k = rng.choice([1, 2])
        return (f'The shutter speed is 1/{s} s. You make it {k} stop(s) slower. What is the new denominator x in 1/x s? (Round to the nearest standard value.)',
                D(s // 2 ** k if s // 2 ** k != 62 else 60), D(2), None, 'HARD')
    if kind == 'pho_cmp':
        if variant == 0:
            w = rng.choice([4500, 6000, 7200]); dpi = rng.choice([150, 300])
            return (f'An image is {w} pixels wide and is printed at {dpi} dpi. How wide is the print in inches?', D(w) / D(dpi), D('0.1'), 'in', 'MEDIUM')
        w, h = rng.choice([(6000, 4000), (5472, 3648), (4800, 3200)])
        return (f'A {w} x {h} photo is cropped to a 1:1 square using its full height. How wide is the crop in pixels?', D(h), D(0), 'px', 'EASY')
    if kind == 'uxd_rs':
        if variant == 0:
            n = rng.randrange(8, 25); k = rng.randrange(2, n)
            return (f'In a study with {n} participants, {k} mentioned the same problem. What percentage is that? Give one decimal.',
                    (D(k) / D(n) * 100).quantize(Decimal('0.1'), ROUND_HALF_UP), D('0.1'), '%', 'MEDIUM')
        n = rng.randrange(4, 9); m = rng.randrange(30, 60)
        return (f'You plan {n} user interviews of {m} minutes each. How many minutes of recordings will you have?', D(n * m), D(0), 'min', 'EASY')
    if kind == 'uxd_us':
        if variant == 0:
            s = rng.randrange(18, 38)
            return (f'The adjusted item scores of a SUS questionnaire add up to {s} (0-40). What is the SUS score?', D(s) * D('2.5'), D(0), None, 'HARD')
        n = rng.randrange(10, 30); k = rng.randrange(5, n)
        return (f'{k} of {n} participants completed the task. What is the task success rate in percent? Give one decimal.',
                (D(k) / D(n) * 100).quantize(Decimal('0.1'), ROUND_HALF_UP), D('0.1'), '%', 'MEDIUM')
    raise ValueError(kind)


TOPIC_ROWS = []
questions = []            # dicts
QUES = {}
SHARED = {}               # topic code -> fall course code using it
topic_course = {}
for tid, (tcode, tname, ccode, numkind, shared, pairs) in enumerate(TOPICS, start=1):
    TOPIC_ROWS.append((tid, tcode, tname))
    topic_course[tcode] = ccode
    if shared:
        SHARED[tcode] = shared
    course = COURSE[ccode]
    staff = dept_staff(course['dept'])
    ctx = course['ctx']
    is_ger = tcode.startswith('GER')
    extra = tcode in EXTRA_TOPICS
    items = []
    terms = [t for t, _ in pairs]
    defs = [d for _, d in pairs]

    def mc_stem(t):
        return f'What does the German expression "{t}" mean?' if is_ger else f'Which of the following best describes "{t}"?'

    for i in ([0] if extra else range(4)):
        others = [defs[j] for j in range(5) if j != i]
        opts = R.sample(others, 3) + [defs[i]]
        R.shuffle(opts)
        items.append(dict(type='MULTIPLE_CHOICE', diff='EASY' if i < 2 else 'MEDIUM', pts=2, stem=mc_stem(terms[i]),
                          options=opts, correct=defs[i], term=i))
    items.append(dict(type='TRUE_FALSE', diff='EASY', pts=1, stem=f'True or false: "{terms[4]}" means {defs[4]}.', truth=True, term=4))
    if not extra:
        items.append(dict(type='TRUE_FALSE', diff='MEDIUM', pts=1, stem=f'True or false: "{terms[0]}" means {defs[2]}.', truth=False, term=0))
    if numkind and not extra:
        for v in range(2):
            stem, exp, tol, unit, diff = numeric_item(numkind, v, R)
            items.append(dict(type='NUMERIC', diff=diff, pts=4 if diff == 'HARD' else 3, stem=stem, exp=exp, tol=tol, unit=unit,
                              kind=numkind, variant=v))
    opens = [(0, 1, f'Explain the difference between "{terms[0]}" and "{terms[1]}". Use an example from {ctx}.', 'MEDIUM', 200)]
    if not numkind and not extra:
        opens.append((2, 3, f'Explain "{terms[2]}" in your own words and describe how it applies to {ctx}.', 'HARD', 150))
        opens.append((3, 4, f'Compare "{terms[3]}" and "{terms[4]}". When is each one more useful?', 'MEDIUM', 180))
    for a, b, stem, diff, mw in opens:
        items.append(dict(type='OPEN_ENDED', diff=diff, pts=8 if diff == 'HARD' else 6, stem=stem, max_words=mw,
                          model=f'"{terms[a]}" is {defs[a]}; "{terms[b]}" is {defs[b]}. A full answer states this difference '
                                f'clearly and gives one concrete example.', terms=(a, b)))
    for n, it in enumerate(items, start=1):
        qid = len(questions) + 1
        if extra:
            created = office_time(dt.date(2026, 11, 2) + dt.timedelta(days=R.randint(0, 23)))
            author = course['instr']
        else:
            created = office_time(dt.date(2025, 9, 1) + dt.timedelta(days=R.randint(0, 110)))
            author = course['instr'] if it['type'] in ('MULTIPLE_CHOICE', 'TRUE_FALSE') else R.choice([course['instr'], staff[3], staff[4]])
        q = dict(id=qid, code=f'{tcode}-{n:02d}', topic=tid, tcode=tcode, author=author, type=it['type'], diff=it['diff'],
                 pts_now=D(it['pts']), pts_old=D(it['pts']), created=created, status='ACTIVE', retired=None,
                 versions=[], item=it, pairs=pairs, ctx=ctx)
        questions.append(q)
        QUES[qid] = q


def make_version(q, vno, created, created_by, revised=False):
    it = q['item']
    v = dict(no=vno, created=created, by=created_by, unit=None, max_words=None, options=[], key={}, ambiguous=False)
    if it['type'] == 'MULTIPLE_CHOICE':
        opts = list(it['options'])
        if revised:
            R.shuffle(opts)
            t = q['pairs'][it['term']][0]
            v['stem'] = (f'Which English expression has the same meaning as "{t}"?' if q['tcode'].startswith('GER')
                         else f'Which statement is the correct definition of "{t}"?')
        else:
            v['stem'] = it['stem']
        v['options'] = [(chr(65 + i), o[0].upper() + o[1:] + '.') for i, o in enumerate(opts)]
        v['key'] = dict(correct=chr(65 + opts.index(it['correct'])))
    elif it['type'] == 'TRUE_FALSE':
        v['stem'] = ('Decide whether the statement is correct: ' + it['stem'][len('True or false: '):]) if revised else it['stem']
        v['options'] = [('A', 'True'), ('B', 'False')]
        v['key'] = dict(correct='A' if it['truth'] else 'B')
    elif it['type'] == 'NUMERIC':
        if revised:
            stem, exp, tol, unit, _ = numeric_item(it['kind'], it['variant'], R)
        else:
            stem, exp, tol, unit = it['stem'], it['exp'], it['tol'], it['unit']
        v['stem'], v['unit'] = stem, unit
        v['key'] = dict(exp=exp, tol=tol)
    else:
        v['stem'] = (it['stem'].replace('Explain the difference between', 'Describe how') .replace('". Use an example', '" differ. Give an example')
                     if revised else it['stem'])
        v['max_words'] = it['max_words'] + (50 if revised else 0)
        v['key'] = dict(model=it['model'])
    return v


for q in questions:
    q['versions'].append(make_version(q, 1, q['created'], q['author']))

# July 2026: 40 questions of the shared topics get a version 2; for most of
# them version 1 was ambiguous (lower success rate), for some the new figures
# of version 2 turned out harder
shared_q = [q for q in questions if q['tcode'] in SHARED]
revised = R.sample(shared_q, 40)
for q in revised:
    reviser = COURSE[topic_course[q['tcode']]]['instr']
    q['versions'].append(make_version(q, 2, office_time(dt.date(2026, 7, 6) + dt.timedelta(days=R.randint(0, 25))), reviser, revised=True))
    if R.random() < 0.3:            # the new figures made version 2 harder
        q['versions'][1]['ambiguous'] = True
        q['penalty'] = 0.15
    else:                           # version 1 was ambiguous
        q['versions'][0]['ambiguous'] = True
        q['penalty'] = 0.38 if q['diff'] == 'HARD' or R.random() < 0.3 else 0.18

# August 2026: default points of 15 revised multiple-choice questions raised from 2 to 3 (BR4: old exams keep 2)
for q in [q for q in revised if q['type'] == 'MULTIPLE_CHOICE'][:15]:
    q['pts_now'] = D(3)

# September 2026: ten questions of spring-only topics are retired (still valid in old exams)
retire_topics = ['ACC-IS', 'ACC-CB', 'WEB-JS', 'DB-SQL', 'DB-NRM', 'ENG-EM', 'MGT-PL', 'MKT-MM', 'MKT-SEG', 'GRD-TY']
for tc in retire_topics:
    q = next(q for q in questions if q['tcode'] == tc and q['type'] == 'MULTIPLE_CHOICE' and q['status'] == 'ACTIVE')
    q['status'] = 'RETIRED'
    q['retired'] = office_time(dt.date(2026, 9, 14) + dt.timedelta(days=R.randint(0, 4)))


def version_at(q, when):
    vs = [v for v in q['versions'] if v['created'] <= when]
    return vs[-1]


def points_at(q, when):
    return q['pts_old'] if when < POINTS_CHANGE else q['pts_now']


# =====================================================================
# Exams, sessions, registrations, attempts, marking
# =====================================================================
rooms = [dict(id=i, campus=c, code=code, building=b, seats=s) for i, (c, code, b, s) in enumerate(ROOMS, start=1)]
ROOM = {r['id']: r for r in rooms}

exams, exam_questions, sessions, proctors = [], [], [], []
registrations, payments, ledger, attempts, answers, passes, appeals, audit = [], [], [], [], [], [], [], []
REG = {}
busy = set()              # (instructor, starts_at)
final_results = {}        # course code -> {student: 'PASS'/'FAIL'/'ABSENT'}

# exam calendar: (course, type, start or None for DRAFT)
calendar = []


def weekdays(start, end):
    d = start
    while d <= end:
        if d.weekday() < 5:
            yield d
        d += dt.timedelta(days=1)


def assign_slots(codes, start, end):
    slots = [(d, h) for d in weekdays(start, end) for h in ((9, 30), (13, 30))]
    step = max(1, len(slots) // len(codes))
    out = {}
    for k, code in enumerate(codes):
        d, (hh, mm) = slots[min(k * step + R.randint(0, step - 1), len(slots) - 1)]
        out[code] = dt.datetime(d.year, d.month, d.day, hh, mm)
    return out


spring_mid = assign_slots(spring, dt.date(2026, 4, 6), dt.date(2026, 4, 17))
spring_fin = assign_slots(spring, dt.date(2026, 6, 8), dt.date(2026, 6, 19))
retake_codes = ['ACC101', 'ACC102', 'WEB101', 'DB101', 'MGT101']
spring_ret = assign_slots(retake_codes, dt.date(2026, 6, 29), dt.date(2026, 7, 3))
fall_mid = assign_slots(fall, dt.date(2026, 11, 9), dt.date(2026, 11, 20))
dec_final = ['NET101', 'ENG102', 'GER101', 'PHO101']
jan_final = ['FIN201', 'HRM101', 'UXD101']
fall_fin = assign_slots(dec_final, dt.date(2026, 12, 14), dt.date(2026, 12, 18))
fall_fin.update(assign_slots(jan_final, dt.date(2027, 1, 11), dt.date(2027, 1, 15)))
certs = {'ENG101': dt.datetime(2026, 5, 23, 10, 0), 'GRD101': dt.datetime(2026, 5, 30, 10, 0),
         'ENG102': dt.datetime(2026, 11, 28, 10, 0), 'NET101': dt.datetime(2026, 12, 12, 10, 0),
         'GER101': dt.datetime(2027, 1, 16, 10, 0)}

for c in spring:
    calendar += [(c, 'MIDTERM', spring_mid[c]), (c, 'FINAL', spring_fin[c])]
for c in retake_codes:
    calendar.append((c, 'RETAKE', spring_ret[c]))
for c in fall:
    calendar += [(c, 'MIDTERM', fall_mid[c]), (c, 'FINAL', fall_fin[c])]
for c, t in certs.items():
    calendar.append((c, 'CERTIFICATE', t))
calendar.sort(key=lambda x: x[2])
calendar += [('FIN201', 'RETAKE', None), ('HRM101', 'RETAKE', None)]

EXAM_META = {   # duration, pass mark share, fee, question mix (MC, TF, NUM, OPEN)
    'MIDTERM': (75, D('0.5'), None, (5, 2, 1, 1)),
    'FINAL': (120, D('0.6'), None, (6, 2, 2, 2)),
    'RETAKE': (90, D('0.5'), D(750), (5, 2, 1, 1)),
    'CERTIFICATE': (60, D('0.7'), D(1250), (6, 2, 1, 1)),
}
TYPE_NAME = {'MIDTERM': 'Midterm Exam', 'FINAL': 'Final Exam', 'RETAKE': 'Retake Exam', 'CERTIFICATE': 'Certificate Exam'}
SHORT = {'MIDTERM': 'MID', 'FINAL': 'FIN', 'RETAKE': 'RET', 'CERTIFICATE': 'CERT'}


def pick_questions(code, created):
    own = [tc for tc, cc in topic_course.items() if cc == code and tc not in EXTRA_TOPICS]
    pool_topics = own + [tc for tc, fc in SHARED.items() if fc == code]
    pool = [q for q in questions if q['tcode'] in pool_topics and q['created'] < created
            and (q['retired'] is None or q['retired'] > created)]
    return pool


def build_exam(code, etype, start):
    course = COURSE[code]
    dur, pm_share, fee, mix = EXAM_META[etype]
    created = (start - dt.timedelta(days=45)) if start else dt.datetime(2026, 12, 15, 11, 0)
    created = created.replace(hour=R.randint(9, 16), minute=R.choice([0, 15, 30, 45]))
    pool = pick_questions(code, created)
    chosen = []
    want = dict(zip(['MULTIPLE_CHOICE', 'TRUE_FALSE', 'NUMERIC', 'OPEN_ENDED'], mix))
    missing = 0
    for t in ['NUMERIC', 'OPEN_ENDED', 'TRUE_FALSE']:
        cand = [q for q in pool if q['type'] == t]
        k = min(want[t], len(cand))
        missing += want[t] - k
        chosen += R.sample(cand, k)
    cand = [q for q in pool if q['type'] == 'MULTIPLE_CHOICE']
    chosen += R.sample(cand, min(len(cand), want['MULTIPLE_CHOICE'] + missing))
    order = {'MULTIPLE_CHOICE': 0, 'TRUE_FALSE': 1, 'NUMERIC': 2, 'OPEN_ENDED': 3}
    R.shuffle(chosen)
    chosen.sort(key=lambda q: order[q['type']])
    eid = len(exams) + 1
    eqs = []
    for pos, q in enumerate(chosen, start=1):
        v = version_at(q, created)
        eqs.append(dict(exam=eid, pos=pos, q=q, v=v, pts=points_at(q, created)))
    total = sum(e['pts'] for e in eqs)
    year = start.year if start else 2027
    e = dict(id=eid, code=f'{code}-{SHORT[etype]}-{year}', course=course, type=etype,
             title=f'{course["title"]} {TYPE_NAME[etype]}' + (f' {year}' if year == 2027 else ''),
             duration=dur, pass_mark=half(total * pm_share), total=total, fee=fee, created=created, start=start,
             questions=eqs, status='DRAFT')
    exams.append(e)
    exam_questions.extend(eqs)
    return e


def plan_sessions(e, demand_by_campus, shortage=False):
    """one or two sessions per campus with demand, same start time"""
    start = e['start']
    out = []
    for campus in (1, 2, 3):
        n = demand_by_campus.get(campus, 0)
        if n == 0:
            continue
        crooms = sorted([r for r in rooms if r['campus'] == campus], key=lambda r: r['seats'])
        need = math.ceil(n * (0.62 if shortage else 1.08)) + (0 if shortage else 2)
        pick = next((r for r in crooms if r['seats'] >= need), None)
        chosen = [pick] if pick else [crooms[-1], next(r for r in crooms if r['seats'] >= need - crooms[-1]['seats'] and r is not crooms[-1])]
        for r in chosen:
            cap = r['seats'] if not shortage else min(r['seats'], max(8, math.ceil(need / len(chosen))))
            out.append(dict(id=None, exam=e, room=r, start=start, cap=cap, status='SCHEDULED', finalized=None,
                            open_at=(start - dt.timedelta(days=30)).replace(hour=9, minute=0)))
    for s in out:
        s['id'] = len(sessions) + 1
        sessions.append(s)
        ledger.append(dict(session=s['id'], reg=None, type='OPEN', delta=s['cap'], at=s['open_at']))
    return out


def assign_proctors(s):
    need = math.ceil(s['cap'] / 40)
    extra = 1 if R.random() < 0.35 else 0
    dept = s['exam']['course']['dept']
    cands = [i for i in dept_staff(dept) if (i, s['start']) not in busy]
    R.shuffle(cands)
    others = [i['id'] for i in instructors if i['dept'] != dept and (i['id'], s['start']) not in busy]
    R.shuffle(others)
    cands += others
    for k in range(need + extra):
        iid = cands[k]
        busy.add((iid, s['start']))
        at = rand_time(s['open_at'] + dt.timedelta(days=1), s['open_at'] + dt.timedelta(days=6))
        row = dict(session=s['id'], instr=iid, role='CHIEF' if k == 0 else 'ASSISTANT', status='ASSIGNED', at=at, withdrawn=None)
        if k >= need and R.random() < 0.45:         # an extra assistant withdraws (BR5 still holds)
            row['status'] = 'WITHDRAWN'
            row['withdrawn'] = rand_time(at + dt.timedelta(days=1), min(s['start'] - dt.timedelta(days=1), at + dt.timedelta(days=12)))
        proctors.append(row)


def new_registration(sid, s, at):
    rid = len(registrations) + 1
    fee = s['exam']['fee'] or D(0)
    r = dict(id=rid, student=sid, session=s, status='REGISTERED', fee=fee, at=at, cancelled=None, score=None, graded=None)
    registrations.append(r)
    REG[rid] = r
    ledger.append(dict(session=None, reg=rid, type='REGISTER', delta=-1, at=at))
    return r


def run_registrations(e, ss, eligible, rate, not_before=None):
    """students register in time order; cancellations release seats"""
    start = ss[0]['start']
    events = []
    for sid in eligible:
        if R.random() >= rate or STUD[sid]['late']:
            continue                 # students who joined in December have not registered yet
        lo = max(ss[0]['open_at'] + dt.timedelta(hours=1), enrolments[(sid, e['course']['code'])]['at'] + dt.timedelta(days=1),
                 not_before or ss[0]['open_at'])
        hi = start - dt.timedelta(days=1)
        if lo >= hi:
            continue
        at = rand_time(lo, hi)
        if at > DATA_END:
            continue                 # will register after the end of the data
        events.append((at, sid))
    events.sort()
    taken = {s['id']: 0 for s in ss}

    def choose(sid):
        home = [s for s in ss if s['room']['campus'] == STUD[sid]['campus'] and taken[s['id']] < s['cap']]
        anyf = [s for s in ss if taken[s['id']] < s['cap']]
        return R.choice(home) if home else (R.choice(anyf) if anyf else None)

    for at, sid in events:
        s = choose(sid)
        if not s:
            continue
        r = new_registration(sid, s, at)
        taken[s['id']] += 1
        if R.random() < 0.045:      # cancels before the start, maybe registers again
            c_at = rand_time(at + dt.timedelta(hours=2), min(start - dt.timedelta(hours=6), DATA_END))
            if c_at <= at or c_at >= start or c_at > DATA_END:
                continue
            r['status'], r['cancelled'] = 'CANCELLED', c_at
            ledger.append(dict(session=None, reg=r['id'], type='CANCEL', delta=1, at=c_at))
            taken[s['id']] -= 1
            if R.random() < 0.5:
                again = rand_time(c_at + dt.timedelta(hours=3), min(start - dt.timedelta(days=1), DATA_END))
                s2 = choose(sid)
                if s2 and c_at < again < start - dt.timedelta(hours=12) and again <= DATA_END:
                    new_registration(sid, s2, again)
                    taken[s2['id']] += 1


def response_for(q, v, st, start):
    """returns (selected_label, numeric_response, text_response) and whether it is blank"""
    it = q['item']
    p = st['skill'] + {'EASY': 0.12, 'MEDIUM': -0.02, 'HARD': -0.2}[q['diff']] + R.gauss(0, 0.08)
    if v.get('ambiguous'):
        p -= q.get('penalty', 0)
    p = clamp(p, 0.03, 0.97)
    if q['type'] in ('MULTIPLE_CHOICE', 'TRUE_FALSE'):
        if R.random() < 0.02:
            return None, None, None
        if q['type'] == 'TRUE_FALSE':
            p = clamp(p + 0.05, 0.05, 0.98)
        labels = [l for l, _ in v['options']]
        corr = v['key']['correct']
        return (corr if R.random() < p else R.choice([l for l in labels if l != corr])), None, None
    if q['type'] == 'NUMERIC':
        if R.random() < 0.04:
            return None, None, None
        exp, tol = v['key']['exp'], v['key']['tol']
        if R.random() < p:
            val = exp if tol == 0 or R.random() < 0.7 else exp + (tol / 2 if R.random() < 0.5 else -tol / 2)
        else:
            val = (exp * D(R.choice(['0.9', '1.1', '0.5', '2', '1.25']))).quantize(Decimal('0.01'), ROUND_HALF_UP)
            if abs(val - exp) <= tol:
                val = exp + tol * 5 + 1
        return None, val, None
    if R.random() < 0.04:
        return None, None, None
    a, b = it['terms']
    (t0, d0), (t1, d1) = q['pairs'][a], q['pairs'][b]
    quality = clamp(p + R.gauss(0, 0.1), 0, 1)
    parts = [f'{t0[0].upper() + t0[1:]} is {d0}.']
    if quality > 0.45:
        parts.append(f'{t1[0].upper() + t1[1:]} is {d1}.')
    if quality > 0.7:
        parts.append(f'For example, in {q["ctx"]} this difference matters when decisions are made.')
    if quality < 0.3:
        parts = [f'{t0[0].upper() + t0[1:]} and {t1} are similar ideas that are used in practice.']
    return None, None, ' '.join(parts)


def mark_exam(e, ss):
    """attempts, answers and marking passes for a finalized exam; returns per-student result"""
    course = e['course']
    staff = dept_staff(course['dept'])
    head = staff[0]
    moderator = head if course['instr'] != head else staff[1]
    junior = staff[3]
    finalized = (e['start'] + dt.timedelta(days=3)).replace(hour=17, minute=0)
    results = {}
    regs = [r for r in registrations if r['session'] in ss and r['status'] == 'REGISTERED']
    for r in regs:
        if R.random() < 0.03:
            r['status'] = 'ABSENT'
            results[r['student']] = 'ABSENT'
            continue
        st = STUD[r['student']]
        start = r['session']['start']
        chk = start - dt.timedelta(minutes=R.randint(3, 15))
        sub = (start + dt.timedelta(minutes=e['duration'] * R.uniform(0.55, 0.98))).replace(second=0, microsecond=0)
        aid = len(attempts) + 1
        attempts.append(dict(id=aid, reg=r['id'], checked=chk, submitted=sub))
        total = D(0)
        n = len(e['questions'])
        for eq in e['questions']:
            q, v = eq['q'], eq['v']
            sel, num, txt = response_for(q, v, st, start)
            blank = sel is None and num is None and txt is None
            ans_at = None if blank else min(sub, start + dt.timedelta(minutes=e['duration'] * (eq['pos'] - R.uniform(0.1, 0.9)) / n * 0.95))
            ans_at = ans_at.replace(second=0, microsecond=0) if ans_at else None
            xid = len(answers) + 1
            answers.append(dict(id=xid, attempt=aid, pos=eq['pos'], sel=sel, num=num, txt=txt, at=ans_at, eq=eq, reg=r))
            plist = []
            if q['type'] == 'OPEN_ENDED' and not blank:
                marker = junior if (len(regs) >= 40 and R.random() < 0.4) else course['instr']
                skill_p = clamp(st['skill'] + {'EASY': 0.1, 'MEDIUM': 0, 'HARD': -0.15}[q['diff']] + R.gauss(0, 0.12), 0, 1)
                pts = clamp(half(D(skill_p) * eq['pts']), D(0), eq['pts'])
                m_at = rand_time(start + dt.timedelta(hours=5), finalized - dt.timedelta(hours=12))
                plist.append(dict(marker=marker, points=pts, at=m_at, appeal=None))
                if R.random() < 0.1:                    # moderation pass by a second marker
                    delta = D(R.choice(['-1', '-0.5', '0.5', '1']))
                    delta = clamp(pts + delta, D(0), eq['pts']) - pts
                    if delta != 0:
                        plist.append(dict(marker=moderator, points=delta, at=rand_time(m_at + dt.timedelta(hours=2), finalized - dt.timedelta(hours=1)), appeal=None))
            else:
                if q['type'] == 'OPEN_ENDED':
                    pts = D(0)                          # blank open-ended answer: automatic 0 (A13)
                elif q['type'] == 'NUMERIC':
                    pts = eq['pts'] if (num is not None and abs(num - v['key']['exp']) <= v['key']['tol']) else D(0)
                else:
                    pts = eq['pts'] if sel == v['key']['correct'] else D(0)
                plist.append(dict(marker=None, points=pts, at=sub, appeal=None))
            for k, p in enumerate(plist, start=1):
                p.update(answer=xid, no=k)
                passes.append(p)
                total += p['points']
        r['status'], r['score'], r['graded'] = 'GRADED', total, finalized
        results[r['student']] = 'PASS' if total >= e['pass_mark'] else 'FAIL'
    for s in ss:
        s['status'], s['finalized'] = 'FINALIZED', finalized
    return results


for code, etype, start in calendar:
    e = build_exam(code, etype, start)
    if start is None:
        continue                                        # DRAFT exam without sessions (BR10 case)
    e['status'] = 'PUBLISHED'
    open_at = start - dt.timedelta(days=30)
    if etype in ('MIDTERM', 'FINAL'):
        eligible = enrolled(code, open_at + dt.timedelta(days=20)) if start > DATA_END else enrolled(code, open_at)
        rate = 0.94
    elif etype == 'RETAKE':
        eligible = [sid for sid, res in final_results[code].items() if res in ('FAIL', 'ABSENT')]
        rate = 0.75
    else:
        eligible = enrolled(code, open_at)
        rate = 0.36 if start < DATA_END else 0.42
    demand = {}
    for sid in eligible:
        demand[STUD[sid]['campus']] = demand.get(STUD[sid]['campus'], 0) + 1
    if etype in ('RETAKE', 'CERTIFICATE'):
        demand = {c: math.ceil(n * rate) for c, n in demand.items() if n * rate >= 2}
        if not demand:
            demand = {1: 2}
    shortage = code == 'FIN201' and etype == 'FINAL'
    ss = plan_sessions(e, demand, shortage=shortage)
    for s in ss:
        assign_proctors(s)
    not_before = None
    if etype == 'RETAKE':           # registration opens when the final's grades are out
        not_before = next(s['finalized'] for s in sessions if s['exam']['course']['code'] == code
                          and s['exam']['type'] == 'FINAL') + dt.timedelta(hours=2)
    run_registrations(e, ss, eligible, rate, not_before)
    if start < DATA_END:
        res = mark_exam(e, ss)
        if etype == 'FINAL':
            final_results[code] = res
        e['status'] = 'CLOSED'

# ---------------------------------------------------------------------
# Appeals (within 7 days after finalization; accepted ones may add a pass)
# ---------------------------------------------------------------------
ANSWER = {x['id']: x for x in answers}
pass_by_answer = {}
for p in passes:
    pass_by_answer.setdefault(p['answer'], []).append(p)
cands = []
for x in answers:
    q = x['eq']['q']
    if x['reg']['status'] != 'GRADED':
        continue
    awarded = sum(p['points'] for p in pass_by_answer[x['id']])
    if q['type'] == 'OPEN_ENDED' and x['txt'] and awarded < x['eq']['pts']:
        cands.append((x, 'OPEN'))
    elif q['type'] == 'NUMERIC' and x['num'] is not None and awarded == 0:
        cands.append((x, 'NUM'))
R.shuffle(cands)
picked = [c for c in cands if c[1] == 'OPEN'][:56] + [c for c in cands if c[1] == 'NUM'][:12]
picked.sort(key=lambda c: c[0]['id'])
for x, kind in picked:
    s = x['reg']['session']
    sub = rand_time(s['finalized'] + dt.timedelta(hours=4), s['finalized'] + dt.timedelta(days=6, hours=20))
    if sub > DATA_END:
        continue
    course = s['exam']['course']
    apid = len(appeals) + 1
    ap = dict(id=apid, answer=x['id'], reason=R.choice(APPEAL_REASONS_OPEN if kind == 'OPEN' else APPEAL_REASONS_NUMERIC),
              at=sub, status='PENDING', by=None, decided=None)
    delay = dt.timedelta(days=R.uniform(0.5, 6.5) if R.random() < 0.72 else R.uniform(7.5, 14))
    dec = (sub + delay).replace(second=0, microsecond=0)
    if dec <= DATA_END:
        ap['status'] = 'ACCEPTED' if R.random() < 0.45 else 'REJECTED'
        ap['by'], ap['decided'] = course['instr'], dec
        if ap['status'] == 'ACCEPTED' and R.random() < 0.8:
            plist = pass_by_answer[x['id']]
            awarded = sum(p['points'] for p in plist)
            add = min(D(R.choice(['0.5', '1', '1.5', '2'])) if kind == 'OPEN' else D(1), x['eq']['pts'] - awarded)
            if add > 0:
                p = dict(answer=x['id'], no=len(plist) + 1, marker=course['instr'], points=add, at=dec, appeal=apid)
                plist.append(p)
                passes.append(p)
                r = x['reg']
                old = r['score']
                r['score'] = old + add
                audit.append(('registration', f'registration {r["id"]}', 'final_score', str(q2(old)), str(q2(r['score'])), INSTR[course['instr']]['login'], dec))
    appeals.append(ap)

# ---------------------------------------------------------------------
# Payments for RETAKE / CERTIFICATE registrations (due 3 days before the session)
# ---------------------------------------------------------------------
for r in sorted(registrations, key=lambda r: r['at']):
    if r['fee'] == 0 or r['status'] == 'CANCELLED':
        continue
    due = r['session']['start'] - dt.timedelta(days=3)
    fee = r['fee']
    u = R.random()
    plan = []
    if u < 0.62:                                    # paid in time, in one or two parts
        last = min(due, DATA_END)
        if R.random() < 0.4 and fee >= 1000:
            t1 = rand_time(r['at'], r['at'] + (last - r['at']) / 2)
            plan = [(fee / 2, t1), (fee / 2, rand_time(t1 + dt.timedelta(hours=1), last))]
        elif R.random() < 0.4:
            t1 = rand_time(r['at'], r['at'] + (last - r['at']) / 2)
            plan = [(D(500), t1), (fee - 500, rand_time(t1 + dt.timedelta(hours=1), last))]
        else:
            plan = [(fee, rand_time(r['at'], last))]
    elif u < 0.78:                                  # paid late
        t = rand_time(due + dt.timedelta(hours=12), due + dt.timedelta(days=R.randint(2, 20)))
        if t <= DATA_END:
            plan = [(fee, t)]
    elif u < 0.9:                                   # partly paid, rest open
        plan = [(fee / 2, rand_time(r['at'], min(due, DATA_END)))]
    for amount, t in plan:
        if t < r['at'] or t > DATA_END:
            continue
        payments.append(dict(reg=r['id'], amount=q2(amount), method=R.choices(['CARD', 'BANK_TRANSFER', 'CASH'], [6, 3, 1])[0], at=t))
payments.sort(key=lambda p: p['at'])

# ---------------------------------------------------------------------
# Audit log (BR11): awarded-point changes, grades, answer-key corrections
# ---------------------------------------------------------------------
# old_value / new_value are jsonb: numbers are written as JSON numbers (e.g. 18.50),
# texts as JSON strings
running = {}
for p in sorted(passes, key=lambda p: (p['at'], p['answer'], p['no'])):
    old = running.get(p['answer'])
    new = (old or D(0)) + p['points']
    running[p['answer']] = new
    who = INSTR[p['marker']]['login'] if p['marker'] else 'portal_service'
    audit.append(('marking_pass', f'answer {p["answer"]}', 'awarded_total', None if old is None else str(q2(old)), str(q2(new)), who, p['at']))
appeal_points = {}
for p in passes:
    if p['appeal']:
        rid = ANSWER[p['answer']]['reg']['id']
        appeal_points[rid] = appeal_points.get(rid, D(0)) + p['points']
for r in registrations:
    if r['status'] == 'GRADED':
        first = r['score'] - appeal_points.get(r['id'], D(0))
        audit.append(('registration', f'registration {r["id"]}', 'final_score', None, str(q2(first)), 'registrar_office', r['graded']))
# three model answers were corrected five days after an exam that used them (A5: audited
# key corrections). The correction belongs to the version the exam used, and each
# (question, version) is corrected at most once.
key_fixes = []
corrected = set()
for month in (4, 6, 11):
    e = next(e for e in exams if e['start'] and e['start'].year == 2026 and e['start'].month == month)
    eq = next(eq for eq in e['questions']
              if eq['q']['type'] == 'OPEN_ENDED' and (eq['q']['id'], eq['v']['no']) not in corrected)
    corrected.add((eq['q']['id'], eq['v']['no']))
    key_fixes.append((eq['q'], eq['v'], (e['start'] + dt.timedelta(days=5)).date()))
for q, v, day in key_fixes:
    when = office_time(day)
    assert when > v['created'], 'a key correction cannot precede its version'
    old = v['key']['model'].split(' A full answer')[0]
    audit.append(('answer_key', f'question {q["code"]} version {v["no"]}', 'model_answer', json.dumps(old, ensure_ascii=False),
                  json.dumps(v['key']['model'], ensure_ascii=False),
                  INSTR[COURSE[topic_course[q['tcode']]]['instr']]['login'], when))
audit.sort(key=lambda a: a[6])

# exam status for sessions that are not finalized stays PUBLISHED; DRAFT exams have no sessions
for e in exams:
    if e['start'] is None:
        e['status'] = 'DRAFT'

# =====================================================================
# Output
# =====================================================================


def esc(v):
    if v is None:
        return r'\N'
    if isinstance(v, bool):
        return 't' if v else 'f'
    if isinstance(v, dt.datetime):
        return ts(v)
    if isinstance(v, dt.date):
        return v.isoformat()
    s = str(v)
    return s.replace('\\', '\\\\').replace('\t', '\\t').replace('\n', '\\n')


def copy(table, cols, rows):
    lines = [f'COPY exam.{table} ({", ".join(cols)}) FROM stdin;']
    lines += ['\t'.join(esc(v) for v in row) for row in rows]
    lines.append('\\.')
    lines.append('')
    return '\n'.join(lines)


reg_ledger = sorted(ledger, key=lambda m: (m['at'], 0 if m['type'] == 'OPEN' else 1))
free = {s['id']: 0 for s in sessions}
for m in reg_ledger:
    sid = m['session'] if m['session'] else REG[m['reg']]['session']['id']
    free[sid] += m['delta']

out = []
out.append(f"""-- =====================================================================
-- CMPE351 Project 03 - S2 Quiz & Exam Platform (Pusula Academy)
-- 06_seed.sql : sample data for 2026 (Part D)
--
-- GENERATED FILE - do not edit by hand. Source: scripts/generate_seed.py
-- (deterministic; run it again to reproduce this file exactly).
--
-- Volumes: {len(CAMPUSES)} campuses, {len(rooms)} rooms, {len(DEPARTMENTS)} departments, {len(instructors)} instructors,
-- {len(students)} students, {len(courses)} courses, {len(enrolments)} enrolments, {len(TOPIC_ROWS)} topics,
-- {len(questions)} questions, {sum(len(q['versions']) for q in questions)} question versions,
-- {sum(len(v['options']) for q in questions for v in q['versions'])} options, {len(exams)} exams, {len(exam_questions)} exam questions,
-- {len(sessions)} sessions, {len(proctors)} proctor assignments, {len(registrations)} registrations,
-- {len(attempts)} attempts, {len(answers)} answers, {len(passes)} marking passes, {len(payments)} payments,
-- {len(appeals)} appeals, {len(ledger)} seat-ledger rows, {len(audit)} audit-log rows.
--
-- Run through build.sh, after the schema and the constraint tests (which
-- leave all tables empty and reset the identity sequences). Run on its own,
-- it opens its own transaction: department and instructor reference each
-- other through DEFERRABLE foreign keys, checked at commit.
-- =====================================================================

\\if :{{?in_build}}
\\else
BEGIN;
\\endif
SET LOCAL search_path = exam;
""")

SEED_TABLES = ['campus', 'room', 'department', 'instructor', 'student', 'student_email', 'course', 'enrolment', 'topic',
          'question', 'question_version', 'question_option', 'answer_key', 'exam', 'exam_question', 'exam_session',
          'proctor_assignment', 'registration', 'payment', 'seat_movement', 'attempt', 'answer', 'appeal',
          'marking_pass', 'audit_log']
out.append('''-- The data is a finished history with its own timestamps (the OPEN ledger rows,
-- grades, audit rows, ...). The business-rule triggers of 03_triggers.sql would
-- rewrite parts of it with the current time, so they are switched off while it
-- loads and switched on again at the end; foreign keys stay checked (DISABLE
-- TRIGGER USER keeps the constraint triggers). tests/invariants.sql and
-- tests/seed_checks.sql then prove that the loaded data satisfies the rules,
-- and every later change goes through the triggers.''')
for t in SEED_TABLES:
    out.append(f'ALTER TABLE exam.{t} DISABLE TRIGGER USER;')
out.append('')
out.append(copy('campus', ['campus_id', 'name', 'city', 'district'], [c[:4] for c in CAMPUSES]))
out.append(copy('room', ['room_id', 'campus_id', 'room_code', 'building', 'seat_count'],
                [(r['id'], r['campus'], r['code'], r['building'], r['seats']) for r in rooms]))
out.append(copy('department', ['department_id', 'name', 'head_instructor_id'],
                [(d, n, dept_staff(d)[0]) for d, n in DEPARTMENTS]))
out.append(copy('instructor', ['instructor_id', 'department_id', 'coordinator_id', 'first_name', 'last_name', 'email', 'hired_on'],
                [(i['id'], i['dept'], i['coord'], i['first'], i['last'], f'{i["login"]}@pusula.example', i['hired']) for i in instructors]))
out.append(copy('student', ['student_id', 'student_no', 'first_name', 'last_name', 'home_city'],
                [(s['id'], s['no'], s['first'], s['last'], s['city']) for s in students]))
out.append(copy('student_email', ['email', 'student_id'], emails))
out.append(copy('course', ['course_id', 'course_code', 'title', 'department_id', 'instructor_id'],
                [(c['id'], c['code'], c['title'], c['dept'], c['instr']) for c in courses]))
out.append(copy('enrolment', ['student_id', 'course_id', 'status', 'enrolled_at'],
                [(sid, COURSE[code]['id'], e['status'], e['at']) for (sid, code), e in sorted(enrolments.items(), key=lambda kv: (kv[0][0], COURSE[kv[0][1]]['id']))]))
out.append(copy('topic', ['topic_id', 'topic_code', 'name'], TOPIC_ROWS))
out.append(copy('question', ['question_id', 'question_code', 'topic_id', 'author_id', 'question_type', 'difficulty',
                             'default_points', 'status', 'created_at', 'retired_at'],
                [(q['id'], q['code'], q['topic'], q['author'], q['type'], q['diff'], q['pts_now'], q['status'], q['created'], q['retired'])
                 for q in questions]))
out.append(copy('question_version', ['question_id', 'version_no', 'stem', 'numeric_unit', 'max_words', 'created_by', 'created_at'],
                [(q['id'], v['no'], v['stem'], v['unit'], v['max_words'], v['by'], v['created']) for q in questions for v in q['versions']]))
out.append(copy('question_option', ['question_id', 'version_no', 'label', 'option_text'],
                [(q['id'], v['no'], l, t) for q in questions for v in q['versions'] for l, t in v['options']]))
out.append(copy('answer_key', ['question_id', 'version_no', 'correct_label', 'expected_value', 'tolerance', 'model_answer'],
                [(q['id'], v['no'], v['key'].get('correct'), v['key'].get('exp'), v['key'].get('tol'), v['key'].get('model'))
                 for q in questions for v in q['versions']]))
out.append(copy('exam', ['exam_id', 'exam_code', 'course_id', 'exam_type', 'title', 'duration_minutes', 'pass_mark',
                         'total_points', 'fee', 'status', 'created_at'],
                [(e['id'], e['code'], e['course']['id'], e['type'], e['title'], e['duration'], e['pass_mark'], e['total'],
                  e['fee'], e['status'], e['created']) for e in exams]))
out.append(copy('exam_question', ['exam_id', 'position', 'question_id', 'version_no', 'points'],
                [(eq['exam'], eq['pos'], eq['q']['id'], eq['v']['no'], eq['pts']) for eq in exam_questions]))
out.append(copy('exam_session', ['session_id', 'exam_id', 'room_id', 'starts_at', 'capacity', 'free_seats', 'status', 'finalized_at'],
                [(s['id'], s['exam']['id'], s['room']['id'], s['start'], s['cap'], free[s['id']], s['status'], s['finalized']) for s in sessions]))
out.append(copy('proctor_assignment', ['session_id', 'instructor_id', 'role', 'status', 'assigned_at', 'withdrawn_at'],
                [(p['session'], p['instr'], p['role'], p['status'], p['at'], p['withdrawn']) for p in proctors]))
out.append(copy('registration', ['registration_id', 'student_id', 'session_id', 'status', 'fee_amount', 'registered_at',
                                 'cancelled_at', 'final_score', 'graded_at'],
                [(r['id'], r['student'], r['session']['id'], r['status'], r['fee'], r['at'], r['cancelled'], r['score'], r['graded'])
                 for r in registrations]))
out.append(copy('payment', ['payment_id', 'registration_id', 'amount', 'method', 'paid_at'],
                [(k, p['reg'], p['amount'], p['method'], p['at']) for k, p in enumerate(payments, start=1)]))
out.append(copy('seat_movement', ['movement_id', 'session_id', 'registration_id', 'movement_type', 'delta', 'created_at'],
                [(k, m['session'], m['reg'], m['type'], m['delta'], m['at']) for k, m in enumerate(reg_ledger, start=1)]))
out.append(copy('attempt', ['attempt_id', 'registration_id', 'checked_in_at', 'submitted_at'],
                [(a['id'], a['reg'], a['checked'], a['submitted']) for a in attempts]))
out.append(copy('answer', ['answer_id', 'attempt_id', 'position', 'selected_label', 'numeric_response', 'text_response', 'answered_at'],
                [(x['id'], x['attempt'], x['pos'], x['sel'], x['num'], x['txt'], x['at']) for x in answers]))
out.append(copy('appeal', ['appeal_id', 'answer_id', 'reason', 'submitted_at', 'status', 'decided_by', 'decided_at'],
                [(a['id'], a['answer'], a['reason'], a['at'], a['status'], a['by'], a['decided']) for a in appeals]))
out.append(copy('marking_pass', ['answer_id', 'pass_no', 'marker_id', 'points', 'marked_at', 'appeal_id'],
                [(p['answer'], p['no'], p['marker'], p['points'], p['at'], p['appeal']) for p in sorted(passes, key=lambda p: (p['answer'], p['no']))]))
out.append(copy('audit_log', ['log_id', 'table_name', 'record_key', 'column_name', 'old_value', 'new_value', 'changed_by', 'changed_at'],
                [(k,) + a for k, a in enumerate(audit, start=1)]))

seqs = [('campus', 'campus_id'), ('room', 'room_id'), ('department', 'department_id'), ('instructor', 'instructor_id'),
        ('student', 'student_id'), ('course', 'course_id'), ('topic', 'topic_id'), ('question', 'question_id'),
        ('exam', 'exam_id'), ('exam_session', 'session_id'), ('registration', 'registration_id'), ('payment', 'payment_id'),
        ('seat_movement', 'movement_id'), ('attempt', 'attempt_id'), ('answer', 'answer_id'), ('appeal', 'appeal_id'),
        ('audit_log', 'log_id')]
out.append('-- check the deferred department <-> instructor foreign keys now: ALTER TABLE')
out.append('-- refuses to run while deferred trigger events are pending')
out.append('SET CONSTRAINTS ALL IMMEDIATE;')
for t in SEED_TABLES:
    out.append(f'ALTER TABLE exam.{t} ENABLE TRIGGER USER;')
out.append('')
out.append('-- identity columns continue after the loaded ids')
out.append('DO $$')
out.append('BEGIN')
for t, c in seqs:
    out.append(f"  PERFORM setval(pg_get_serial_sequence('exam.{t}', '{c}'), (SELECT max({c}) FROM exam.{t}));")
out.append('END $$;')
out.append('')
out.append('-- planner statistics for the freshly loaded tables (the checks that follow in the')
out.append('-- same build transaction would otherwise get poor plans; ANALYZE sees the new rows)')
out.append('ANALYZE exam.answer, exam.marking_pass, exam.audit_log, exam.registration, exam.attempt,')
out.append('        exam.seat_movement, exam.exam_question, exam.exam_session, exam.payment, exam.appeal,')
out.append('        exam.question, exam.question_version, exam.question_option, exam.answer_key,')
out.append('        exam.enrolment, exam.student, exam.student_email, exam.proctor_assignment, exam.exam,')
out.append('        exam.instructor, exam.department, exam.course, exam.topic, exam.room, exam.campus;')
out.append('\\if :{?in_build}')
out.append('\\else')
out.append('COMMIT;')
out.append('\\endif')
out.append('')
text = '\n'.join(out)

if '--check' in sys.argv:
    with open(OUT, encoding='utf-8') as f:
        same = f.read() == text
    print('sql/06_seed.sql is up to date' if same else 'sql/06_seed.sql differs from the generator output')
    sys.exit(0 if same else 1)
with open(OUT, 'w', encoding='utf-8') as f:
    f.write(text)
print(f'wrote {os.path.relpath(OUT, ROOT)}: {len(text) // 1024} KiB')
