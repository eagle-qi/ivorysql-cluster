-- ============================================================
-- postgresql-ops skill 全量测试数据生成脚本
-- 覆盖 16 大类 55+ 检查项
-- 在 192.168.1.201 (Primary) 上执行
-- ============================================================

\set ON_ERROR_STOP on
\echo '>>> 步骤 1/16: 创建测试 Schema'
CREATE SCHEMA IF NOT EXISTS test_app;
CREATE SCHEMA IF NOT EXISTS test_logs;
CREATE SCHEMA IF NOT EXISTS test_archive;

\echo '>>> 步骤 2/16: 创建业务表结构（含外键、约束、索引）'
-- 客户表
CREATE TABLE test_app.customers (
    id SERIAL PRIMARY KEY,
    name VARCHAR(200) NOT NULL,
    email VARCHAR(200),
    phone VARCHAR(50),
    created_at TIMESTAMP DEFAULT NOW(),
    updated_at TIMESTAMP DEFAULT NOW()
);

-- 订单表（大表，有重复索引用于索引分析）
CREATE TABLE test_app.orders (
    id SERIAL PRIMARY KEY,
    customer_id INTEGER NOT NULL,
    order_date TIMESTAMP DEFAULT NOW(),
    amount NUMERIC(12,2) NOT NULL,
    status VARCHAR(20) DEFAULT 'pending',
    notes TEXT
);
CREATE INDEX idx_orders_customer ON test_app.orders(customer_id);
CREATE INDEX idx_orders_date ON test_app.orders(order_date);
CREATE INDEX idx_orders_status ON test_app.orders(status);
-- 重复索引（用于 duplicate_indexes 检测）
CREATE INDEX idx_orders_customer_dup ON test_app.orders(customer_id);
CREATE INDEX idx_orders_amount_dup ON test_app.orders(amount, status);
CREATE INDEX idx_orders_amount_status ON test_app.orders(amount, status);

-- 订单明细（外键关系，用于 table_relationships）
CREATE TABLE test_app.order_items (
    id SERIAL PRIMARY KEY,
    order_id INTEGER REFERENCES test_app.orders(id),
    product_name VARCHAR(200) NOT NULL,
    quantity INTEGER DEFAULT 1,
    price NUMERIC(12,2) NOT NULL,
    discount NUMERIC(5,2) DEFAULT 0
);
CREATE INDEX idx_items_order ON test_app.order_items(order_id);

-- 支付记录（用于表活动分析 + 外键）
CREATE TABLE test_app.payments (
    id SERIAL PRIMARY KEY,
    order_id INTEGER REFERENCES test_app.orders(id),
    payment_method VARCHAR(50),
    amount NUMERIC(12,2),
    paid_at TIMESTAMP DEFAULT NOW()
);

\echo '>>> 步骤 3/16: 创建日志表（膨胀测试 + 全表扫描）'
CREATE TABLE test_logs.access_logs (
    id SERIAL PRIMARY KEY,
    user_id INTEGER NOT NULL,
    action VARCHAR(50),
    target VARCHAR(200),
    ip_address INET,
    user_agent TEXT,
    created_at TIMESTAMP DEFAULT NOW()
);
CREATE INDEX idx_logs_user ON test_logs.access_logs(user_id);
CREATE INDEX idx_logs_action ON test_logs.access_logs(action);
-- 未使用的索引
CREATE INDEX idx_logs_ip_unused ON test_logs.access_logs(ip_address);

-- 错误日志（无索引列用于全表扫描检测）
CREATE TABLE test_logs.error_logs (
    id SERIAL PRIMARY KEY,
    error_code VARCHAR(10),
    error_message TEXT,
    stack_trace TEXT,
    severity VARCHAR(10) DEFAULT 'ERROR',
    module VARCHAR(100),
    occurred_at TIMESTAMP DEFAULT NOW()
);
-- 故意不在 error_code 上建索引，触发全表扫描

\echo '>>> 步骤 4/16: 创建归档表（序列耗尽测试）'
CREATE TABLE test_archive.batch_jobs (
    id SERIAL PRIMARY KEY,
    batch_id BIGINT NOT NULL,
    job_name VARCHAR(200),
    started_at TIMESTAMP,
    finished_at TIMESTAMP,
    status VARCHAR(20),
    rows_processed BIGINT DEFAULT 0,
    error_count INTEGER DEFAULT 0
);
CREATE INDEX idx_batch_status ON test_archive.batch_jobs(status);

-- 接近耗尽的序列
CREATE SEQUENCE test_archive.job_seq START 2147483600;

\echo '>>> 步骤 5/16: 插入客户数据'
INSERT INTO test_app.customers (name, email, phone)
SELECT
    'Customer_' || i,
    'customer' || i || '@test.com',
    '+86-' || (13000000000 + i)::TEXT
FROM generate_series(1, 1000) i;

\echo '>>> 步骤 6/16: 插入订单数据 (10,000 行)'
INSERT INTO test_app.orders (customer_id, order_date, amount, status, notes)
SELECT
    (random() * 999 + 1)::INT,
    NOW() - (random() * 90 || ' days')::INTERVAL,
    (random() * 10000 + 100)::NUMERIC(12,2),
    CASE (random() * 4)::INT
        WHEN 0 THEN 'pending'
        WHEN 1 THEN 'confirmed'
        WHEN 2 THEN 'shipped'
        WHEN 3 THEN 'delivered'
        ELSE 'cancelled'
    END,
    CASE WHEN random() > 0.7 THEN 'VIP order' ELSE NULL END
FROM generate_series(1, 10000) i;

\echo '>>> 步骤 7/16: 插入订单明细 (50,000 行)'
INSERT INTO test_app.order_items (order_id, product_name, quantity, price, discount)
SELECT
    (random() * 9999 + 1)::INT,
    'Product_' || (random() * 200)::INT,
    (random() * 10 + 1)::INT,
    (random() * 500 + 10)::NUMERIC(12,2),
    (random() * 30)::NUMERIC(5,2)
FROM generate_series(1, 50000) i;

\echo '>>> 步骤 8/16: 插入支付数据 (8,000 行)'
INSERT INTO test_app.payments (order_id, payment_method, amount, paid_at)
SELECT
    o.id,
    CASE (random() * 3)::INT
        WHEN 0 THEN 'credit_card'
        WHEN 1 THEN 'alipay'
        WHEN 2 THEN 'wechat'
        ELSE 'bank_transfer'
    END,
    o.amount,
    o.order_date + (random() * 5 || ' minutes')::INTERVAL
FROM test_app.orders o
WHERE o.status IN ('confirmed', 'shipped', 'delivered')
LIMIT 8000;

\echo '>>> 步骤 9/16: 插入访问日志 (20,000 行)'
INSERT INTO test_logs.access_logs (user_id, action, target, ip_address, user_agent)
SELECT
    (random() * 500 + 1)::INT,
    CASE (random() * 6)::INT
        WHEN 0 THEN 'login'
        WHEN 1 THEN 'logout'
        WHEN 2 THEN 'view'
        WHEN 3 THEN 'edit'
        WHEN 4 THEN 'delete'
        ELSE 'search'
    END,
    '/api/' || CASE (random() * 3)::INT
        WHEN 0 THEN 'users/'
        WHEN 1 THEN 'orders/'
        ELSE 'products/'
    END || (random() * 1000)::INT,
    ('192.168.' || (random() * 255)::INT || '.' || (random() * 255)::INT)::INET,
    'Mozilla/5.0 TestBrowser/' || (random() * 100)::INT
FROM generate_series(1, 20000) i;

\echo '>>> 步骤 10/16: 插入错误日志 (5,000 行)'
INSERT INTO test_logs.error_logs (error_code, error_message, stack_trace, severity, module, occurred_at)
SELECT
    'ERR' || LPAD((random() * 99999)::INT::TEXT, 5, '0'),
    CASE (random() * 4)::INT
        WHEN 0 THEN 'Database connection timeout'
        WHEN 1 THEN 'Null pointer exception at service layer'
        WHEN 2 THEN 'Validation failed for input parameter'
        WHEN 3 THEN 'Resource not found'
        ELSE 'Internal server error'
    END,
    repeat('at com.test.app.', (random() * 5 + 1)::INT) || 'method(line)',
    CASE WHEN random() > 0.7 THEN 'FATAL' WHEN random() > 0.3 THEN 'ERROR' ELSE 'WARN' END,
    CASE (random() * 5)::INT
        WHEN 0 THEN 'AuthService'
        WHEN 1 THEN 'OrderService'
        WHEN 2 THEN 'PaymentService'
        WHEN 3 THEN 'UserService'
        ELSE 'ProductService'
    END,
    NOW() - (random() * 7 || ' days')::INTERVAL
FROM generate_series(1, 5000) i;

\echo '>>> 步骤 10b: 插入归档任务数据'
INSERT INTO test_archive.batch_jobs (batch_id, job_name, started_at, finished_at, status, rows_processed, error_count)
SELECT
    i,
    'BatchJob_' || i,
    NOW() - (random() * 30 || ' days')::INTERVAL,
    CASE WHEN random() > 0.2
        THEN NOW() - (random() * 29 || ' days')::INTERVAL
        ELSE NULL
    END,
    CASE WHEN random() > 0.3 THEN 'completed' WHEN random() > 0.15 THEN 'running' ELSE 'failed' END,
    (random() * 1000000)::BIGINT,
    (random() * 10)::INT
FROM generate_series(1, 500) i;

\echo '>>> 步骤 11/16: 制造死元组（膨胀测试）'
-- 先删子表再删父表，避免外键冲突
DELETE FROM test_app.payments WHERE order_id IN (SELECT id FROM test_app.orders WHERE status = 'cancelled');
DELETE FROM test_app.order_items WHERE order_id IN (SELECT id FROM test_app.orders WHERE status = 'cancelled');
DELETE FROM test_app.orders WHERE status = 'cancelled';
-- 删除约 1/3 的行产生死元组
DELETE FROM test_logs.access_logs WHERE id % 3 = 0;
-- 删除一些老错误日志
DELETE FROM test_logs.error_logs WHERE occurred_at < NOW() - INTERVAL '5 days';

-- 更新制造更多死元组（避免触碰被外键引用的行）
UPDATE test_app.orders SET amount = amount * 1.01 WHERE id % 10 = 0 AND status != 'cancelled';
UPDATE test_logs.access_logs SET action = 'modified' WHERE id % 7 = 0;

\echo '>>> 步骤 12/16: 创建用户函数（函数性能测试）'
CREATE OR REPLACE FUNCTION test_app.get_order_total(p_customer_id INTEGER)
RETURNS NUMERIC AS $$
DECLARE
    total NUMERIC;
BEGIN
    SELECT COALESCE(SUM(oi.quantity * oi.price - oi.discount), 0)
    INTO total
    FROM test_app.order_items oi
    JOIN test_app.orders o ON oi.order_id = o.id
    WHERE o.customer_id = p_customer_id;
    RETURN total;
END;
$$ LANGUAGE plpgsql;

CREATE OR REPLACE FUNCTION test_app.get_top_customers(p_limit INTEGER DEFAULT 10)
RETURNS TABLE(customer_name VARCHAR, total_amount NUMERIC, order_count BIGINT) AS $$
BEGIN
    RETURN QUERY
    SELECT c.name, SUM(o.amount)::NUMERIC, COUNT(o.id)
    FROM test_app.customers c
    JOIN test_app.orders o ON c.id = o.customer_id
    GROUP BY c.id, c.name
    ORDER BY SUM(o.amount) DESC
    LIMIT p_limit;
END;
$$ LANGUAGE plpgsql;

CREATE OR REPLACE FUNCTION test_logs.count_errors_by_module(p_days INTEGER DEFAULT 7)
RETURNS TABLE(module VARCHAR, error_count BIGINT) AS $$
BEGIN
    RETURN QUERY
    SELECT el.module, COUNT(*)::BIGINT
    FROM test_logs.error_logs el
    WHERE el.occurred_at > NOW() - (p_days || ' days')::INTERVAL
    GROUP BY el.module
    ORDER BY COUNT(*) DESC;
END;
$$ LANGUAGE plpgsql;

-- 执行函数多次填充统计
SELECT test_app.get_order_total(i) FROM generate_series(1, 200) i;
SELECT test_app.get_top_customers(20);
SELECT test_logs.count_errors_by_module(7);
SELECT test_logs.count_errors_by_module(30);

\echo '>>> 步骤 13/16: 生成查询负载（全表扫描 + 索引扫描 + 事务回滚）'
-- 全表扫描（error_code 无索引）
SELECT COUNT(*) FROM test_logs.error_logs WHERE error_code = 'ERR00001';
SELECT COUNT(*) FROM test_logs.error_logs WHERE error_code = 'ERR50000';
SELECT severity, COUNT(*) FROM test_logs.error_logs GROUP BY severity;

-- 索引扫描
SELECT * FROM test_app.orders WHERE customer_id = 500;
SELECT * FROM test_app.orders WHERE order_date > NOW() - INTERVAL '30 days';
SELECT * FROM test_logs.access_logs WHERE user_id = 100;

-- JOIN 查询产生一些 I/O
SELECT c.name, COUNT(o.id), SUM(o.amount)
FROM test_app.customers c
JOIN test_app.orders o ON c.id = o.customer_id
GROUP BY c.id, c.name
HAVING COUNT(o.id) > 5
ORDER BY SUM(o.amount) DESC
LIMIT 20;

-- 事务回滚（填充 rollback_rate）
BEGIN;
UPDATE test_app.orders SET amount = amount * 1.5 WHERE id BETWEEN 1 AND 10;
ROLLBACK;

BEGIN;
DELETE FROM test_logs.access_logs WHERE id < 50;
ROLLBACK;

-- 查询 PK（填充 PK 扫描计数）
SELECT * FROM test_app.orders WHERE id = 5000;
SELECT * FROM test_app.orders WHERE id = 8000;
SELECT * FROM test_app.customers WHERE id = 100;

\echo '>>> 步骤 14/16: 创建 Prepared Transaction (2PC)'
-- 尝试创建 2PC 事务（可能因配置不支持而失败，但不影响后续测试）
DO $$
BEGIN
    EXECUTE 'BEGIN';
    EXECUTE 'INSERT INTO test_logs.access_logs (user_id, action, target, ip_address)
             VALUES (1, ''test_2pc'', ''/test'', ''127.0.0.1''::INET)';
    EXECUTE 'PREPARE TRANSACTION ''test_2pc_txn''';
EXCEPTION WHEN OTHERS THEN
    RAISE NOTICE '2PC not supported: %', SQLERRM;
END $$;

\echo '>>> 步骤 15/16: 收集统计信息'
ANALYZE test_app.customers;
ANALYZE test_app.orders;
ANALYZE test_app.order_items;
ANALYZE test_app.payments;
ANALYZE test_logs.access_logs;
ANALYZE test_logs.error_logs;
ANALYZE test_archive.batch_jobs;

\echo '>>> 步骤 16/16: 尝试安装 pg_stat_statements'
DO $$
BEGIN
    EXECUTE 'CREATE EXTENSION IF NOT EXISTS pg_stat_statements';
    RAISE NOTICE 'pg_stat_statements 已安装或已存在';
EXCEPTION WHEN OTHERS THEN
    RAISE NOTICE 'pg_stat_statements 安装失败（需先修改 shared_preload_libraries）: %', SQLERRM;
END $$;

\echo '============================================='
\echo '>>> 测试数据生成完毕！'
\echo '============================================='
