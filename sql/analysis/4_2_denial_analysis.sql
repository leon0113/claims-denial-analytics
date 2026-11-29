--! Insights 1: Find total, claims, denials and denials rates
SELECT
    payer_name,
    COUNT(*) AS "decided_claims",
    COUNT(*) FILTER (
        WHERE
            t1.denial_reason_code IS NOT NULL
    ) AS "total_denials",
    ROUND(
        (
            COUNT(*) FILTER (
                WHERE
                    t1.denial_reason_code IS NOT NULL
            ) * 100.0
        ) / NULLIF(COUNT(*), 0),
        2
    ) AS "denial_rate"
FROM
    fact_claims t1
    LEFT JOIN dim_payer t2 ON t1.payer_id = t2.payer_id
WHERE
    claim_status <> 'PENDING'
    AND expected_insurance > 0
GROUP BY
    t2.payer_name,
    t2.ownership
ORDER BY
    denial_rate DESC;

--! Insights 2: GOVT vs PRIVATE insurance
SELECT
    t2.ownership,
    COUNT(*) AS "decided_claims",
    COUNT(*) FILTER (
        WHERE
            t1.denial_reason_code IS NOT NULL
    ) AS "total_denials",
    ROUND(
        (
            COUNT(*) FILTER (
                WHERE
                    t1.denial_reason_code IS NOT NULL
            ) * 100.0
        ) / NULLIF(COUNT(*), 0),
        2
    ) AS "denial_rate"
FROM
    fact_claims t1
    LEFT JOIN dim_payer t2 ON t1.payer_id = t2.payer_id
WHERE
    claim_status <> 'PENDING'
    AND expected_insurance > 0
GROUP BY
    t2.ownership
ORDER BY
    denial_rate DESC;

--! Insights 3: denials by reason, with the money involved and share of all denials
SELECT
    t2.reason_code,
    t2.description,
    t2.category,
    t2.is_preventable,
    COUNT(*) AS "count_of_denials",
    SUM(t1.expected_insurance) AS "total_denied_amount",
    ROUND(COUNT(*) * 100.0 / SUM(COUNT(*)) OVER (), 2) AS "pct_of_denials"
FROM
    fact_claims t1
    JOIN dim_denial_reason t2 ON t1.denial_reason_code = t2.reason_code
GROUP BY
    t2.reason_code,
    t2.description,
    t2.category,
    t2.is_preventable
ORDER BY
    pct_of_denials DESC;

--! Insights 4: how much of the denied money was preventable
SELECT
    COUNT(*) AS "count_of_denials",
    COUNT(*) FILTER (
        WHERE
            t2.is_preventable = TRUE
    ) "count_of_preventable_denials",
    SUM(t1.expected_insurance) AS "total_denied_amount",
    SUM(t1.expected_insurance) FILTER (
        WHERE
            t2.is_preventable = TRUE
    ) AS "total_preventable_denied_amount",
    ROUND(
        SUM(t1.expected_insurance) FILTER (
            WHERE
                t2.is_preventable = TRUE
        ) * 100.0 / NULLIF(SUM(t1.expected_insurance), 0),
        2
    ) AS "pct_of_preventable_denied_amount"
FROM
    fact_claims t1
    JOIN dim_denial_reason t2 ON t1.denial_reason_code = t2.reason_code;

--! Insights 5: does late submission increase denials?
SELECT
    CASE
        WHEN submitted_date - service_date > 30 THEN 'late (31+ days)'
        ELSE 'on time ( < 31 days)'
    END AS "submission_delay",
    COUNT(*) AS "count_of_claims",
    COUNT(*) FILTER (
        WHERE
            denial_reason_code IS NOT NULL
    ) AS "count_of_denials",
    ROUND(
        COUNT(*) FILTER (
            WHERE
                denial_reason_code IS NOT NULL
        ) * 100.0 / NULLIF(COUNT(*), 0),
        2
    ) AS "pct_of_denials"
FROM
    fact_claims
WHERE
    claim_status <> 'PENDING'
    AND expected_insurance > 0
GROUP BY
    1
ORDER BY
    pct_of_denials DESC;


