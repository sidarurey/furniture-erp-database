"""Master data for the Çınar Furniture Works seed (scenario S1).

All names, companies, tax numbers and phone numbers are fictional.
Prices are realistic 2026 Turkish lira (TRY) values.
"""

# ---------------------------------------------------------------- departments
DEPARTMENTS = [  # code, name
    ("MGT", "Management"),
    ("SLS", "Sales"),
    ("WHS", "Warehouse"),
    ("PRD", "Production"),
    ("PUR", "Purchasing"),
    ("FIN", "Finance"),
    ("HR", "Human Resources"),
]

# ------------------------------------------------------------------ employees
# employee_no, first, last, dept, job title, hire date, monthly gross salary, manager employee_no
EMPLOYEES = [
    ("E-001", "Hüseyin", "Çınar", "MGT", "General Manager", "2008-03-01", 245000, None),
    ("E-002", "Elif", "Yıldız", "SLS", "Sales Manager", "2012-05-14", 152000, "E-001"),
    ("E-003", "Mert", "Kaya", "SLS", "Sales Representative", "2016-09-01", 74000, "E-002"),
    ("E-004", "Zeynep", "Arslan", "SLS", "Sales Representative", "2018-02-12", 71000, "E-002"),
    ("E-005", "Burak", "Şahin", "SLS", "Sales Representative", "2019-06-03", 68000, "E-002"),
    ("E-006", "Selin", "Doğan", "SLS", "Sales Representative", "2020-10-19", 66000, "E-002"),
    ("E-007", "Can", "Öztürk", "SLS", "Sales Representative", "2021-04-05", 63500, "E-002"),
    ("E-008", "Deniz", "Aydın", "SLS", "Sales Representative", "2023-01-09", 58000, "E-002"),
    ("E-009", "Gökhan", "Polat", "WHS", "Warehouse Manager", "2011-08-22", 118000, "E-001"),
    ("E-010", "Emre", "Kurt", "WHS", "Warehouse Clerk (Istanbul)", "2017-03-13", 52000, "E-009"),
    ("E-011", "Hakan", "Koç", "WHS", "Warehouse Clerk (Istanbul)", "2022-07-04", 47500, "E-009"),
    ("E-012", "Murat", "Erdem", "WHS", "Warehouse Clerk (Ankara)", "2019-11-18", 49500, "E-009"),
    ("E-013", "Ayşe", "Güneş", "WHS", "Warehouse Clerk (Izmir)", "2020-02-24", 49000, "E-009"),
    ("E-014", "Oğuz", "Bulut", "PRD", "Production Manager", "2010-01-11", 136000, "E-001"),
    ("E-015", "Serkan", "Yalçın", "PRD", "Production Planner", "2015-05-25", 78000, "E-014"),
    ("E-016", "Pınar", "Aksoy", "PRD", "Production Planner", "2021-09-13", 64000, "E-014"),
    ("E-017", "Kemal", "Taş", "PRD", "Workshop Supervisor", "2013-04-08", 72000, "E-014"),
    ("E-018", "Tuba", "Çelik", "PUR", "Purchasing Manager", "2014-06-30", 121000, "E-001"),
    ("E-019", "Seda", "Kılıç", "PUR", "Purchasing Officer", "2018-10-01", 67000, "E-018"),
    ("E-020", "Volkan", "Özdemir", "PUR", "Purchasing Officer", "2022-03-21", 59000, "E-018"),
    ("E-021", "Nihan", "Yurt", "FIN", "Finance Manager", "2012-11-05", 142000, "E-001"),
    ("E-022", "Barış", "Ateş", "FIN", "Accountant", "2016-01-18", 76000, "E-021"),
    ("E-023", "Ece", "Karaca", "FIN", "Accountant", "2020-08-10", 65000, "E-021"),
    ("E-024", "Onur", "Sezer", "FIN", "Accounts Receivable Specialist", "2023-05-02", 57000, "E-021"),
    ("E-025", "Gamze", "Uçar", "HR", "HR Manager", "2015-02-16", 118000, "E-001"),
    ("E-026", "Tolga", "Kaplan", "HR", "HR Officer", "2021-11-22", 60000, "E-025"),
    ("E-027", "İrem", "Demirci", "HR", "HR Officer", "2024-04-15", 54000, "E-025"),
    ("E-028", "Cem", "Avcı", "MGT", "ERP Administrator", "2019-09-09", 98000, "E-001"),
    ("E-029", "Melis", "Tekin", "PRD", "Quality Control Specialist", "2022-12-05", 61000, "E-014"),
    ("E-030", "Yusuf", "Oral", "WHS", "Forklift Operator", "2024-09-02", 44000, "E-009"),
]
SALES_REPS = ["E-003", "E-004", "E-005", "E-006", "E-007", "E-008"]
PLANNERS = ["E-015", "E-016"]
BUYERS = ["E-019", "E-020"]
WAREHOUSE_CLERKS = {"IST": ["E-010", "E-011"], "ANK": ["E-012"], "IZM": ["E-013"]}

# ----------------------------------------------------------------- warehouses
WAREHOUSES = [  # code, name, city, address
    ("IST", "Istanbul Tuzla Factory Warehouse", "Istanbul", "Tuzla Organize Sanayi Bölgesi 12. Cad. No:8, Tuzla"),
    ("ANK", "Ankara Ostim Distribution Warehouse", "Ankara", "Ostim OSB 1203. Sok. No:21, Yenimahalle"),
    ("IZM", "Izmir Kemalpaşa Distribution Warehouse", "Izmir", "Kemalpaşa OSB Ansızca Mah. No:44, Kemalpaşa"),
]

# ------------------------------------------------------------------ materials
# code, name, unit, material_type, reference price (TRY per unit), IST reorder point
MATERIALS = [
    ("M-001", "Oak lumber 27 mm, kiln-dried", "m3", "WOOD", 38500, 3.0),
    ("M-002", "Beech lumber 27 mm, kiln-dried", "m3", "WOOD", 24500, 2.5),
    ("M-003", "Walnut lumber 27 mm, kiln-dried", "m3", "WOOD", 68000, 1.5),
    ("M-004", "Ash lumber 27 mm, kiln-dried", "m3", "WOOD", 31000, 0.5),
    ("M-005", "Scots pine lumber 45 mm", "m3", "WOOD", 12500, 2.0),
    ("M-006", "Iroko lumber 27 mm", "m3", "WOOD", 52000, 0.3),
    ("M-007", "MDF board 18 mm", "m2", "BOARD", 210, 150),
    ("M-008", "MDF board 8 mm", "m2", "BOARD", 125, 80),
    ("M-009", "Melamine chipboard 18 mm white", "m2", "BOARD", 165, 220),
    ("M-010", "Melamine chipboard 18 mm oak decor", "m2", "BOARD", 180, 300),
    ("M-011", "Birch plywood 18 mm", "m2", "BOARD", 720, 120),
    ("M-012", "Birch plywood 12 mm", "m2", "BOARD", 540, 40),
    ("M-013", "HDF back panel 3 mm", "m2", "BOARD", 68, 150),
    ("M-014", "Oak-veneered MDF 18 mm", "m2", "BOARD", 480, 160),
    ("M-015", "Oak veneer 0.6 mm", "m2", "VENEER", 95, 30),
    ("M-016", "Walnut veneer 0.6 mm", "m2", "VENEER", 160, 10),
    ("M-017", "Edge banding oak 22 mm", "m", "VENEER", 9.5, 900),
    ("M-018", "Edge banding white 22 mm", "m", "VENEER", 4.2, 700),
    ("M-019", "Wood screw 4x40", "pcs", "HARDWARE", 0.9, 3000),
    ("M-020", "Wood screw 4x16", "pcs", "HARDWARE", 0.45, 2000),
    ("M-021", "Confirmat screw 7x50", "pcs", "HARDWARE", 1.6, 4000),
    ("M-022", "Beech dowel 8x35", "pcs", "HARDWARE", 0.35, 4000),
    ("M-023", "Cam lock connector", "pcs", "HARDWARE", 3.8, 1500),
    ("M-024", "Concealed hinge 35 mm soft-close", "pcs", "HARDWARE", 48, 300),
    ("M-025", "Drawer slide 450 mm full-extension", "set", "HARDWARE", 185, 120),
    ("M-026", "Cabinet handle 128 mm brushed steel", "pcs", "HARDWARE", 62, 300),
    ("M-027", "Shelf support pin", "pcs", "HARDWARE", 0.6, 2000),
    ("M-028", "Adjustable levelling foot", "pcs", "HARDWARE", 14, 400),
    ("M-029", "Steel desk frame 160x80", "pcs", "HARDWARE", 2400, 15),
    ("M-030", "Bed slat frame 160x200", "set", "HARDWARE", 1850, 20),
    ("M-031", "Sofa spring set", "set", "HARDWARE", 950, 40),
    ("M-032", "Felt glide pad", "pcs", "HARDWARE", 2.5, 1500),
    ("M-033", "Steel corner brace", "pcs", "HARDWARE", 6.5, 600),
    ("M-034", "Wardrobe rail 1 m", "pcs", "HARDWARE", 95, 60),
    ("M-035", "Gas lift kit for bed base", "set", "HARDWARE", 1250, 15),
    ("M-036", "Upholstery fabric, grey woven", "m", "FABRIC", 340, 250),
    ("M-037", "Upholstery velvet, navy", "m", "FABRIC", 520, 80),
    ("M-038", "Leatherette, black", "m", "FABRIC", 410, 120),
    ("M-039", "Non-woven lining", "m", "FABRIC", 38, 150),
    ("M-040", "PU foam sheet 5 cm, 30 DNS", "m2", "FOAM", 260, 100),
    ("M-041", "PU foam sheet 10 cm, 32 DNS", "m2", "FOAM", 540, 120),
    ("M-042", "Polyester wadding 200 g", "m2", "FOAM", 45, 250),
    ("M-043", "Memory foam 4 cm", "m2", "FOAM", 690, 50),
    ("M-044", "Polyurethane varnish, matte", "l", "FINISH", 290, 120),
    ("M-045", "Water-based lacquer, white", "l", "FINISH", 340, 60),
    ("M-046", "Wood stain, walnut", "l", "FINISH", 260, 20),
    ("M-047", "Wood stain, natural oak", "l", "FINISH", 240, 15),
    ("M-048", "PVA wood glue D3", "kg", "FINISH", 95, 80),
    ("M-049", "Contact adhesive", "kg", "FINISH", 160, 60),
    ("M-050", "Sanding sheet P180", "pcs", "FINISH", 8, 800),
    ("M-051", "Hardwax oil", "l", "FINISH", 720, 25),
    ("M-052", "Cellulose thinner", "l", "FINISH", 85, 20),
    ("M-053", "Carton box, chair size", "pcs", "PACKAGING", 55, 400),
    ("M-054", "Carton box, flat-pack large", "pcs", "PACKAGING", 95, 300),
    ("M-055", "Stretch film 50 cm", "kg", "PACKAGING", 75, 40),
    ("M-056", "Bubble wrap 1 m wide", "m", "PACKAGING", 12, 300),
    ("M-057", "Cardboard corner protector", "pcs", "PACKAGING", 3, 500),
    ("M-058", "Assembly instruction booklet", "pcs", "PACKAGING", 4.5, 400),
    ("M-059", "Hardware bag kit", "pcs", "PACKAGING", 2, 600),
    ("M-060", "Foam corner block", "pcs", "PACKAGING", 6, 300),
]

# ------------------------------------------------------------------- products
# code, name, category, list price (current, after the 1 July 2026 price change)
PRODUCTS = [
    ("P-CH-001", "Oak Dining Chair", "CHAIR", 4250),
    ("P-CH-002", "Beech Café Chair", "CHAIR", 2650),
    ("P-CH-003", "Upholstered Dining Chair, Grey", "CHAIR", 3900),
    ("P-CH-004", "Walnut Lounge Armchair", "CHAIR", 13900),
    ("P-CH-005", "Stackable Banquet Chair", "CHAIR", 1950),
    ("P-CH-006", "Oak Bar Stool", "CHAIR", 3450),
    ("P-CH-007", "Office Visitor Chair", "CHAIR", 2450),
    ("P-TB-001", "Oak Dining Table 180x90", "TABLE", 24500),
    ("P-TB-002", "Walnut Dining Table 200x100", "TABLE", 39900),
    ("P-TB-003", "Café Table 70x70", "TABLE", 3200),
    ("P-TB-004", "Round Banquet Table Ø160", "TABLE", 9900),
    ("P-TB-005", "Oak Coffee Table", "TABLE", 7800),
    ("P-TB-006", "Office Desk 160x80", "TABLE", 8400),
    ("P-CB-001", "Two-Door Wardrobe", "CABINET", 8900),
    ("P-CB-002", "Three-Door Wardrobe", "CABINET", 12900),
    ("P-CB-003", "Chest of Four Drawers", "CABINET", 12400),
    ("P-CB-004", "Oak TV Unit 180", "CABINET", 9900),
    ("P-CB-005", "Kitchen Base Cabinet 80", "CABINET", 3200),
    ("P-SH-001", "Bookshelf, Five Tiers", "SHELF", 3400),
    ("P-SH-002", "Oak Wall Shelf 120", "SHELF", 1850),
    ("P-BD-001", "Oak Double Bed 160x200", "BED", 27900),
    ("P-BD-002", "Upholstered Storage Bed 160x200", "BED", 22900),
    ("P-SF-001", "Three-Seat Sofa, Grey", "SOFA", 42000),
    ("P-SF-002", "Velvet Armchair, Navy", "SOFA", 16500),
]

# Products whose list price was raised on 1 July 2026 (old price = new / factor)
PRICE_CHANGE_DATE = "2026-07-01 09:00:00+03"
PRICE_CHANGES = {  # code -> old list price
    "P-CH-001": 3950, "P-CH-003": 3600, "P-TB-001": 22900, "P-TB-002": 37500,
    "P-CB-001": 8300, "P-CB-002": 11900, "P-BD-001": 25900, "P-SF-001": 38900,
    "P-SF-002": 15400, "P-TB-006": 7900,
}

# ------------------------------------------------------- bill of materials
# product -> [(material, net quantity per unit)]; waste rate comes from WASTE by type
BOM = {
    "P-CH-001": [("M-001", 0.035), ("M-022", 8), ("M-019", 6), ("M-048", 0.05), ("M-044", 0.15), ("M-050", 2), ("M-032", 4), ("M-053", 1)],
    "P-CH-002": [("M-002", 0.028), ("M-022", 8), ("M-019", 4), ("M-048", 0.04), ("M-045", 0.12), ("M-032", 4), ("M-053", 1)],
    "P-CH-003": [("M-002", 0.03), ("M-040", 0.25), ("M-036", 0.6), ("M-042", 0.3), ("M-019", 8), ("M-048", 0.05), ("M-046", 0.1), ("M-053", 1)],
    "P-CH-004": [("M-003", 0.05), ("M-041", 0.4), ("M-037", 1.2), ("M-042", 0.5), ("M-031", 1), ("M-019", 12), ("M-051", 0.15), ("M-053", 1)],
    "P-CH-005": [("M-002", 0.018), ("M-038", 0.4), ("M-040", 0.2), ("M-020", 8), ("M-045", 0.08), ("M-032", 4), ("M-053", 1)],
    "P-CH-006": [("M-001", 0.03), ("M-022", 6), ("M-019", 4), ("M-048", 0.04), ("M-051", 0.1), ("M-032", 4), ("M-053", 1)],
    "P-CH-007": [("M-011", 0.3), ("M-038", 0.7), ("M-040", 0.3), ("M-019", 10), ("M-033", 4), ("M-032", 4), ("M-053", 1)],
    "P-TB-001": [("M-001", 0.22), ("M-022", 16), ("M-021", 8), ("M-048", 0.2), ("M-044", 0.6), ("M-050", 6), ("M-028", 4), ("M-054", 1), ("M-058", 1), ("M-059", 1), ("M-060", 4)],
    "P-TB-002": [("M-003", 0.26), ("M-022", 16), ("M-021", 8), ("M-048", 0.25), ("M-051", 0.5), ("M-050", 6), ("M-028", 4), ("M-054", 1), ("M-058", 1), ("M-059", 1), ("M-060", 4)],
    "P-TB-003": [("M-014", 0.55), ("M-005", 0.02), ("M-017", 3), ("M-021", 4), ("M-044", 0.15), ("M-054", 1), ("M-059", 1)],
    "P-TB-004": [("M-011", 2.1), ("M-005", 0.04), ("M-021", 8), ("M-033", 8), ("M-045", 0.4), ("M-054", 1)],
    "P-TB-005": [("M-001", 0.06), ("M-014", 0.6), ("M-022", 8), ("M-048", 0.08), ("M-044", 0.25), ("M-047", 0.1), ("M-054", 1), ("M-059", 1)],
    "P-TB-006": [("M-009", 1.6), ("M-018", 6), ("M-029", 1), ("M-021", 8), ("M-023", 6), ("M-054", 1), ("M-058", 1), ("M-059", 1)],
    "P-CB-001": [("M-010", 5.2), ("M-013", 1.9), ("M-017", 18), ("M-024", 4), ("M-026", 2), ("M-034", 1), ("M-021", 16), ("M-023", 12), ("M-027", 8), ("M-054", 2), ("M-055", 0.2), ("M-058", 1), ("M-059", 1)],
    "P-CB-002": [("M-010", 7.4), ("M-013", 2.8), ("M-017", 26), ("M-024", 6), ("M-026", 3), ("M-034", 2), ("M-021", 22), ("M-023", 16), ("M-027", 12), ("M-054", 3), ("M-055", 0.3), ("M-058", 1), ("M-059", 1)],
    "P-CB-003": [("M-014", 2.6), ("M-008", 1.2), ("M-012", 0.5), ("M-013", 0.8), ("M-025", 4), ("M-026", 4), ("M-021", 12), ("M-023", 8), ("M-044", 0.3), ("M-054", 1), ("M-059", 1)],
    "P-CB-004": [("M-014", 3.1), ("M-015", 0.4), ("M-013", 0.9), ("M-024", 2), ("M-025", 2), ("M-026", 4), ("M-021", 14), ("M-028", 4), ("M-044", 0.35), ("M-052", 0.05), ("M-054", 2), ("M-059", 1)],
    "P-CB-005": [("M-009", 2.2), ("M-018", 9), ("M-024", 2), ("M-026", 2), ("M-028", 4), ("M-021", 10), ("M-027", 4), ("M-054", 1)],
    "P-SH-001": [("M-009", 3.4), ("M-013", 1.6), ("M-018", 14), ("M-021", 10), ("M-027", 16), ("M-054", 1), ("M-059", 1)],
    "P-SH-002": [("M-001", 0.012), ("M-020", 4), ("M-033", 2), ("M-051", 0.05), ("M-054", 1)],
    "P-BD-001": [("M-001", 0.18), ("M-030", 1), ("M-021", 12), ("M-022", 12), ("M-048", 0.15), ("M-044", 0.5), ("M-054", 2), ("M-058", 1), ("M-059", 1)],
    "P-BD-002": [("M-007", 3.2), ("M-030", 1), ("M-035", 1), ("M-041", 0.8), ("M-036", 4.5), ("M-042", 2), ("M-049", 0.4), ("M-021", 16), ("M-054", 2), ("M-059", 1)],
    "P-SF-001": [("M-005", 0.09), ("M-011", 1.4), ("M-031", 3), ("M-041", 2.2), ("M-043", 1.1), ("M-036", 9), ("M-039", 3), ("M-042", 4), ("M-049", 0.8), ("M-028", 6), ("M-055", 0.2), ("M-056", 8), ("M-057", 8)],
    "P-SF-002": [("M-005", 0.04), ("M-011", 0.6), ("M-031", 1), ("M-041", 0.8), ("M-037", 3.5), ("M-039", 1.2), ("M-042", 1.5), ("M-049", 0.3), ("M-028", 4), ("M-056", 4), ("M-057", 4)],
}
WASTE = {"WOOD": 0.12, "BOARD": 0.08, "VENEER": 0.06, "FABRIC": 0.10, "FOAM": 0.07,
         "FINISH": 0.05, "HARDWARE": 0.02, "PACKAGING": 0.0}

# ------------------------------------------------------------------ suppliers
# supplier_no, name, city, material types offered
SUPPLIERS = [
    ("S-001", "Kaya Kereste Sanayi A.Ş.", "Bursa", ["WOOD"]),
    ("S-002", "Anadolu Orman Ürünleri Ltd. Şti.", "Düzce", ["WOOD", "BOARD"]),
    ("S-003", "Ege Levha Sanayi A.Ş.", "Izmir", ["BOARD", "VENEER"]),
    ("S-004", "Marmara Panel ve Kaplama Ltd. Şti.", "Kocaeli", ["BOARD", "VENEER"]),
    ("S-005", "Bağlantı Metal Hırdavat A.Ş.", "Istanbul", ["HARDWARE"]),
    ("S-006", "Yıldız Menteşe ve Ray Sanayi Ltd. Şti.", "Kayseri", ["HARDWARE"]),
    ("S-007", "Demirtaş Metal Konstrüksiyon A.Ş.", "Ankara", ["HARDWARE"]),
    ("S-008", "Kumaşevi Tekstil Ltd. Şti.", "Bursa", ["FABRIC"]),
    ("S-009", "Elit Döşemelik Kumaş A.Ş.", "Istanbul", ["FABRIC", "FOAM"]),
    ("S-010", "Konfor Sünger Sanayi A.Ş.", "Kayseri", ["FOAM"]),
    ("S-011", "Parlak Boya ve Vernik A.Ş.", "Kocaeli", ["FINISH"]),
    ("S-012", "Ambalajcım Karton Ltd. Şti.", "Manisa", ["PACKAGING"]),
    ("S-013", "Akdeniz Ahşap Ticaret Ltd. Şti.", "Antalya", ["WOOD"]),
    ("S-014", "Tutkal Kimya Sanayi A.Ş.", "Adana", ["FINISH", "PACKAGING"]),
    ("S-015", "Mobilya Market Toptan Malzeme A.Ş.", "Istanbul", []),   # wholesaler, see WHOLESALER_PRODUCTS
]
# The wholesaler S-015 sells every material of these simple products (a few
# percent dearer, short lead time, never preferred) — query 14 (relational division).
WHOLESALER = "S-015"
WHOLESALER_PRODUCTS = ["P-CH-002", "P-TB-003", "P-SH-001"]
# Typical lead times per supplier (days)
LEAD_TIME = {"S-001": 10, "S-002": 12, "S-003": 7, "S-004": 6, "S-005": 3, "S-006": 9,
             "S-007": 14, "S-008": 8, "S-009": 5, "S-010": 9, "S-011": 4, "S-012": 5,
             "S-013": 18, "S-014": 11, "S-015": 2}

# ------------------------------------------------------------------ customers
# Cities with population weights for individual customers. Istanbul/Ankara/Izmir
# have warehouses, the others do not (query 15).
CUSTOMER_CITIES = ["Istanbul", "Ankara", "Izmir", "Bursa", "Antalya", "Eskişehir", "Konya",
                   "Kayseri", "Trabzon", "Gaziantep", "Muğla", "Samsun"]
# City -> sales representative (regional responsibility)
REP_BY_CITY = {
    "Istanbul": ["E-003", "E-004"], "Bursa": ["E-004"], "Trabzon": ["E-004"], "Samsun": ["E-004"],
    "Ankara": ["E-005"], "Eskişehir": ["E-005"], "Konya": ["E-005"], "Kayseri": ["E-005"],
    "Izmir": ["E-006"], "Muğla": ["E-006"], "Antalya": ["E-007"], "Gaziantep": ["E-007"],
}
# Nearest warehouse for a customer's city (sales orders ship from it)
WAREHOUSE_BY_CITY = {
    "Istanbul": "IST", "Bursa": "IST", "Trabzon": "ANK", "Samsun": "ANK", "Ankara": "ANK",
    "Eskişehir": "ANK", "Konya": "ANK", "Kayseri": "ANK", "Gaziantep": "ANK",
    "Izmir": "IZM", "Muğla": "IZM", "Antalya": "IZM",
}

# Business customers: name, city, district/address, credit limit (TRY), payment terms
COMPANIES = [
    ("Kadıköy Kahve Evi Ltd. Şti.", "Istanbul", "Caferağa Mah. Moda Cad. No:112, Kadıköy", 250000, 30),
    ("Boğaziçi Otelcilik A.Ş.", "Istanbul", "Bebek Mah. Cevdetpaşa Cad. No:45, Beşiktaş", 1500000, 45),
    ("Nişantaşı Ofis Çözümleri Ltd. Şti.", "Istanbul", "Teşvikiye Mah. Vali Konağı Cad. No:30, Şişli", 600000, 30),
    ("Anadolu Yakası Ev Mobilyaları A.Ş.", "Istanbul", "Atatürk Mah. Ertuğrul Gazi Sok. No:7, Ataşehir", 900000, 60),
    ("Beyoğlu Restoran İşletmeleri Ltd. Şti.", "Istanbul", "Asmalımescit Mah. Meşrutiyet Cad. No:66, Beyoğlu", 300000, 30),
    ("Maslak Plaza Yönetim A.Ş.", "Istanbul", "Maslak Mah. Büyükdere Cad. No:255, Sarıyer", 800000, 45),
    ("Florya Butik Otel Ltd. Şti.", "Istanbul", "Şenlikköy Mah. Florya Cad. No:19, Bakırköy", 400000, 30),
    ("Çankaya Kafe Zinciri A.Ş.", "Ankara", "Kızılay Mah. Tunalı Hilmi Cad. No:88, Çankaya", 450000, 30),
    ("Başkent Kamu Tedarik Ltd. Şti.", "Ankara", "Söğütözü Mah. 2176. Cad. No:10, Çankaya", 1200000, 60),
    ("Ostim Ofis Mobilyaları Ltd. Şti.", "Ankara", "Ostim OSB 1144. Sok. No:3, Yenimahalle", 500000, 45),
    ("Kızılay Öğrenci Yurtları A.Ş.", "Ankara", "Meşrutiyet Mah. Ziya Gökalp Cad. No:40, Çankaya", 700000, 45),
    ("Ege Palas Otel A.Ş.", "Izmir", "Alsancak Mah. Kıbrıs Şehitleri Cad. No:150, Konak", 1100000, 45),
    ("Karşıyaka Ev Dekorasyon Ltd. Şti.", "Izmir", "Bostanlı Mah. Cemal Gürsel Cad. No:520, Karşıyaka", 350000, 30),
    ("Bornova Üniversite Kafeteryaları Ltd. Şti.", "Izmir", "Kazımdirik Mah. 372. Sok. No:12, Bornova", 300000, 30),
    ("Kordon Restoran Grubu A.Ş.", "Izmir", "Pasaport Mah. Atatürk Cad. No:210, Konak", 500000, 30),
    ("Nilüfer Mobilya Mağazaları A.Ş.", "Bursa", "Özlüce Mah. Ahmet Taner Kışlalı Cad. No:5, Nilüfer", 800000, 60),
    ("Uludağ Dağ Evleri Ltd. Şti.", "Bursa", "Uludağ Mah. Oteller Bölgesi No:4, Osmangazi", 350000, 30),
    ("Lara Tatil Köyü İşletmeleri A.Ş.", "Antalya", "Kemerağzı Mah. Lara Cad. No:300, Aksu", 1400000, 60),
    ("Konyaaltı Kafe ve Restoran Ltd. Şti.", "Antalya", "Liman Mah. Akdeniz Bulvarı No:76, Konyaaltı", 300000, 30),
    ("Kaleiçi Butik Pansiyon Ltd. Şti.", "Antalya", "Barbaros Mah. Hesapçı Sok. No:15, Muratpaşa", 200000, 30),
    ("Odunpazarı Sanat Kafe Ltd. Şti.", "Eskişehir", "Paşa Mah. Atatürk Bulvarı No:21, Odunpazarı", 150000, 30),
    ("Eskişehir Ofis Tasarım A.Ş.", "Eskişehir", "Hoşnudiye Mah. İsmet İnönü Cad. No:62, Tepebaşı", 400000, 45),
    ("Selçuklu Konak Otel A.Ş.", "Konya", "Feritpaşa Mah. Kerkük Cad. No:9, Selçuklu", 600000, 45),
    ("Meram Ev Mobilyası Ltd. Şti.", "Konya", "Yaka Mah. Yeni Meram Cad. No:140, Meram", 350000, 30),
    ("Erciyes Kayak Oteli A.Ş.", "Kayseri", "Hisarcık Mah. Erciyes Kayak Merkezi No:1, Talas", 700000, 45),
    ("Kayseri Toptan Mobilya Ltd. Şti.", "Kayseri", "Organize Sanayi 7. Cad. No:33, Melikgazi", 500000, 60),
    ("Karadeniz Otel ve Turizm A.Ş.", "Trabzon", "Kemerkaya Mah. Atatürk Alanı No:14, Ortahisar", 600000, 45),
    ("Gaziantep Pastane Zinciri Ltd. Şti.", "Gaziantep", "İncilipınar Mah. Gazi Muhtar Paşa Bulvarı No:18, Şehitkamil", 350000, 30),
    ("Bodrum Marina Butik Otel A.Ş.", "Muğla", "Neyzen Tevfik Cad. No:80, Bodrum", 900000, 45),
    ("Fethiye Yat Kulübü Ltd. Şti.", "Muğla", "Karagözler Mah. Fevzi Çakmak Cad. No:11, Fethiye", 300000, 30),
    ("Samsun Liman Ofisleri A.Ş.", "Samsun", "Liman Mah. Cumhuriyet Cad. No:2, İlkadım", 400000, 45),
    ("Atakum Sahil Kafe Ltd. Şti.", "Samsun", "Atakent Mah. Atatürk Bulvarı No:301, Atakum", 150000, 30),
    ("Moda Sahnesi Kültür A.Ş.", "Istanbul", "Moda Mah. Halit Ziya Sok. No:8, Kadıköy", 200000, 30),
    ("Etimesgut Okul Donanım Ltd. Şti.", "Ankara", "Piyade Mah. Ahmet Yesevi Cad. No:6, Etimesgut", 550000, 60),
    ("Alaçatı Taş Evler Pansiyon Ltd. Şti.", "Izmir", "Alaçatı Mah. Kemalpaşa Cad. No:58, Çeşme", 250000, 30),
    # new customers in December 2026 without any orders yet (query 3)
    ("Mudanya Sahil Restoran Ltd. Şti.", "Bursa", "Halitpaşa Mah. İskele Cad. No:3, Mudanya", 150000, 30),
    ("Kapadokya Mağara Otel A.Ş.", "Kayseri", "Develi Yolu No:7, Talas", 300000, 45),
]
NEW_COMPANIES_WITHOUT_ORDERS = 2   # the last N companies above

FIRST_NAMES = ["Ahmet", "Mehmet", "Mustafa", "Ali", "Hasan", "İbrahim", "Osman", "Yusuf", "Ömer", "Murat",
               "Fatma", "Ayşe", "Emine", "Hatice", "Zeynep", "Elif", "Merve", "Büşra", "Esra", "Seda",
               "Kerem", "Arda", "Ebru", "Gizem", "Tuğba", "Serdar", "Levent", "Derya", "Cansu", "Okan"]
LAST_NAMES = ["Yılmaz", "Kaya", "Demir", "Şahin", "Çelik", "Yıldız", "Yıldırım", "Öztürk", "Aydın", "Özdemir",
              "Arslan", "Doğan", "Kılıç", "Aslan", "Çetin", "Kara", "Koç", "Kurt", "Özkan", "Şimşek",
              "Polat", "Erdoğan", "Tekin", "Aksoy", "Güler", "Karaca", "Uysal", "Bozkurt", "Korkmaz", "Ünal"]
DISTRICTS = {
    "Istanbul": ["Kadıköy", "Beşiktaş", "Üsküdar", "Bakırköy", "Ataşehir", "Maltepe", "Sarıyer"],
    "Ankara": ["Çankaya", "Keçiören", "Yenimahalle", "Etimesgut", "Gölbaşı"],
    "Izmir": ["Karşıyaka", "Bornova", "Buca", "Konak", "Urla"],
    "Bursa": ["Nilüfer", "Osmangazi", "Mudanya"],
    "Antalya": ["Muratpaşa", "Konyaaltı", "Lara"],
    "Eskişehir": ["Tepebaşı", "Odunpazarı"],
    "Konya": ["Selçuklu", "Meram"],
    "Kayseri": ["Melikgazi", "Talas"],
    "Trabzon": ["Ortahisar", "Akçaabat"],
    "Gaziantep": ["Şehitkamil", "Şahinbey"],
    "Muğla": ["Bodrum", "Fethiye", "Marmaris"],
    "Samsun": ["Atakum", "İlkadım"],
}
AREA_CODES = {"Istanbul": ["0212", "0216"], "Ankara": ["0312"], "Izmir": ["0232"], "Bursa": ["0224"],
              "Antalya": ["0242"], "Eskişehir": ["0222"], "Konya": ["0332"], "Kayseri": ["0352"],
              "Trabzon": ["0462"], "Gaziantep": ["0342"], "Muğla": ["0252"], "Samsun": ["0362"],
              "Düzce": ["0380"], "Kocaeli": ["0262"], "Manisa": ["0236"], "Adana": ["0322"]}
MOBILE_PREFIXES = ["0532", "0533", "0535", "0505", "0506", "0542", "0544", "0552", "0555"]
N_INDIVIDUALS = 30
