DROP VIEW IF EXISTS v_kpi_summary;
DROP VIEW IF EXISTS v_denial_work_queue;
DROP VIEW IF EXISTS v_denial_rate_by_payer;
DROP VIEW IF EXISTS v_denials_by_reason;
DROP VIEW IF EXISTS v_ar_aging;
DROP VIEW IF EXISTS v_monthly_trend;


--! View 1: one row of headline KPIs for the dashboard cards
CREATE VIEW v_kpi_summary AS
WITH as_of AS (
    SELECT MAX(service_date) AS as_of_date FROM fact_claims
),
totals AS (
    SELECT
        COUNT(*)                                                       AS total_claims,
        SUM(total_charge)                                              AS total_charges,
        SUM(expected_insurance)                                        AS expected_insurance,
        SUM(insurance_paid)                                            AS insurance_collected,
        SUM(patient_responsibility)                                    AS patient_collected,
        SUM(outstanding_amount)                                        AS outstanding_ar,
        SUM(expected_insurance - insurance_paid - outstanding_amount)  AS written_off,
        SUM(expected_insurance) FILTER (
            WHERE service_date > (SELECT as_of_date FROM as_of) - 90
        )                                                              AS charges_90d
    FROM fact_claims
),
decided AS (
    SELECT
        COUNT(*)                                                       AS decided_claims,
        COUNT(*) FILTER (WHERE denial_reason_code IS NOT NULL)         AS initial_denials,
        COUNT(*) FILTER (WHERE denial_reason_code IS NULL
                           AND claim_status = 'PAID')                  AS clean_claims
    FROM fact_claims
    WHERE claim_status <> 'PENDING'
      AND expected_insurance > 0
),
appeals AS (
    SELECT
        COUNT(*) FILTER (WHERE appeal_status = 'OVERTURNED')                 AS appeals_won,
        COUNT(*) FILTER (WHERE appeal_status IN ('OVERTURNED', 'UPHELD'))    AS appeals_decided
    FROM fact_claims
)
SELECT
    t.total_claims,
    t.total_charges,
    t.expected_insurance,
    t.insurance_collected,
    t.patient_collected,
    t.outstanding_ar,
    t.written_off,
    ROUND(100.0 * (t.insurance_collected + t.patient_collected) / NULLIF(t.total_charges, 0), 2) AS gross_collection_rate,
    ROUND(100.0 * t.insurance_collected / NULLIF(t.expected_insurance, 0), 2)                     AS insurance_collection_rate,
    ROUND(100.0 * d.initial_denials / NULLIF(d.decided_claims, 0), 2)                             AS initial_denial_rate,
    ROUND(100.0 * d.clean_claims / NULLIF(d.decided_claims, 0), 2)                                AS clean_claim_rate,
    ROUND(100.0 * a.appeals_won / NULLIF(a.appeals_decided, 0), 2)                                AS appeal_win_rate,
    ROUND(t.outstanding_ar / NULLIF(t.charges_90d / 90, 0), 1)                                    AS days_in_ar
FROM totals t
CROSS JOIN decided d
CROSS JOIN appeals a;



--! View 2: every denied claim that still has money to recover
CREATE VIEW v_denial_work_queue AS
SELECT
    c.claim_id,
    p.payer_name,
    p.ownership,
    c.service_date,
    c.submitted_date,
    c.adjudicated_date,
    c.denial_reason_code,
    r.description                                       AS denial_description,
    r.category                                          AS denial_category,
    r.is_preventable,
    c.appeal_status,
    c.expected_insurance,
    c.outstanding_amount,
    (SELECT MAX(service_date) FROM fact_claims) - c.service_date AS age_days
FROM fact_claims c
JOIN dim_payer p ON p.payer_id = c.payer_id
JOIN dim_denial_reason r ON r.reason_code = c.denial_reason_code
WHERE c.claim_status = 'DENIED'
  AND c.outstanding_amount > 0;






--! View 3: initial denial rate per payer, with the sample size next to it
CREATE VIEW v_denial_rate_by_payer AS
SELECT
    p.payer_name,
    p.ownership,
    COUNT(*)                                                                 AS decided_claims,
    COUNT(*) FILTER (WHERE c.denial_reason_code IS NOT NULL)                 AS total_denials,
    ROUND(100.0 * COUNT(*) FILTER (WHERE c.denial_reason_code IS NOT NULL)
          / NULLIF(COUNT(*), 0), 2)                                          AS denial_rate,
    COALESCE(SUM(c.expected_insurance) FILTER (WHERE c.denial_reason_code IS NOT NULL), 0) AS denied_amount
FROM fact_claims c
JOIN dim_payer p ON p.payer_id = c.payer_id
WHERE c.claim_status <> 'PENDING'
  AND c.expected_insurance > 0
GROUP BY p.payer_name, p.ownership;





--! View 4: denials by reason, with share of count and running share of dollars
CREATE VIEW v_denials_by_reason AS
WITH reasons AS (
    SELECT
        r.reason_code,
        r.description,
        r.category,
        r.is_preventable,
        COUNT(*)                     AS total_denials,
        SUM(c.expected_insurance)    AS denied_amount
    FROM fact_claims c
    JOIN dim_denial_reason r ON r.reason_code = c.denial_reason_code
    GROUP BY r.reason_code, r.description, r.category, r.is_preventable
)
SELECT
    *,
    ROUND(100.0 * total_denials / SUM(total_denials) OVER (), 2)   AS pct_of_denials,
    ROUND(100.0 * SUM(denied_amount) OVER (ORDER BY denied_amount DESC
                                           ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW)
          / SUM(denied_amount) OVER (), 2)                         AS cumulative_amount_pct
FROM reasons;





--! View 5: open A/R by age bucket
CREATE VIEW v_ar_aging AS
WITH open_claims AS (
    SELECT
        outstanding_amount,
        (SELECT MAX(service_date) FROM fact_claims) - service_date AS age_days
    FROM fact_claims
    WHERE outstanding_amount > 0
)
SELECT
    CASE
        WHEN age_days <= 30 THEN '0-30'
        WHEN age_days <= 60 THEN '31-60'
        WHEN age_days <= 90 THEN '61-90'
        ELSE '90+'
    END                                                            AS claim_age,
    MIN(age_days)                                                  AS sort_key,
    COUNT(*)                                                       AS open_claims,
    SUM(outstanding_amount)                                        AS outstanding,
    ROUND(100.0 * SUM(outstanding_amount) / SUM(SUM(outstanding_amount)) OVER (), 2) AS pct_of_ar
FROM open_claims
GROUP BY 1;




--! View 6: monthly volume and denial rate, with a 3-month rolling rate
CREATE VIEW v_monthly_trend AS
WITH monthly AS (
    SELECT
        CAST(DATE_TRUNC('month', service_date) AS DATE)             AS month,
        COUNT(*)                                                    AS claims,
        SUM(total_charge)                                           AS total_charge,
        COUNT(*) FILTER (WHERE claim_status <> 'PENDING'
                           AND expected_insurance > 0)              AS decided_claims,
        COUNT(*) FILTER (WHERE claim_status <> 'PENDING'
                           AND expected_insurance > 0
                           AND denial_reason_code IS NOT NULL)      AS denials
    FROM fact_claims
    GROUP BY 1
)
SELECT
    month,
    claims,
    total_charge,
    decided_claims,
    denials,
    ROUND(100.0 * denials / NULLIF(decided_claims, 0), 2)                         AS denial_rate,
    ROUND(100.0 * SUM(denials) OVER w / NULLIF(SUM(decided_claims) OVER w, 0), 2) AS denial_rate_3m
FROM monthly
WINDOW w AS (ORDER BY month ROWS BETWEEN 2 PRECEDING AND CURRENT ROW);





