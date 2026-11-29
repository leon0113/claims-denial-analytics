--! Q1: monthly claim volume and charges
SELECT
    CAST(DATE_TRUNC ('month', service_date) AS DATE) as "month",
    COUNT(*) AS "claims",
    SUM(total_charge) AS "total_charge"
FROM
    fact_claims
GROUP BY
    1
ORDER BY
    1;

--! Q2: monthly initial denial rate
SELECT
    CAST(DATE_TRUNC ('month', service_date) AS DATE) as "month",
    COUNT(*) AS "claims",
    COUNT(*) FILTER (
        WHERE
            denial_reason_code IS NOT NULL
    ) AS "denied_claims",
    ROUND(
        COUNT(*) FILTER (
            WHERE
                denial_reason_code IS NOT NULL
        ) * 100.0 / NULLIF(COUNT(*), 0),
        2
    ) AS "denial_rate"
FROM
    fact_claims
WHERE
    claim_status <> 'PENDING'
    AND expected_insurance > 0
GROUP BY
    1
ORDER BY
    1;

--! Q3: month-over-month change in claim volume
WITH
    month_table AS (
        SELECT
            CAST(DATE_TRUNC ('month', service_date) AS DATE) AS "month",
            COUNT(*) AS "claims"
        FROM
            fact_claims
        GROUP BY
            1
        ORDER BY
            1
    )
SELECT
    *,
    LAG (claims) OVER (
        ORDER BY
            month
    ) AS "prev_mon_claims",
    claims - LAG (claims) OVER (
        ORDER BY
            month
    ) AS "change",
    ROUND(
        (
            claims - LAG (claims) OVER (
                ORDER BY
                    month
            )
        ) * 100.0 / NULLIF(
            LAG (claims) OVER (
                ORDER BY
                    month
            ),
            0
        ),
        1
    ) AS "pct_change"
FROM
    month_table
ORDER BY
    month;

--! Q4: monthly denial rate with a 3-month rolling rate
WITH
    month_table AS (
        SELECT
            CAST(DATE_TRUNC ('month', service_date) AS DATE) AS month,
            COUNT(*) AS decided_claims,
            COUNT(*) FILTER (
                WHERE
                    denial_reason_code IS NOT NULL
            ) AS denials
        FROM
            fact_claims
        WHERE
            claim_status <> 'PENDING'
            AND expected_insurance > 0
        GROUP BY
            1
    )
SELECT
    month,
    decided_claims,
    denials,
    ROUND(denials * 100.0 / decided_claims, 2) AS denial_rate,
    ROUND(
        SUM(denials) OVER w * 100.0 / SUM(decided_claims) OVER w,
        2
    ) AS denial_rate_3m
FROM
    month_table
WINDOW
    w AS (
        ORDER BY
            month ROWS BETWEEN 2 PRECEDING
            AND CURRENT ROW
    )
ORDER BY
    month;

--TODO: Q5: monthly claims and denials for one payer, including empty months
WITH
    bounds AS (
        SELECT
            DATE_TRUNC ('month', MIN(service_date)) AS first_month,
            DATE_TRUNC ('month', MAX(service_date)) AS last_month
        FROM
            fact_claims
    ),
    months AS (
        SELECT
            CAST(g.month_start AS DATE) AS month
        FROM
            bounds b
            CROSS JOIN generate_series (b.first_month, b.last_month, INTERVAL '1 month') AS g (month_start)
    ),
    payer_monthly AS (
        SELECT
            CAST(DATE_TRUNC ('month', c.service_date) AS DATE) AS month,
            COUNT(*) AS claims,
            COUNT(*) FILTER (
                WHERE
                    c.denial_reason_code IS NOT NULL
            ) AS denials
        FROM
            fact_claims c
            JOIN dim_payer p ON p.payer_id = c.payer_id
        WHERE
            p.payer_name = 'Humana'
        GROUP BY
            1
    )
SELECT
    m.month,
    COALESCE(pm.claims, 0) AS claims,
    COALESCE(pm.denials, 0) AS denials
FROM
    months m
    LEFT JOIN payer_monthly pm ON pm.month = m.month
ORDER BY
    m.month;