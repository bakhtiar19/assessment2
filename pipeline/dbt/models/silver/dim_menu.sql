{{ config(materialized='table') }}

WITH recipe_cogs AS (
    SELECT
        r.menu_id,
        COUNT(r.ingredient_id) > 0 AS has_recipe,
        ROUND(SUM(r.quantity_needed * i.price_per_unit), 4) AS unit_cogs
    FROM {{ source('bronze', 'menu_recipe') }} r
    INNER JOIN {{ source('bronze', 'mst_ingredient') }} i
        ON r.ingredient_id = i.ingredient_id
    GROUP BY r.menu_id
)

SELECT
    m.menu_id                                  AS menu_key,
    m.menu_id,
    m.menu_code,
    m.menu_name,
    m.category,
    CAST(m.selling_price AS DECIMAL(12,2))     AS current_selling_price,
    CAST(COALESCE(rc.unit_cogs, 0) AS DECIMAL(12,4)) AS unit_cogs,
    COALESCE(rc.has_recipe, FALSE)             AS has_recipe,
    TRUE                                       AS is_known_menu,
    m.status
FROM {{ source('bronze', 'mst_menu') }} m
LEFT JOIN recipe_cogs rc
    ON m.menu_id = rc.menu_id

UNION ALL

SELECT
    999                                        AS menu_key,
    999                                        AS menu_id,
    'UNKNOWN'                                  AS menu_code,
    'Unknown Menu'                             AS menu_name,
    'Unknown'                                  AS category,
    CAST(0 AS DECIMAL(12,2))                   AS current_selling_price,
    CAST(0 AS DECIMAL(12,4))                   AS unit_cogs,
    FALSE                                      AS has_recipe,
    FALSE                                      AS is_known_menu,
    'UNKNOWN'                                  AS status
