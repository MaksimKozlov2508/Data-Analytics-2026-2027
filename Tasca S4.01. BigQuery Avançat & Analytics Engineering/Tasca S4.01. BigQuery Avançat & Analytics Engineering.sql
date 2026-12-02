-- Nivell 1: Entorn i Ingesta Híbrida (Code-First)

-- Exercici 1: Consulta sobre Taula no Optimitzada (Diagnòstic)
SELECT
  t.transaction_id,
  t.timestamp,
  t.amount,
  t.declined,
  c.company_name,
  c.country
FROM `sprint-3-analytics-maksim.sprint3_silver.transactions_clean` t
INNER JOIN `sprint-3-analytics-maksim.sprint3_silver.companies_clean` c
  ON t.business_id = c.company_id
WHERE DATE(t.timestamp) = DATE('2022-03-12')
  AND c.country = 'Germany';

-- Exercici 2: Re-arquitectura i Optimització de l'Emmagatzematge (Partition & Cluster)
CREATE OR REPLACE TABLE `sprint-3-analytics-maksim.sprint3_silver.transactions_recent` AS
SELECT
  * EXCEPT(timestamp),
  TIMESTAMP_SUB(CURRENT_TIMESTAMP(), INTERVAL CAST(RAND() * 50 AS INT64) DAY) AS timestamp
FROM `sprint-3-analytics-maksim.sprint3_silver.transactions_clean`;


CREATE OR REPLACE TABLE `sprint-3-analytics-maksim.sprint3_gold.fact_transactions_optimized`
PARTITION BY DATE(timestamp)
CLUSTER BY business_id
AS
SELECT *
FROM `sprint-3-analytics-maksim.sprint3_silver.transactions_recent`;

-- Exercici 3: La Prova del Cotó (Benchmark)
SELECT *
FROM `sprint-3-analytics-maksim.sprint3_silver.transactions_recent`
WHERE `timestamp` >= TIMESTAMP_SUB(CURRENT_TIMESTAMP(), INTERVAL 30 DAY);

SELECT *
FROM `sprint-3-analytics-maksim.sprint3_gold.fact_transactions_optimized`
WHERE `timestamp` >= TIMESTAMP_SUB(CURRENT_TIMESTAMP(), INTERVAL 30 DAY);

-- Exercici 4: Smart Caching (Vistes Materialitzades)
CREATE OR REPLACE MATERIALIZED VIEW `sprint-3-analytics-maksim.sprint3_gold.mv_daily_sales` AS
SELECT
  DATE(timestamp) AS sale_date,
  COUNT(transaction_id) AS total_transactions,
  SUM(amount) AS total_sales
FROM `sprint-3-analytics-maksim.sprint3_gold.fact_transactions_optimized`
WHERE declined = 0
GROUP BY sale_date;

SELECT
  sale_date,
  total_transactions,
  ROUND(total_sales, 2) AS total_sales
FROM `sprint-3-analytics-maksim.sprint3_gold.mv_daily_sales`
ORDER BY sale_date DESC;

-- Nivell 2: SQL Analític Avançat

-- Exercici 1: Perfilat de Clients VIP (Mètriques Agregades amb CTEs)
WITH VIP_Stats AS (
  SELECT
    SAFE_CAST(user_id AS INT64) AS user_id,
    COUNT(transaction_id) AS total_purchases,
    ROUND(AVG(amount), 2) AS avg_ticket,
    ROUND(MAX(amount), 2) AS max_purchase,
    ROUND(SUM(amount), 2) AS total_spent
  FROM `sprint-3-analytics-maksim.sprint3_gold.fact_transactions_optimized`
  WHERE declined = 0
  GROUP BY user_id
  HAVING SUM(amount) > 500
)
SELECT
  v.user_id,
  CONCAT(u.name, ' ', u.surname) AS full_name,
  u.email,
  v.total_purchases,
  v.avg_ticket,
  v.max_purchase,
  v.total_spent
FROM VIP_Stats v
INNER JOIN `sprint-3-analytics-maksim.sprint3_silver.users_combined` u
  ON v.user_id = SAFE_CAST(u.user_id AS INT64)
ORDER BY v.total_spent DESC;

-- Exercici 2: Anàlisi de Tendències (Window Functions sobre Vistes)
SELECT
  sale_date AS `date`,
  ROUND(total_sales, 2) AS sales_today,
  ROUND(LAG(total_sales) OVER (ORDER BY sale_date), 2) AS sales_yesterday,
  ROUND(
    (total_sales - LAG(total_sales) OVER (ORDER BY sale_date))
    / NULLIF(LAG(total_sales) OVER (ORDER BY sale_date), 0) * 100,
    2
  ) AS pct_diff
FROM `sprint-3-analytics-maksim.sprint3_gold.mv_daily_sales`
ORDER BY sale_date DESC;

-- otro solución
WITH daily_stats AS(
  SELECT 
    sale_date,
    total_sales,
    LAG(total_sales) OVER(ORDER BY sale_date) AS sales_yesterday,
  FROM `sprint-3-analytics-maksim.sprint3_gold.mv_daily_sales`
)

SELECT sale_date AS `date`,
  ROUND(total_sales, 2) AS sales_today,
  ROUND(sales_yesterday, 2) AS sales_yesterday,
  ROUND(
    (total_sales - sales_yesterday) / 
    NULLIF(sales_yesterday, 0) * 100,
    2) AS pct_diff
FROM daily_stats
ORDER BY sale_date DESC;

-- Exercici 3: Totals Acumulats (Running Totals sobre Vistes)
SELECT 
  sale_date AS `date`,
  ROUND(total_sales, 2) AS daily_sales,
  ROUND(
    SUM(total_sales) OVER (
      PARTITION BY EXTRACT (YEAR FROM sale_date)
      ORDER BY sale_date ASC
      ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
    ),
    2
  ) AS ytd_cumulative_sales
FROM `sprint-3-analytics-maksim.sprint3_gold.mv_daily_sales`
ORDER BY sale_date ASC;

-- Exercici 4: Fidelització i Valor del Client (Filtratge Avançat)
WITH First_Three_Purchases AS (
  SELECT
    SAFE_CAST(user_id AS INT64) AS user_id,
    timestamp,
    amount,
    ROW_NUMBER() OVER (
      PARTITION BY user_id
      ORDER BY timestamp ASC, transaction_id ASC
    ) AS purchase_num
  FROM `sprint-3-analytics-maksim.sprint3_gold.fact_transactions_optimized`
  WHERE declined = 0
  QUALIFY purchase_num <= 3
),
User_Campaign_Metrics AS (
  SELECT
    user_id,
    MAX(IF(purchase_num = 3, timestamp, NULL)) AS third_purchase_date,
    ROUND(MAX(IF(purchase_num = 3, amount, NULL)), 2) AS third_purchase_amount,
    ROUND(AVG(amount), 2) AS avg_first_three_purchases
  FROM First_Three_Purchases
  GROUP BY user_id
  HAVING COUNT(purchase_num) = 3
)
SELECT
  m.user_id,
  CONCAT(u.name, ' ', u.surname) AS full_name,
  u.email,
  m.third_purchase_date,
  m.third_purchase_amount,
  m.avg_first_three_purchases
FROM User_Campaign_Metrics m
INNER JOIN `sprint-3-analytics-maksim.sprint3_silver.users_combined` u
  ON m.user_id = SAFE_CAST(u.user_id AS INT64)
ORDER BY m.avg_first_three_purchases DESC;

-- Nivell 3: Analytics Engineering (Arrays & Automatització)

-- Exercici 1: Desanidament i Aplanament de Dades (Unnesting)
CREATE OR REPLACE TABLE `sprint-3-analytics-maksim.sprint3_gold.dim_transactions_flat` AS
SELECT
  t.transaction_id,
  t.timestamp,
  t.amount AS total_ticket,
  p.product_id AS product_sku,
  p.name AS product_name,
  p.price AS product_price
FROM `sprint-3-analytics-maksim.sprint3_gold.fact_transactions_optimized` t
CROSS JOIN UNNEST(t.product_ids) AS product_id
INNER JOIN `sprint-3-analytics-maksim.sprint3_silver.products_clean` p
  ON SAFE_CAST(product_id AS INT64) = SAFE_CAST(p.product_id AS INT64)
WHERE t.declined = 0;

-- Exercici 2: El Rànquing de Vendes (Agregació Simple)
SELECT product_name, COUNT(*) AS units_sold
FROM `sprint-3-analytics-maksim.sprint3_gold.dim_transactions_flat`
GROUP BY product_name
ORDER BY COUNT(*) DESC
LIMIT 5;

-- Exercici 3: Automatització del Pipeline i Visualització
CREATE OR REPLACE FUNCTION `sprint-3-analytics-maksim.sprint3_gold.calculate_tax`(amount FLOAT64)
RETURNS FLOAT64 AS (ROUND(amount * 1.21, 2));

CREATE OR REPLACE TABLE `sprint-3-analytics-maksim.sprint3_gold.dim_transactions_flat` AS
SELECT
  t.transaction_id,
  t.timestamp,
  t.amount AS total_ticket,
  p.product_id AS product_sku,
  p.name AS product_name,
  p.price AS product_price,
  `sprint-3-analytics-maksim.sprint3_gold.calculate_tax`(p.price) AS product_price_tax_inc
FROM `sprint-3-analytics-maksim.sprint3_gold.fact_transactions_optimized` t
CROSS JOIN UNNEST(t.product_ids) AS product_id
INNER JOIN `sprint-3-analytics-maksim.sprint3_silver.products_clean` p
  ON SAFE_CAST(product_id AS INT64) = SAFE_CAST(p.product_id AS INT64)
WHERE t.declined = 0;






















