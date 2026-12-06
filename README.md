# Claims Denial Analytics

Synthea claims CSV → Python ETL + simulated denials → PostgreSQL star schema & SQL views → Retool dashboard, write-back & scheduled workflow

A hospital billing team loses money in two places: claims that insurers deny, and denied claims nobody follows up on in time. I built this project to answer three questions a revenue cycle team asks every week:

1. How much money is stuck, and where?
2. Why are claims being denied?
3. Which denied claims should we work on today?

The data is synthetic (Synthea), and the denials are simulated. Details are in [Data and assumptions](#data-and-assumptions).

**▶ [Watch the 4-minute walkthrough](LOOM_LINK)**: the dashboard, the work queue, a write-back and the daily email.

---

## What I found

| | |
|---|---|
| Initial denial rate | **11.28%** (289 of 2,562 decided claims) |
| Clean claim rate | **84.74%** |
| Appeal win rate | **66.67%** (92 of 138 decided appeals) |
| Outstanding A/R | **$429,293**, and **79%** of it is older than 90 days |

- **Late submission is the biggest driver.** Claims submitted late are denied at 26.7%, against 9.7% for on-time claims: about 2.75 times as often.
- **Three reasons cover most of the money.** CO-197 (missing prior authorization) alone is 44.7% of denied dollars, and the top three reasons are 83%.
- **Most of it was avoidable.** 78.1% of denied dollars come from reasons the front desk can prevent (authorization, missing information, filing time).
- **The bigger loss happens after the denial.** Of the 117 open denials that were never appealed, 101 ($167,497) are already past the 120-day appeal window. The money isn't lost because claims were denied; it's lost because no one appealed in time.
- Private payers deny more often than government payers (14.2% vs 10.8%).

Which suggests two fixes: submit on time and get authorization before the visit, and work the denial queue before appeal windows close. The Retool app and the daily email are built around the second one.

---

## Screenshots

**Overview**: headline KPIs, denial rate by payer, A/R aging and the monthly trend.

![Overview page](docs/images/overview.png)

**Work queue**: every open denial, sorted by amount, with search and filters.

![Work queue](docs/images/work-queue.png)

**Claim detail**: the selected claim, its lines and the appeal action.

![Claim detail](docs/images/claim-detail.png)

**Write-back**: "Mark as appealed" updates the database directly from the app.

![Write-back](docs/images/write-back.png)

**Root cause**: denial rate by segment, and denied dollars by reason split into preventable and not.

![Why claims get denied](docs/images/root-cause.png)

**Daily report**: a scheduled Retool Workflow emails the team every morning.

| Workflow | Email |
|---|---|
| ![Workflow](docs/images/workflow.png) | ![Daily email](docs/images/daily-email.png) |

---

## How it works

```mermaid
flowchart LR
    A[Synthea CSVs] --> B[Python ETL<br/>dimensions, facts,<br/>simulated denials]
    B --> C[(PostgreSQL<br/>Neon)]
    C --> D[SQL views]
    D --> E[Retool app<br/>Overview, Work queue]
    D --> F[Retool Workflow<br/>daily email]
    E -- Mark as appealed --> C
```

**ETL (Python, pandas).** `etl/run_etl.py` runs the whole pipeline in order: create the schema, seed the denial reasons, create the views, load the dimensions, build the facts from the claims ledger, simulate denials, validate, and load. Every run truncates and reloads, so running it twice gives the same result. A fixed seed (42) makes the simulation repeatable.

**Database (PostgreSQL on Neon).** A small star schema with claim-level and line-level fact tables. Constraints (foreign keys, `CHECK` on statuses and amounts) catch bad rows at load time instead of in a chart.

**SQL.** The analysis lives in `sql/analysis/` (CTEs, window functions, `FILTER`, rolling averages, top-N per group, a Pareto running total). The parts the dashboard needs became six views in `sql/05_views.sql`, so the logic is written once and both the app and the workflow read the same numbers.

**Retool app.** Two pages:

- *Overview*: 8 KPI cards and the trend charts.
- *Work queue*: search and filters, claim detail with claim lines, a write-back action, and the root-cause charts.

The write-back is a parameterised `UPDATE` that only runs on a button click, behind a confirmation, and its `WHERE` clause re-checks that the claim is still denied and unappealed. That way a double click or a stale screen can't change a claim twice.

**Retool Workflow.** Runs every morning at 8:30 (Asia/Dhaka). Three SQL blocks pull the KPIs, the top unappealed denials and the claims whose appeal window closes within 14 days. A JavaScript block builds an HTML email, and the Gmail API sends it. The subject line names the number of upcoming deadlines, so it stands out in the inbox.

### JavaScript in Retool

- Transformer that turns Postgres `NUMERIC` strings into numbers for the KPI cards
- Submit-delay calculation with moment.js
- Conditional styling: aging in orange past 90 days, status colors, button disabled states
- Event-handler script for the collapsible sidebar
- The workflow's email builder, which handles row- or column-shaped query results, builds email-safe HTML and encodes the message for the Gmail API

---

## Data model

```mermaid
erDiagram
    dim_patient ||--o{ fact_claims : "receives care"
    dim_provider ||--o{ fact_claims : "provides"
    dim_organization ||--o{ dim_provider : "employs"
    dim_payer ||--o{ fact_claims : "primary payer"
    dim_payer |o--o{ fact_claims : "secondary payer"
    dim_denial_reason |o--o{ fact_claims : "denied for"
    fact_claims ||--|{ fact_claim_lines : "has"

    dim_patient {
        text patient_id PK
        date birth_date
        text gender
        text city
        text state
    }
    dim_organization {
        text organization_id PK
        text org_name
        text city
        text state
    }
    dim_provider {
        text provider_id PK
        text organization_id FK
        text provider_name
        text speciality
    }
    dim_payer {
        text payer_id PK
        text payer_name
        text ownership
    }
    dim_denial_reason {
        text reason_code PK
        text description
        text category
        boolean is_preventable
    }
    fact_claims {
        text claim_id PK
        text patient_id FK
        text provider_id FK
        text payer_id FK
        text secondary_payer_id FK
        date service_date
        date submitted_date
        date adjudicated_date
        date paid_date
        numeric total_charge
        numeric expected_insurance
        numeric insurance_paid
        numeric patient_responsibility
        numeric outstanding_amount
        text claim_status
        text denial_reason_code FK
        text appeal_status
    }
    fact_claim_lines {
        text line_id PK
        text claim_id FK
        integer charge_id
        text procedure_code
        numeric charge_amount
        numeric insurance_paid
        numeric patient_paid
    }
```

- **Grain:** one row per claim in `fact_claims`, one row per charge line in `fact_claim_lines` (unique on `claim_id, charge_id`).
- **Status rules live in the database:** `claim_status` is one of `PAID`, `PARTIALLY_PAID`, `DENIED`, `PENDING`; `appeal_status` is one of `NONE`, `APPEALED`, `OVERTURNED`, `UPHELD`; ownership is `GOVERNMENT`, `PRIVATE` or `NO_INSURANCE`.
- **Money:** every amount is `NUMERIC(12,2)` with a `CHECK (>= 0)`, never a float.
- `dim_denial_reason` is seeded from eight CARC codes in `sql/02_seed_denial_reasons.sql`; the other dimensions come from the Synthea files.

---

## Data and assumptions

**Source.** [Synthea sample data](https://github.com/synthetichealth/synthea-sample-data), CSV version. I used `claims.csv` and `claims_transactions.csv` plus the patient, payer, provider and organization files, and kept claims with service dates from January 2024: 3,293 claims and 12,255 claim lines.

**What is real and what is simulated.** Charges, payments, payers and procedures come from Synthea. Synthea doesn't produce denials, so `etl/simulate.py` adds them with simple rules:

- Base denial rate per payer type
- Higher chance for late submissions (31–60 days after the visit instead of 1–7) and for high charges
- A small share of partial payments
- About 60% of denials get appealed, and appeals are decided after 45 days
- Denial reasons drawn from eight real CARC codes with fixed weights

So the *size* of the findings reflects my rules, not a real hospital. The SQL, the pipeline and the app would work the same on real data.

**Other assumptions**

- "Today" is the latest service date in the data (19 Nov 2026), not the real date, so the reports don't go stale.
- The appeal window is 120 days for every payer. Real limits vary by payer.
- Days in A/R (204) is inflated, because the simulation never writes off old balances.
- The most recent month has few decided claims, so its denial rate is not reliable yet.

---

## Run it yourself

Requirements: Python 3.11, a PostgreSQL database (I used a free Neon project), and a Retool account for the app.

```bash
git clone https://github.com/leon0113/claims-denial-analytics.git
cd claims-denial-analytics

python -m venv venv
source venv/Scripts/activate      # Windows (Git Bash); use venv/bin/activate on macOS/Linux
pip install -r requirements.txt
```

1. Download [the Synthea CSV sample](https://github.com/synthetichealth/synthea-sample-data/blob/main/downloads/latest/synthea_sample_data_csv_latest.zip) and unzip it into `data/raw/`.
2. Copy `.env.example` to `.env` and set `DATABASE_URL` to your Postgres connection string.
3. Run the pipeline:

```bash
python etl/run_etl.py
```

It prints row counts and the result of each validation check, and stops if any check fails.

**Retool.** Create a PostgreSQL resource pointing at the same database, then import `retool/app/Claims_Denial_Dashboard_Main.json` (app) and `retool/workflow/Daily_denial_report.json` (workflow). The workflow needs a Gmail resource and a recipient address in the `buildEmail` block.

---

## Project layout

```
claims-denial-analytics/
├── etl/
│   ├── db.py               database connection
│   ├── dimensions.py       patient, organization, provider and payer dimensions
│   ├── facts.py            claims and claim lines from the transaction ledger
│   ├── simulate.py         denial, appeal and payment simulation
│   └── run_etl.py          runs everything in order
├── sql/
│   ├── 01_schema.sql
│   ├── 02_seed_denial_reasons.sql
│   ├── 03_schema_modifications.sql
│   ├── 04_validation.sql
│   ├── 05_views.sql
│   └── analysis/           KPI, denial, aging, trend and ranking queries
├── notebooks/
│   └── 01_explore.ipynb    first look at the Synthea files
├── retool/
│   ├── app/                exported Retool app
│   └── workflow/           exported daily report workflow
└── docs/images/            screenshots
```

---

## Things I learned along the way

- **Check your keys before trusting them.** I first assumed `CHARGEID` in Synthea's transaction file identified a charge. Claim totals reconciled, but only 29% of lines did. It turned out to be a row sequence within each claim. Rebuilding line ownership with a forward fill fixed it and recovered about $685K of patient transfers I had been dropping.
- **A rate needs its denominator next to it.** Two payers had fewer than 30 decided claims, where one extra denial moves the rate by several points. The views keep every payer and show the count; the chart filters at n ≥ 30.
- **Write the caption after checking the data.** I first explained the early high denial rates as low volume. The monthly counts showed volume was steady, so the caption now says what the data supports: about 70 decided claims a month means swings of a few points are noise.
- **Color only where there is a comparison.** Orange means "worse than a target or the overall rate". Everything else stays neutral, so the two or three real problems stand out.
