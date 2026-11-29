--! Q1: what makes up the A/R balance
SELECT
    claim_status,
    COUNT(*),
    SUM(outstanding_amount) AS "AR",
    ROUND(
        SUM(outstanding_amount) * 100.0 / SUM(SUM(outstanding_amount)) OVER (),
        2
    ) AS "pct_of_AR"
FROM
    fact_claims
WHERE
    outstanding_amount > 0
GROUP BY
    claim_status;


--! Q2: A/R aging buckets
WITH as_of AS (
  SELECT MAX(service_date) AS as_of_date FROM fact_claims
), 
age_bucket AS (
SELECT claim_id, service_date, outstanding_amount,
  CASE
  WHEN (SELECT as_of_date FROM as_of) - service_date <= 30 THEN '0-30'
  WHEN (SELECT as_of_date FROM as_of) - service_date > 30 AND (SELECT as_of_date FROM as_of) - service_date <= 60  THEN '31-60'
  WHEN (SELECT as_of_date FROM as_of) - service_date > 60 AND (SELECT as_of_date FROM as_of) - service_date <= 90  THEN '61-90'
  ELSE '90+'
END AS "claim_age"
FROM fact_claims
WHERE outstanding_amount > 0
)

SELECT claim_age,
  COUNT(*) AS "open_claims",
  SUM(outstanding_amount) AS "outstanding",
  ROUND(SUM(outstanding_amount) * 100.0 / SUM(SUM(outstanding_amount)) OVER(), 2) AS "pct"
  FROM age_bucket
GROUP BY claim_age
ORDER BY claim_age;



--! Q3***: A/R aging by payer (pivot)
WITH as_of AS (
  SELECT MAX(service_date) AS as_of_date FROM fact_claims
),
age_bucket AS (
SELECT p.payer_name, c.outstanding_amount,
  CASE
  WHEN (SELECT as_of_date FROM as_of) - c.service_date <= 30 THEN '0-30'
  WHEN (SELECT as_of_date FROM as_of) - c.service_date <= 60 THEN '31-60'
  WHEN (SELECT as_of_date FROM as_of) - c.service_date <= 90 THEN '61-90'
  ELSE '90+'
END AS claim_age
FROM fact_claims c
JOIN dim_payer p ON p.payer_id = c.payer_id
WHERE c.outstanding_amount > 0
)

SELECT payer_name,
  COALESCE(SUM(outstanding_amount) FILTER (WHERE claim_age = '0-30'), 0) AS ar_0_30,
  COALESCE(SUM(outstanding_amount) FILTER (WHERE claim_age = '31-60'), 0) AS ar_31_60,
  COALESCE(SUM(outstanding_amount) FILTER (WHERE claim_age = '61-90'), 0) AS ar_61_90,
  COALESCE(SUM(outstanding_amount) FILTER (WHERE claim_age = '90+'), 0)   AS ar_90_plus,
  SUM(outstanding_amount) AS total_ar,
  ROUND(COALESCE(SUM(outstanding_amount) FILTER (WHERE claim_age = '90+'), 0) * 100.0
        / SUM(outstanding_amount), 2) AS pct_over_90
FROM age_bucket
GROUP BY payer_name;


--! Q4: days in A/R
WITH as_of AS (
    SELECT MAX(service_date) AS as_of_date FROM fact_claims
),
recent AS (
    SELECT SUM(c.expected_insurance) AS charges_90d
    FROM fact_claims c
    CROSS JOIN as_of a
    WHERE c.service_date > a.as_of_date - 90
),
ar AS (
    SELECT SUM(outstanding_amount) AS total_ar
    FROM fact_claims
)
SELECT
    ar.total_ar,
    recent.charges_90d,
    ROUND(recent.charges_90d / 90, 2)                           AS avg_daily_charges,
    ROUND(ar.total_ar / NULLIF(recent.charges_90d / 90, 0), 1)  AS days_in_ar
FROM ar
CROSS JOIN recent;


--! Q5: work queue, the largest open denials
WITH as_of AS (
    SELECT MAX(service_date) AS as_of_date FROM fact_claims
)
SELECT
    c.claim_id,
    p.payer_name,
    c.claim_status,
    c.denial_reason_code,
    c.appeal_status,
    c.outstanding_amount,
    a.as_of_date - c.service_date AS age_days
FROM fact_claims c
JOIN dim_payer p ON p.payer_id = c.payer_id
CROSS JOIN as_of a
WHERE c.outstanding_amount > 0
  AND c.claim_status = 'DENIED'
ORDER BY c.outstanding_amount DESC, age_days DESC
LIMIT 10;
