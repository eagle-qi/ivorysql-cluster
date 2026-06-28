-- fixup: 继续执行步骤 11 及后续
\set ON_ERROR_STOP on

\echo '>>> 步骤 11/16: 制造死元组（膨胀测试）'
-- 先删子表再删父表
DELETE FROM test_app.payments WHERE order_id IN (SELECT id FROM test_app.orders WHERE status = 'cancelled');
DELETE FROM test_app.order_items WHERE order_id IN (SELECT id FROM test_app.orders WHERE status = 'cancelled');
DELETE FROM test_app.orders WHERE status = 'cancelled';
DELETE FROM test_logs.access_logs WHERE id % 3 = 0;
DELETE FROM test_logs.error_logs WHERE occurred_at < NOW() - INTERVAL '5 days';

-- 更新制造更多死元组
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

\echo '>>> 步骤 13/16: 生成查询负载'
-- 全表扫描
SELECT COUNT(*) FROM test_logs.error_logs WHERE error_code = 'ERR00001';
SELECT COUNT(*) FROM test_logs.error_logs WHERE error_code = 'ERR50000';
SELECT severity, COUNT(*) FROM test_logs.error_logs GROUP BY severity;

-- 索引扫描
SELECT * FROM test_app.orders WHERE customer_id = 500;
SELECT * FROM test_app.orders WHERE order_date > NOW() - INTERVAL '30 days';
SELECT * FROM test_logs.access_logs WHERE user_id = 100;

-- JOIN 查询
SELECT c.name, COUNT(o.id), SUM(o.amount)
FROM test_app.customers c
JOIN test_app.orders o ON c.id = o.customer_id
GROUP BY c.id, c.name
HAVING COUNT(o.id) > 5
ORDER BY SUM(o.amount) DESC
LIMIT 20;

-- 事务回滚
BEGIN;
UPDATE test_app.orders SET amount = amount * 1.5 WHERE id BETWEEN 1 AND 10;
ROLLBACK;

BEGIN;
DELETE FROM test_logs.access_logs WHERE id < 50 AND id NOT IN (SELECT order_id FROM test_app.order_items);
ROLLBACK;

-- PK 扫描
SELECT * FROM test_app.orders WHERE id = 5000;
SELECT * FROM test_app.orders WHERE id = 8000;
SELECT * FROM test_app.customers WHERE id = 100;

\echo '>>> 步骤 14/16: 创试 Prepared Transaction (2PC)'
DO $$
BEGIN
    EXECUTE 'BEGIN';
    EXECUTE 'INSERT INTO test_logs.access_logs (user_id, action, target, ip_address)
             VALUES (1, ''test_2pc'', ''/test'', ''127.0.0.1''::INET)';
    EXECUTE 'PREPARE TRANSACTION ''test_2pc_txn''';
    RAISE NOTICE '2PC prepared transaction created';
EXCEPTION WHEN OTHERS THEN
    RAISE NOTICE '2PC not supported (expected): %', SQLERRM;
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
    RAISE NOTICE 'pg_stat_statements OK';
EXCEPTION WHEN OTHERS THEN
    RAISE NOTICE 'pg_stat_statements 安装失败: %', SQLERRM;
END $$;

\echo '============================================='
\echo '>>> 测试数据修复完毕！'
\echo '============================================='
