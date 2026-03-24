CREATE DATABASE Customers_transactions;
SET SQL_SAFE_UPDATES = 0;
UPDATE customers SET Gender = NULL WHERE Gender = '';
UPDATE customers SET Age = NULL WHERE Age = '';
ALTER TABLE customers MODIFY AGE INT NULL;
SELECT * FROM customers;

CREATE TABLE transactions_tmp (
    col1 VARCHAR(50),
    col2 VARCHAR(50),
    Sum_payment VARCHAR(50)
);

LOAD DATA INFILE "C:\\ProgramData\\MySQL\\MySQL Server 8.0\\Uploads\\TRANSACTIONS.csv"
INTO TABLE transactions_tmp
FIELDS TERMINATED BY ';'
LINES TERMINATED BY '\n'
IGNORE 1 ROWS
(@col1, @col2, @sum, @dummy1, @dummy2, @dummy3, @dummy4, @dummy5)
SET 
    col1 = @col1,
    col2 = @col2,
    Sum_payment = @sum;

SELECT * FROM transactions_tmp

SHOW VARIABLES LIKE 'secure_file_priv';

DROP TABLE IF EXISTS transactions_tmp;
CREATE TABLE transactions_tmp (
date_new DATE,
Id_check INT,
ID_client INT,
Count_products DECIMAL(10,3),
Sum_payment DECIMAL(10,2)
);

LOAD DATA INFILE 'C:\\ProgramData\\MySQL\\MySQL Server 8.0\\Uploads\\TRANSACTIONS.csv'
INTO TABLE transactions_tmp
FIELDS TERMINATED BY ','
LINES TERMINATED BY '\n'
IGNORE 1 ROWS
(date_new, Id_check, ID_client, Count_products, @sum_raw)
SET Sum_payment = CAST(TRIM(REPLACE(@sum_raw, ';', '')) AS DECIMAL(10,2));

SELECT * FROM transactions_tmp;

/* =========================================================
   ПЕРИОД АНАЛИЗА
   Берем полный год: с 01.06.2015 по 31.05.2016
   ========================================================= */

DROP VIEW IF EXISTS v_checks;
DROP VIEW IF EXISTS v_month_client;
DROP VIEW IF EXISTS v_period_clients;

/* =========================================================
   1. ЧЕКИ
   В исходной таблице одна покупка может быть разбита на строки,
   поэтому сначала собираем полноценный чек
   ========================================================= */
CREATE VIEW v_checks AS
SELECT
    DATE(date_new) AS check_date,
    Id_check,
    ID_client,
    SUM(Sum_payment) AS check_sum
FROM transactions_tmp
WHERE date_new >= '2015-06-01'
  AND date_new <  '2016-06-01'
GROUP BY DATE(date_new), Id_check, ID_client;

/* =========================================================
   2. ПОКЛИЕНТСКАЯ АГРЕГАЦИЯ ПО МЕСЯЦАМ
   ========================================================= */
CREATE VIEW v_month_client AS
SELECT
    DATE_FORMAT(check_date, '%Y-%m') AS ym,
    YEAR(check_date) AS yy,
    QUARTER(check_date) AS qq,
    ID_client,
    COUNT(*) AS operations_cnt,
    SUM(check_sum) AS month_amount,
    AVG(check_sum) AS avg_check_month
FROM v_checks
GROUP BY DATE_FORMAT(check_date, '%Y-%m'), YEAR(check_date), QUARTER(check_date), ID_client;

/* =========================================================
   3. КЛИЕНТЫ С НЕПРЕРЫВНОЙ ИСТОРИЕЙ 12 МЕСЯЦЕВ
   ========================================================= */
CREATE VIEW v_period_clients AS
SELECT
    ID_client
FROM v_month_client
GROUP BY ID_client
HAVING COUNT(DISTINCT ym) = 12;

/* =========================================================
   ЗАДАНИЕ 1
   СПИСОК КЛИЕНТОВ С НЕПРЕРЫВНОЙ ИСТОРИЕЙ:
   - каждый месяц без пропусков
   - средний чек за период
   - средняя сумма покупок в месяц
   - количество всех операций за период
   ========================================================= */
SELECT
    pc.ID_client,
    c.Gender,
    c.Age,
    ROUND(AVG(ch.check_sum), 2) AS avg_check_period,
    ROUND(AVG(mc.month_amount), 2) AS avg_month_amount,
    COUNT(ch.Id_check) AS total_operations,
    ROUND(SUM(ch.check_sum), 2) AS total_amount
FROM v_period_clients pc
JOIN v_checks ch
    ON pc.ID_client = ch.ID_client
JOIN v_month_client mc
    ON pc.ID_client = mc.ID_client
LEFT JOIN customers c
    ON pc.ID_client = c.ID_client
GROUP BY pc.ID_client, c.Gender, c.Age
ORDER BY total_amount DESC;

/* =========================================================
   ЗАДАНИЕ 2
   ИНФОРМАЦИЯ В РАЗРЕЗЕ МЕСЯЦЕВ:
   - средняя сумма чека в месяц
   - среднее количество операций в месяц (на клиента)
   - количество активных клиентов в месяц
   - доля операций месяца от всех операций года
   - доля суммы месяца от всей суммы года
   ========================================================= */
SELECT
    DATE_FORMAT(check_date, '%Y-%m') AS ym,
    ROUND(AVG(check_sum), 2) AS avg_check_month,
    ROUND(COUNT(*) * 1.0 / COUNT(DISTINCT ID_client), 2) AS avg_operations_per_client_month,
    COUNT(DISTINCT ID_client) AS active_clients_month,
    COUNT(*) AS operations_month,
    ROUND(COUNT(*) * 100.0 / (SELECT COUNT(*) FROM v_checks), 2) AS operations_share_year_pct,
    ROUND(SUM(check_sum), 2) AS amount_month,
    ROUND(SUM(check_sum) * 100.0 / (SELECT SUM(check_sum) FROM v_checks), 2) AS amount_share_year_pct
FROM v_checks
GROUP BY DATE_FORMAT(check_date, '%Y-%m')
ORDER BY ym;

/* =========================================================
   ЗАДАНИЕ 3
   % M / F / NA В КАЖДОМ МЕСЯЦЕ + ИХ ДОЛЯ ЗАТРАТ
   client_share_pct = доля клиентов данного пола среди активных клиентов месяца
   amount_share_pct = доля суммы этого пола в общей сумме месяца
   ========================================================= */
SELECT
    t.ym,
    t.gender_group,
    t.clients_cnt,
    ROUND(
        t.clients_cnt * 100.0 /
        SUM(t.clients_cnt) OVER (PARTITION BY t.ym), 2
    ) AS client_share_pct,
    ROUND(t.amount_sum, 2) AS amount_sum,
    ROUND(
        t.amount_sum * 100.0 /
        SUM(t.amount_sum) OVER (PARTITION BY t.ym), 2
    ) AS amount_share_pct
FROM (
    SELECT
        mc.ym,
        CASE
            WHEN c.Gender IN ('M', 'F') THEN c.Gender
            ELSE 'NA'
        END AS gender_group,
        COUNT(DISTINCT mc.ID_client) AS clients_cnt,
        SUM(mc.month_amount) AS amount_sum
    FROM v_month_client mc
    LEFT JOIN customers c
        ON mc.ID_client = c.ID_client
    GROUP BY
        mc.ym,
        CASE
            WHEN c.Gender IN ('M', 'F') THEN c.Gender
            ELSE 'NA'
        END
) t
ORDER BY t.ym, t.gender_group;

/* =========================================================
   ЗАДАНИЕ 4А
   ВОЗРАСТНЫЕ ГРУППЫ ЗА ВЕСЬ ПЕРИОД:
   шаг 10 лет + отдельная группа Unknown
   - сумма
   - количество операций
   - количество клиентов
   - средний чек
   ========================================================= */
SELECT
    CASE
        WHEN c.Age IS NULL THEN 'Unknown'
        WHEN c.Age < 10 THEN '0-9'
        WHEN c.Age BETWEEN 10 AND 19 THEN '10-19'
        WHEN c.Age BETWEEN 20 AND 29 THEN '20-29'
        WHEN c.Age BETWEEN 30 AND 39 THEN '30-39'
        WHEN c.Age BETWEEN 40 AND 49 THEN '40-49'
        WHEN c.Age BETWEEN 50 AND 59 THEN '50-59'
        WHEN c.Age BETWEEN 60 AND 69 THEN '60-69'
        ELSE '70+'
    END AS age_group,
    COUNT(DISTINCT ch.ID_client) AS clients_cnt,
    COUNT(*) AS operations_cnt,
    ROUND(SUM(ch.check_sum), 2) AS total_amount,
    ROUND(AVG(ch.check_sum), 2) AS avg_check
FROM v_checks ch
LEFT JOIN customers c
    ON ch.ID_client = c.ID_client
GROUP BY
    CASE
        WHEN c.Age IS NULL THEN 'Unknown'
        WHEN c.Age < 10 THEN '0-9'
        WHEN c.Age BETWEEN 10 AND 19 THEN '10-19'
        WHEN c.Age BETWEEN 20 AND 29 THEN '20-29'
        WHEN c.Age BETWEEN 30 AND 39 THEN '30-39'
        WHEN c.Age BETWEEN 40 AND 49 THEN '40-49'
        WHEN c.Age BETWEEN 50 AND 59 THEN '50-59'
        WHEN c.Age BETWEEN 60 AND 69 THEN '60-69'
        ELSE '70+'
    END
ORDER BY age_group;

/* =========================================================
   ЗАДАНИЕ 4Б
   ВОЗРАСТНЫЕ ГРУППЫ ПО КВАРТАЛАМ:
   - сумма
   - количество операций
   - средний чек
   - среднее число операций на клиента
   - % от суммы квартала
   - % от операций квартала
   ========================================================= */
SELECT
    qtr_label,
    age_group,
    clients_cnt,
    operations_cnt,
    ROUND(total_amount, 2) AS total_amount,
    ROUND(avg_check, 2) AS avg_check,
    ROUND(avg_operations_per_client, 2) AS avg_operations_per_client,
    ROUND(total_amount * 100.0 / SUM(total_amount) OVER (PARTITION BY qtr_label), 2) AS amount_share_quarter_pct,
    ROUND(operations_cnt * 100.0 / SUM(operations_cnt) OVER (PARTITION BY qtr_label), 2) AS operations_share_quarter_pct
FROM (
    SELECT
        CONCAT(YEAR(ch.check_date), '-Q', QUARTER(ch.check_date)) AS qtr_label,
        CASE
            WHEN c.Age IS NULL THEN 'Unknown'
            WHEN c.Age < 10 THEN '0-9'
            WHEN c.Age BETWEEN 10 AND 19 THEN '10-19'
            WHEN c.Age BETWEEN 20 AND 29 THEN '20-29'
            WHEN c.Age BETWEEN 30 AND 39 THEN '30-39'
            WHEN c.Age BETWEEN 40 AND 49 THEN '40-49'
            WHEN c.Age BETWEEN 50 AND 59 THEN '50-59'
            WHEN c.Age BETWEEN 60 AND 69 THEN '60-69'
            ELSE '70+'
        END AS age_group,
        COUNT(DISTINCT ch.ID_client) AS clients_cnt,
        COUNT(*) AS operations_cnt,
        SUM(ch.check_sum) AS total_amount,
        AVG(ch.check_sum) AS avg_check,
        COUNT(*) * 1.0 / COUNT(DISTINCT ch.ID_client) AS avg_operations_per_client
    FROM v_checks ch
    LEFT JOIN customers c
        ON ch.ID_client = c.ID_client
    GROUP BY
        CONCAT(YEAR(ch.check_date), '-Q', QUARTER(ch.check_date)),
        CASE
            WHEN c.Age IS NULL THEN 'Unknown'
            WHEN c.Age < 10 THEN '0-9'
            WHEN c.Age BETWEEN 10 AND 19 THEN '10-19'
            WHEN c.Age BETWEEN 20 AND 29 THEN '20-29'
            WHEN c.Age BETWEEN 30 AND 39 THEN '30-39'
            WHEN c.Age BETWEEN 40 AND 49 THEN '40-49'
            WHEN c.Age BETWEEN 50 AND 59 THEN '50-59'
            WHEN c.Age BETWEEN 60 AND 69 THEN '60-69'
            ELSE '70+'
        END
) x
ORDER BY qtr_label, age_group;