--! Q1: rank payers by denial rate, three ranking functions side by side
WITH
    cte AS (
        SELECT
            t2.payer_name,
            COUNT(*) AS "decided_claims",
            ROUND(
                COUNT(*) FILTER (
                    WHERE
                        t1.denial_reason_code IS NOT NULL
                ) * 100.0 / COUNT(*),
                1
            ) AS "denial_rate"
        FROM
            fact_claims t1
            LEFT JOIN dim_payer t2 ON t1.payer_id = t2.payer_id
        WHERE
            claim_status <> 'PENDING'
            AND expected_insurance > 0
        GROUP BY
            t2.payer_name
        HAVING
            COUNT(*) >= 30
    )
SELECT
    *,
    ROW_NUMBER() OVER (
        ORDER BY
            denial_rate DESC
    ) AS "row_num",
    RANK() OVER (
        ORDER BY
            denial_rate DESC
    ) AS "rnk",
    DENSE_RANK() OVER (
        ORDER BY
            denial_rate DESC
    ) AS "dense_rnk"
FROM
    cte
ORDER BY
    denial_rate DESC;

--! Q2: the top denial reason for each payer
WITH
    cte AS (
        SELECT
            t2.payer_name,
            t1.denial_reason_code,
            COUNT(*) AS "cnt",
            SUM(expected_insurance) AS "denied_amount",
            ROW_NUMBER() OVER (
                PARTITION BY
                    t2.payer_name
                ORDER BY
                    COUNT(*) DESC,
                    SUM(expected_insurance) DESC
            ) AS "rnk"
        FROM
            fact_claims t1
            LEFT JOIN dim_payer t2 ON t1.payer_id = t2.payer_id
        WHERE
            expected_insurance > 0
            AND t1.denial_reason_code IS NOT NULL
        GROUP BY
            t2.payer_name,
            t1.denial_reason_code
        ORDER BY
            t2.payer_name
    )
SELECT
    payer_name,
    denial_reason_code,
    t2.description,
    cnt,
    denied_amount
FROM
    cte t1
    LEFT JOIN dim_denial_reason t2 ON t1.denial_reason_code = t2.reason_code
WHERE
    rnk = 1;

--! Q4: procedures where insurance covers the smallest share
SELECT
    procedure_code,
    COUNT(*) AS "cnt",
    SUM(charge_amount) AS "total_charges",
    SUM(insurance_paid) AS "total_insurance_paid",
    ROUND(
        SUM(insurance_paid) * 100.0 / NULLIF(SUM(charge_amount), 0),
        2
    ) AS "insurance_paid_rate"
FROM
    fact_claim_lines
GROUP BY
    procedure_code
HAVING
    COUNT(*) >= 50
    AND SUM(charge_amount) > 0
ORDER BY
    insurance_paid_rate
LIMIT
    10;

--! Q5: running total of denied amount by reason
WITH
    cte AS (
        SELECT
            denial_reason_code,
            SUM(expected_insurance) AS "total_denied_amount"
        FROM
            fact_claims
        WHERE
            denial_reason_code IS NOT NULL
        GROUP BY
            denial_reason_code
    )
SELECT
    *,
    SUM(total_denied_amount) OVER w AS "running_total",
    ROUND(
        SUM(total_denied_amount) OVER w * 100.0 / SUM(total_denied_amount) OVER (),
        2
    ) AS "cumulative_pct"
FROM
    cte
WINDOW
    w AS (
        ORDER BY
            total_denied_amount DESC ROWS BETWEEN UNBOUNDED PRECEDING
            AND CURRENT ROW
    );