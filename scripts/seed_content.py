"""
Static content for scripts/generate_seed.py: organization, people, courses
and the question bank texts (topics with term/definition pairs).

Everything here is invented for the Pusula Academy scenario. E-mail
addresses use the reserved .example top-level domain.
"""

CAMPUSES = [
    # id, name, city, district, room-code prefix
    (1, 'Kadıköy Campus', 'İstanbul', 'Kadıköy', 'KDK'),
    (2, 'Çankaya Campus', 'Ankara', 'Çankaya', 'CNK'),
    (3, 'Bornova Campus', 'İzmir', 'Bornova', 'BRN'),
]

ROOMS = [
    # campus, room code, building, seats
    (1, 'KDK-A101', 'A Block', 40), (1, 'KDK-A102', 'A Block', 32),
    (1, 'KDK-B204', 'B Block', 40), (1, 'KDK-C301', 'C Block', 60),
    (2, 'CNK-A105', 'A Block', 40), (2, 'CNK-A110', 'A Block', 24),
    (2, 'CNK-B201', 'B Block', 60), (2, 'CNK-B202', 'B Block', 32),
    (3, 'BRN-A201', 'A Block', 40), (3, 'BRN-A202', 'A Block', 32),
    (3, 'BRN-C101', 'C Block', 60), (3, 'BRN-C102', 'C Block', 24),
]

DEPARTMENTS = [
    (1, 'Accounting and Finance'),
    (2, 'Information Technology'),
    (3, 'Foreign Languages'),
    (4, 'Business Administration'),
    (5, 'Design and Media'),
]

# six instructors per department: head, two seniors, three juniors
INSTRUCTOR_NAMES = [
    ('Ayşe', 'Yılmaz'), ('Mehmet', 'Demir'), ('Elif', 'Şahin'), ('Burak', 'Çelik'), ('Zeynep', 'Aydın'), ('Emre', 'Öztürk'),
    ('Can', 'Aksoy'), ('Deniz', 'Kara'), ('Selin', 'Koç'), ('Oğuz', 'Kurt'), ('Merve', 'Arslan'), ('Kerem', 'Doğan'),
    ('Hülya', 'Erdem'), ('James', 'Whitfield'), ('Gizem', 'Polat'), ('Anna', 'Becker'), ('Tolga', 'Yıldız'), ('Ece', 'Güneş'),
    ('Serkan', 'Aslan'), ('Pınar', 'Çetin'), ('Murat', 'Kaya'), ('Derya', 'Bulut'), ('Hakan', 'Özdemir'), ('Seda', 'Tekin'),
    ('Levent', 'Uçar'), ('İrem', 'Karaca'), ('Barış', 'Ateş'), ('Nazlı', 'Sarı'), ('Onur', 'Keskin'), ('Buse', 'Yavuz'),
]

FIRST_NAMES = [
    'Ahmet', 'Ali', 'Alp', 'Arda', 'Aslı', 'Ayça', 'Aylin', 'Bahar', 'Batuhan', 'Berk', 'Berkay', 'Beyza', 'Büşra',
    'Cansu', 'Cem', 'Ceren', 'Damla', 'Doruk', 'Duygu', 'Ebru', 'Ege', 'Ekin', 'Emir', 'Enes', 'Esra', 'Eylül',
    'Fatih', 'Furkan', 'Gamze', 'Gökay', 'Gökhan', 'Hande', 'İlayda', 'İlker', 'Kaan', 'Kübra', 'Melis', 'Mert',
    'Mustafa', 'Nehir', 'Nil', 'Ozan', 'Öykü', 'Rabia', 'Sena', 'Sinan', 'Su', 'Şeyma', 'Tuana', 'Tuğba', 'Umut',
    'Utku', 'Yağmur', 'Yasemin', 'Yiğit', 'Yusuf', 'Zehra', 'Zeynep', 'Deniz', 'Elif',
]
LAST_NAMES = [
    'Acar', 'Akın', 'Akkaya', 'Altun', 'Avcı', 'Aydoğan', 'Bayram', 'Bozkurt', 'Coşkun', 'Çakır', 'Duman',
    'Eren', 'Erdoğan', 'Güler', 'Gündoğdu', 'Işık', 'Kahraman', 'Kalkan', 'Karakaya', 'Kılıç', 'Korkmaz',
    'Kocabaş', 'Kuru', 'Metin', 'Oral', 'Önal', 'Özkan', 'Özer', 'Parlak', 'Sevim', 'Soylu', 'Şimşek',
    'Taş', 'Temiz', 'Toprak', 'Turan', 'Uysal', 'Ünal', 'Yalçın', 'Yaman', 'Yazıcı', 'Yener', 'Yücel', 'Zengin',
]

# home city -> nearest campus, weight
CITIES = [
    ('İstanbul', 1, 30), ('Kocaeli', 1, 6), ('Bursa', 1, 7), ('Tekirdağ', 1, 3),
    ('Ankara', 2, 22), ('Eskişehir', 2, 5), ('Konya', 2, 5), ('Kayseri', 2, 3), ('Samsun', 2, 3),
    ('İzmir', 3, 18), ('Manisa', 3, 4), ('Denizli', 3, 3), ('Antalya', 3, 4), ('Aydın', 3, 3),
]

# code, title, department, instructor offset in the department (0 = head), term, example context
COURSES = [
    ('ACC101', 'Financial Accounting',        1, 0, 'spring', 'a small furniture shop'),
    ('ACC102', 'Cost Accounting',             1, 1, 'spring', 'a bakery that sells bread and cakes'),
    ('FIN201', 'Corporate Finance',           1, 2, 'fall',   'a logistics company that plans a new warehouse'),
    ('WEB101', 'Web Programming',             2, 1, 'spring', 'an online booking page for a hair salon'),
    ('DB101',  'Database Fundamentals',       2, 0, 'spring', 'a library that lends books to members'),
    ('NET101', 'Computer Networks',           2, 2, 'fall',   'a small office with twenty computers'),
    ('ENG101', 'Business English',            3, 1, 'spring', 'a supplier who delivered the wrong goods'),
    ('ENG102', 'English for Presentations',   3, 0, 'fall',   'a product launch presentation'),
    ('GER101', 'German for Business',         3, 3, 'fall',   'a trade fair visit in Frankfurt'),
    ('MGT101', 'Principles of Management',    4, 0, 'spring', 'a restaurant chain that opens a new branch'),
    ('MKT101', 'Marketing Basics',            4, 1, 'spring', 'a new brand of olive oil'),
    ('HRM101', 'Human Resource Management',   4, 2, 'fall',   'a call centre that hires twenty agents'),
    ('GRD101', 'Graphic Design Basics',       5, 0, 'spring', 'a poster for a jazz festival'),
    ('PHO101', 'Digital Photography',         5, 1, 'fall',   'product photos for an online shop'),
    ('UXD101', 'User Experience Design',      5, 2, 'fall',   'a mobile banking app'),
]

# topic code, name, course code, numeric generator key (or None),
# fall course that also uses the topic (or None), five (term, definition) pairs
TOPICS = [
    ('ACC-BS', 'Balance Sheet', 'ACC101', 'acc_bs', 'FIN201', [
        ('asset', 'a resource controlled by the company that is expected to bring future economic benefits'),
        ('liability', 'a present obligation that the company expects to settle by giving up resources'),
        ('equity', 'the residual interest in the assets after deducting all liabilities'),
        ('current asset', 'an asset expected to be turned into cash or used up within one year'),
        ('retained earnings', 'the accumulated profits that have not been paid out as dividends'),
    ]),
    ('ACC-IS', 'Income Statement', 'ACC101', 'acc_is', None, [
        ('revenue', 'income earned from the ordinary activities of the company'),
        ('accrual basis', 'recording income and expenses when they are earned or incurred, not when cash moves'),
        ('cost of goods sold', 'the cost of the inventory that was sold during the period'),
        ('depreciation', 'the systematic allocation of the cost of a fixed asset over its useful life'),
        ('gross profit', 'revenue minus the cost of goods sold'),
    ]),
    ('ACC-CB', 'Cost Behaviour', 'ACC102', 'acc_cb', None, [
        ('fixed cost', 'a cost that stays the same in total when the activity level changes'),
        ('variable cost', 'a cost that changes in total in proportion to the activity level'),
        ('mixed cost', 'a cost that has both a fixed and a variable part'),
        ('relevant range', 'the activity range in which the cost behaviour assumptions hold'),
        ('direct cost', 'a cost that can be traced to a cost object in an economically feasible way'),
    ]),
    ('ACC-BE', 'Break-even Analysis', 'ACC102', 'acc_be', 'FIN201', [
        ('contribution margin', 'the selling price minus the variable cost of one unit'),
        ('break-even point', 'the sales volume at which total revenue equals total cost'),
        ('margin of safety', 'the amount by which actual sales exceed break-even sales'),
        ('operating leverage', 'the sensitivity of operating profit to a change in sales volume'),
        ('target profit', 'the profit the company plans to earn in a period'),
    ]),
    ('FIN-TV', 'Time Value of Money', 'FIN201', 'fin_tv', None, [
        ('present value', 'the value today of an amount to be received in the future'),
        ('future value', 'the value an amount will grow to at a given interest rate'),
        ('compounding', 'earning interest on both the principal and the interest already earned'),
        ('discount rate', 'the rate used to convert future cash flows into present values'),
        ('annuity', 'a series of equal payments made at regular intervals'),
    ]),
    ('FIN-CB', 'Capital Budgeting', 'FIN201', 'fin_cb', None, [
        ('net present value', 'the present value of cash inflows minus the initial investment'),
        ('payback period', 'the time needed to recover the initial investment from cash inflows'),
        ('internal rate of return', 'the discount rate at which the net present value is zero'),
        ('cash inflow', 'money that comes into the business from a project'),
        ('sunk cost', 'a cost already incurred that cannot be recovered and should not affect decisions'),
    ]),
    ('WEB-HC', 'HTML and CSS', 'WEB101', 'web_hc', 'UXD101', [
        ('semantic element', 'an HTML element whose name describes the meaning of its content'),
        ('CSS selector', 'a pattern that chooses the elements a style rule applies to'),
        ('box model', 'the content, padding, border and margin that make up an element box'),
        ('media query', 'a CSS rule that applies styles only for certain screen conditions'),
        ('flexbox', 'a CSS layout model that arranges items along one axis'),
    ]),
    ('WEB-JS', 'JavaScript Basics', 'WEB101', 'web_js', None, [
        ('variable', 'a named storage location for a value'),
        ('function', 'a reusable block of code that can take parameters and return a value'),
        ('event listener', 'code that runs when a specific event happens on an element'),
        ('array', 'an ordered list of values accessed by index'),
        ('DOM', 'the tree of objects that represents the HTML document in the browser'),
    ]),
    ('DB-SQL', 'SQL Queries', 'DB101', 'db_sql', None, [
        ('primary key', 'a column set that uniquely identifies each row of a table'),
        ('foreign key', 'a column set that refers to the primary key of another table'),
        ('JOIN', 'an operation that combines rows of two tables using a condition'),
        ('GROUP BY', 'a clause that collects rows with equal values into summary rows'),
        ('NULL', 'a marker for a missing or unknown value'),
    ]),
    ('DB-NRM', 'Normalization', 'DB101', None, None, [
        ('functional dependency', 'a constraint where one attribute set determines another'),
        ('first normal form', 'a table form in which every attribute holds a single atomic value'),
        ('candidate key', 'a minimal set of attributes that uniquely identifies a row'),
        ('update anomaly', 'an inconsistency caused by storing the same fact in several rows'),
        ('BCNF', 'a form in which every determinant of a non-trivial dependency is a superkey'),
    ]),
    ('NET-IP', 'IP Addressing', 'NET101', 'net_ip', None, [
        ('subnet mask', 'a value that separates the network part of an address from the host part'),
        ('default gateway', 'the router a host sends packets to when the destination is in another network'),
        ('DHCP', 'a protocol that assigns IP addresses to hosts automatically'),
        ('private address', 'an address range that is not routed on the public internet'),
        ('NAT', 'translation of private addresses to a public address at the router'),
    ]),
    ('NET-PRT', 'Protocols and Ports', 'NET101', 'net_prt', None, [
        ('TCP', 'a connection-oriented transport protocol with reliable delivery'),
        ('UDP', 'a connectionless transport protocol without delivery guarantees'),
        ('DNS', 'a service that translates domain names into IP addresses'),
        ('port number', 'a number that identifies an application endpoint on a host'),
        ('TLS', 'a protocol that encrypts data exchanged between two applications'),
    ]),
    ('ENG-EM', 'Business Emails', 'ENG101', None, None, [
        ('subject line', 'a short summary of the purpose of the email'),
        ('cc', 'sending a copy to someone who should be informed but need not act'),
        ('formal closing', 'an ending such as "Kind regards" before the signature'),
        ('call to action', 'a sentence that tells the reader what to do next'),
        ('attachment', 'a file sent together with the email'),
    ]),
    ('ENG-VOC', 'Business Vocabulary', 'ENG101', None, 'ENG102', [
        ('invoice', 'a document that asks a customer to pay for goods or services'),
        ('deadline', 'the latest time by which something must be done'),
        ('stakeholder', 'a person or group affected by the work of an organisation'),
        ('quotation', 'a document that states the price a supplier will charge'),
        ('agenda', 'a list of the topics to be discussed at a meeting'),
    ]),
    ('ENG-PR', 'Presentation Structure', 'ENG102', None, None, [
        ('hook', 'an opening that catches the attention of the audience'),
        ('outline', 'a short preview of the main parts of the talk'),
        ('summary', 'a short repetition of the key points at the end'),
        ('Q&A session', 'the part where the audience asks questions'),
        ('visual aid', 'a slide, chart or object that supports the spoken message'),
    ]),
    ('ENG-SL', 'Signposting Language', 'ENG102', None, None, [
        ('transition phrase', 'a phrase such as "Moving on to" that links two parts of the talk'),
        ('emphasis phrase', 'a phrase such as "The key point is" that highlights an idea'),
        ('sequencing word', 'a word such as "firstly" that shows the order of points'),
        ('referring back', 'a phrase such as "As I mentioned earlier" that recalls an earlier point'),
        ('concluding phrase', 'a phrase such as "To sum up" that starts the ending'),
    ]),
    ('GER-GR', 'Greetings and Introductions', 'GER101', None, None, [
        ('Guten Tag', 'a formal greeting used during the day'),
        ('Sie', 'the formal form of "you"'),
        ('Wie bitte?', 'a polite way to ask someone to repeat'),
        ('Visitenkarte', 'a business card'),
        ('Auf Wiedersehen', 'a formal way to say goodbye'),
    ]),
    ('GER-NUM', 'Numbers and Dates', 'GER101', 'ger_num', None, [
        ('Termin', 'an appointment'),
        ('Uhrzeit', 'the time of day'),
        ('Rechnung', 'an invoice'),
        ('Datum', 'the date'),
        ('Preis', 'the price'),
    ]),
    ('MGT-PL', 'Planning', 'MGT101', 'mgt_pl', None, [
        ('mission statement', 'a short statement of why the organisation exists'),
        ('SWOT analysis', 'a review of strengths, weaknesses, opportunities and threats'),
        ('strategic plan', 'a long-term plan for the whole organisation'),
        ('operational plan', 'a short-term plan for daily activities'),
        ('SMART goal', 'a goal that is specific, measurable, achievable, relevant and time-bound'),
    ]),
    ('MGT-OR', 'Organizing and Leadership', 'MGT101', None, 'HRM101', [
        ('span of control', 'the number of employees who report to one manager'),
        ('delegation', 'giving a subordinate the authority to carry out a task'),
        ('chain of command', 'the line of authority from the top to the bottom of the organisation'),
        ('transformational leadership', 'a style that inspires followers to go beyond their own interests'),
        ('matrix structure', 'a structure in which employees report to both a functional and a project manager'),
    ]),
    ('MKT-MM', 'Marketing Mix', 'MKT101', 'mkt_mm', None, [
        ('product', 'the good or service offered to meet a customer need'),
        ('price', 'the amount the customer pays for the product'),
        ('place', 'the channels through which the product reaches the customer'),
        ('promotion', 'the communication that informs and persuades customers'),
        ('positioning', 'the place a brand occupies in the minds of customers'),
    ]),
    ('MKT-SEG', 'Segmentation', 'MKT101', None, None, [
        ('market segment', 'a group of customers with similar needs'),
        ('target market', 'the segment a company decides to serve'),
        ('demographic segmentation', 'dividing a market by age, income or education'),
        ('geographic segmentation', 'dividing a market by region or city'),
        ('niche market', 'a small, well-defined segment with special needs'),
    ]),
    ('HRM-REC', 'Recruitment', 'HRM101', 'hrm_rec', None, [
        ('job description', 'a document that lists the duties of a position'),
        ('job specification', 'a document that lists the qualifications needed for a position'),
        ('internal recruitment', 'filling a position with an existing employee'),
        ('structured interview', 'an interview in which every candidate gets the same questions'),
        ('onboarding', 'the process of helping a new employee join the organisation'),
    ]),
    ('HRM-PAY', 'Payroll and Compensation', 'HRM101', 'hrm_pay', None, [
        ('gross salary', 'the pay before taxes and deductions'),
        ('net salary', 'the pay after taxes and deductions'),
        ('overtime', 'work done beyond the normal working hours'),
        ('bonus', 'an extra payment for good performance'),
        ('fringe benefit', 'a non-wage benefit such as meal cards or health insurance'),
    ]),
    ('GRD-CL', 'Colour Theory', 'GRD101', None, 'PHO101', [
        ('complementary colours', 'colours opposite each other on the colour wheel'),
        ('hue', 'the name of a colour such as red or blue'),
        ('saturation', 'the intensity or purity of a colour'),
        ('CMYK', 'the colour model used for printing with four inks'),
        ('RGB', 'the colour model used for screens with red, green and blue light'),
    ]),
    ('GRD-TY', 'Typography', 'GRD101', 'grd_ty', None, [
        ('serif', 'a small stroke at the end of the main strokes of a letter'),
        ('kerning', 'adjusting the space between two specific letters'),
        ('leading', 'the vertical space between lines of text'),
        ('typeface', 'a family of fonts that share one design'),
        ('hierarchy', 'the visual order that shows which text is most important'),
    ]),
    ('PHO-EX', 'Exposure', 'PHO101', 'pho_ex', None, [
        ('aperture', 'the opening of the lens that controls how much light enters'),
        ('shutter speed', 'the length of time the sensor is exposed to light'),
        ('ISO', 'the sensitivity of the sensor to light'),
        ('depth of field', 'the range of distance that appears sharp in a photo'),
        ('exposure triangle', 'the relation between aperture, shutter speed and ISO'),
    ]),
    ('PHO-CMP', 'Composition', 'PHO101', 'pho_cmp', None, [
        ('rule of thirds', 'placing the subject along lines that divide the frame into thirds'),
        ('leading lines', 'lines in the scene that guide the eye to the subject'),
        ('negative space', 'empty space around the subject'),
        ('framing', 'using objects in the scene to surround the subject'),
        ('aspect ratio', 'the ratio of the width to the height of the image'),
    ]),
    ('UXD-RS', 'User Research', 'UXD101', 'uxd_rs', None, [
        ('persona', 'a fictional user profile based on research data'),
        ('user interview', 'a one-to-one conversation to learn about user needs'),
        ('survey', 'a set of written questions answered by many users'),
        ('journey map', 'a diagram of the steps a user goes through to reach a goal'),
        ('affinity diagram', 'a method for grouping research notes into themes'),
    ]),
    ('UXD-US', 'Usability Testing', 'UXD101', 'uxd_us', None, [
        ('task success rate', 'the share of participants who complete a task'),
        ('think-aloud protocol', 'asking participants to say what they think while they use the product'),
        ('SUS', 'a ten-item questionnaire that measures perceived usability'),
        ('A/B test', 'comparing two versions to see which performs better'),
        ('heuristic evaluation', 'an expert review of an interface against usability principles'),
    ]),
    # topics prepared for 2027 courses: questions exist, but no 2026 exam uses them
    ('ACC-TAX', 'Turkish Tax Basics', 'ACC101', None, None, [
        ('VAT', 'a tax added to the price of most goods and services'),
        ('withholding tax', 'a tax deducted at the source of a payment'),
        ('tax return', 'a form on which a taxpayer declares income'),
        ('taxable income', 'the income on which tax is calculated'),
        ('e-invoice', 'an invoice issued and stored electronically'),
    ]),
    ('WEB-API', 'REST APIs', 'WEB101', None, None, [
        ('endpoint', 'a URL at which an API can be reached'),
        ('HTTP GET', 'a request method that reads a resource'),
        ('status code 404', 'a response meaning that the resource was not found'),
        ('JSON', 'a text format for structured data'),
        ('API key', 'a secret value that identifies the calling application'),
    ]),
    ('ENG-NEG', 'Negotiation Language', 'ENG101', None, None, [
        ('concession', 'something given up to reach an agreement'),
        ('counter-offer', 'a new offer made in reply to an offer'),
        ('deadlock', 'a situation in which neither side will move'),
        ('win-win', 'an outcome that benefits both sides'),
        ('bottom line', 'the least favourable terms a side will accept'),
    ]),
]
EXTRA_TOPICS = {'ACC-TAX', 'WEB-API', 'ENG-NEG'}

APPEAL_REASONS_OPEN = [
    'I explained both terms and gave an example, but only part of the answer was counted.',
    'My second paragraph answers the comparison; please read it again.',
    'The example I gave matches the one in the lecture notes.',
    'I think the marker missed the last part of my answer.',
    'My answer covers all points of the model answer in different words.',
    'Please check the grading of the example part.',
]
APPEAL_REASONS_NUMERIC = [
    'My result differs only because of rounding in an intermediate step.',
    'I used the method shown in class; the final value is very close to the key.',
    'Please consider partial credit for the correct method.',
]
