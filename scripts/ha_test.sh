#!/bin/bash
# ============================================================
# IvorySQL 5.3 流复制集群 - 高可用测试脚本
# 用法: bash scripts/ha_test.sh [标签]
#   bash scripts/ha_test.sh                        # 全部非破坏性测试
#   bash scripts/ha_test.sh test_replication       # 仅流复制验证
#   bash scripts/ha_test.sh test_sync              # 仅数据同步测试
#   bash scripts/ha_test.sh test_standby_restart   # 仅备节点重启恢复
#   bash scripts/ha_test.sh test_lag               # 仅复制延迟监控
#   bash scripts/ha_test.sh test_stop_primary      # 仅停止主节点测试
#   bash scripts/ha_test.sh test_stop_standby      # 仅停止备节点测试
#   bash scripts/ha_test.sh test_start_primary     # 仅启动主节点测试
#   bash scripts/ha_test.sh test_start_standby     # 仅启动备节点测试
#   bash scripts/ha_test.sh test_failover          # 仅故障切换（破坏性，需确认）
#   bash scripts/ha_test.sh test_monitor           # 综合监控告警测试（Prometheus+Alertmanager）
# ============================================================

set -e
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_DIR="$(dirname "$SCRIPT_DIR")"
cd "$PROJECT_DIR"

REPORT_FILE="docs/高可用测试报告_$(date +%Y%m%d_%H%M%S).log"
TAGS="${1:-pre_check,test_replication,test_sync,test_standby_restart,test_lag,cleanup}"

echo "============================================================" | tee -a "$REPORT_FILE"
echo "IvorySQL 5.3 高可用测试" | tee -a "$REPORT_FILE"
echo "测试时间: $(date '+%Y-%m-%d %H:%M:%S')" | tee -a "$REPORT_FILE"
echo "测试标签: $TAGS" | tee -a "$REPORT_FILE"
echo "============================================================" | tee -a "$REPORT_FILE"

# ==================== 测试前状态检查 ====================
echo "" | tee -a "$REPORT_FILE"
echo ">>> 1. 测试前状态检查" | tee -a "$REPORT_FILE"
ansible-playbook playbooks/ha_test.yml --tags pre_check 2>&1 | tee -a "$REPORT_FILE"

# ==================== 流复制验证 ====================
if [[ "$TAGS" == *"test_replication"* ]] || [[ "$TAGS" == "all" ]]; then
  echo "" | tee -a "$REPORT_FILE"
  echo ">>> 2. 流复制状态验证" | tee -a "$REPORT_FILE"
  ansible-playbook playbooks/ha_test.yml --tags test_replication 2>&1 | tee -a "$REPORT_FILE"
fi

# ==================== 数据同步测试 ====================
if [[ "$TAGS" == *"test_sync"* ]] || [[ "$TAGS" == "all" ]]; then
  echo "" | tee -a "$REPORT_FILE"
  echo ">>> 3. 主备数据同步验证" | tee -a "$REPORT_FILE"
  ansible-playbook playbooks/ha_test.yml --tags test_sync 2>&1 | tee -a "$REPORT_FILE"
fi

# ==================== 备节点重启恢复 ====================
if [[ "$TAGS" == *"test_standby_restart"* ]] || [[ "$TAGS" == "all" ]]; then
  echo "" | tee -a "$REPORT_FILE"
  echo ">>> 4. 备节点重启恢复测试" | tee -a "$REPORT_FILE"
  ansible-playbook playbooks/ha_test.yml --tags test_standby_restart 2>&1 | tee -a "$REPORT_FILE"
fi

# ==================== 压力写与延迟监控 ====================
if [[ "$TAGS" == *"test_lag"* ]] || [[ "$TAGS" == "all" ]]; then
  echo "" | tee -a "$REPORT_FILE"
  echo ">>> 5. 压力写入与复制延迟监控" | tee -a "$REPORT_FILE"
  ansible-playbook playbooks/ha_test.yml --tags test_lag 2>&1 | tee -a "$REPORT_FILE"
fi

# ==================== 停止主节点测试 ====================
if [[ "$TAGS" == *"test_stop_primary"* ]]; then
  echo "" | tee -a "$REPORT_FILE"
  echo ">>> 6. 停止主节点测试" | tee -a "$REPORT_FILE"
  echo "⚠️  警告：此测试会停止主节点，但会自动重启恢复" | tee -a "$REPORT_FILE"
  ansible-playbook playbooks/ha_test.yml --tags test_stop_primary 2>&1 | tee -a "$REPORT_FILE"
fi

# ==================== 停止备节点测试 ====================
if [[ "$TAGS" == *"test_stop_standby"* ]]; then
  echo "" | tee -a "$REPORT_FILE"
  echo ">>> 7. 停止备节点测试" | tee -a "$REPORT_FILE"
  ansible-playbook playbooks/ha_test.yml --tags test_stop_standby 2>&1 | tee -a "$REPORT_FILE"
fi

# ==================== 启动主节点测试 ====================
if [[ "$TAGS" == *"test_start_primary"* ]]; then
  echo "" | tee -a "$REPORT_FILE"
  echo ">>> 8. 启动主节点测试（冷启动恢复验证）" | tee -a "$REPORT_FILE"
  echo "⚠️  警告：此测试会先停止再启动主节点" | tee -a "$REPORT_FILE"
  ansible-playbook playbooks/ha_test.yml --tags test_start_primary 2>&1 | tee -a "$REPORT_FILE"
fi

# ==================== 启动备节点测试 ====================
if [[ "$TAGS" == *"test_start_standby"* ]]; then
  echo "" | tee -a "$REPORT_FILE"
  echo ">>> 9. 启动备节点测试（冷启动恢复验证）" | tee -a "$REPORT_FILE"
  echo "⚠️  警告：此测试会先停止再启动备节点" | tee -a "$REPORT_FILE"
  ansible-playbook playbooks/ha_test.yml --tags test_start_standby 2>&1 | tee -a "$REPORT_FILE"
fi

# ==================== 手动故障切换 ====================
if [[ "$TAGS" == *"test_failover"* ]]; then
  echo "" | tee -a "$REPORT_FILE"
  echo ">>> 10. 手动故障切换测试（备节点提升）" | tee -a "$REPORT_FILE"
  echo "⚠️  警告：此测试会停止主节点并提升备节点，属破坏性测试" | tee -a "$REPORT_FILE"
  read -p "确认执行故障切换测试？(输入 yes 继续): " confirm
  if [[ "$confirm" != "yes" ]]; then
    echo "已取消故障切换测试" | tee -a "$REPORT_FILE"
  else
    ansible-playbook playbooks/ha_test.yml --tags test_failover 2>&1 | tee -a "$REPORT_FILE"
    echo "" | tee -a "$REPORT_FILE"
    echo ">>> 故障切换后恢复集群拓扑" | tee -a "$REPORT_FILE"
    echo "正在重启原主节点并重建备节点..." | tee -a "$REPORT_FILE"
    ansible ivorysql_primary -m shell -a "su - ivorysql -c '/usr/ivory-5/bin/pg_ctl -D /usr/ivory-5/data -l /usr/ivory-5/log/ivorysql.log start'" -b 2>&1 | tee -a "$REPORT_FILE"
    ansible-playbook playbooks/deploy_cluster.yml --tags standby 2>&1 | tee -a "$REPORT_FILE"
  fi
fi

# ==================== 综合监控+HA 测试（Prometheus + Alertmanager） ====================
if [[ "$TAGS" == *"test_monitor"* ]]; then
  echo "" | tee -a "$REPORT_FILE"
  echo "============================================================" | tee -a "$REPORT_FILE"
  echo "综合监控 + 高可用测试" | tee -a "$REPORT_FILE"
  echo "包含: Prometheus 告警检测 + Alertmanager 告警路由验证" | tee -a "$REPORT_FILE"
  echo "============================================================" | tee -a "$REPORT_FILE"

  echo "" | tee -a "$REPORT_FILE"
  echo ">>> 12. 监控-停止主节点 / 查看告警 / 恢复" | tee -a "$REPORT_FILE"
  ansible-playbook playbooks/ha_monitor_test.yml --tags ha_monitor_stop_primary,ha_monitor_recover_primary 2>&1 | tee -a "$REPORT_FILE"

  echo "" | tee -a "$REPORT_FILE"
  echo ">>> 13. 监控-停止备节点 / 查看告警 / 恢复" | tee -a "$REPORT_FILE"
  ansible-playbook playbooks/ha_monitor_test.yml --tags ha_monitor_stop_standby,ha_monitor_recover_standby 2>&1 | tee -a "$REPORT_FILE"

  echo "" | tee -a "$REPORT_FILE"
  echo ">>> 14. 监控-主备切换 / 查看切换期间告警" | tee -a "$REPORT_FILE"
  echo "⚠️  警告：此测试将执行主备角色切换，属于破坏性测试" | tee -a "$REPORT_FILE"
  read -p "确认执行主备切换监控测试？(输入 yes 继续): " confirm
  if [[ "$confirm" != "yes" ]]; then
    echo "已取消主备切换监控测试" | tee -a "$REPORT_FILE"
  else
    ansible-playbook playbooks/ha_monitor_test.yml --tags ha_monitor_switchover 2>&1 | tee -a "$REPORT_FILE"
    echo "" | tee -a "$REPORT_FILE"
    echo ">>> 主备切换后恢复集群拓扑" | tee -a "$REPORT_FILE"
    echo "正在重启原主节点并重建备节点..." | tee -a "$REPORT_FILE"
    ansible ivorysql_primary -m shell -a "su - ivorysql -c '/usr/ivory-5/bin/pg_ctl -D /usr/ivory-5/data -l /usr/ivory-5/log/ivorysql.log start'" -b 2>&1 | tee -a "$REPORT_FILE"
    ansible-playbook playbooks/deploy_cluster.yml --tags standby 2>&1 | tee -a "$REPORT_FILE"
  fi
fi

# ==================== 清理测试数据 ====================
if [[ "$TAGS" == *"cleanup"* ]] || [[ "$TAGS" == "all" ]]; then
  echo "" | tee -a "$REPORT_FILE"
  echo ">>> 11. 清理测试数据" | tee -a "$REPORT_FILE"
  ansible-playbook playbooks/ha_test.yml --tags cleanup 2>&1 | tee -a "$REPORT_FILE"
fi

echo "" | tee -a "$REPORT_FILE"
echo "============================================================" | tee -a "$REPORT_FILE"
echo "高可用测试完成" | tee -a "$REPORT_FILE"
echo "测试报告: $REPORT_FILE" | tee -a "$REPORT_FILE"
echo "============================================================" | tee -a "$REPORT_FILE"
