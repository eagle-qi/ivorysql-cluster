#!/bin/bash
# ============================================================
# IvorySQL 5.3 集群 - 应急处理脚本
# 用法: bash scripts/emergency.sh [动作]
#   bash scripts/emergency.sh status           # 查看集群状态
#   bash scripts/emergency.sh promote          # 备节点提升为主
#   bash scripts/emergency.sh rebuild_standby  # 重建备节点
#   bash scripts/emergency.sh restart_primary  # 重启主节点
#   bash scripts/emergency.sh restart_standby  # 重启备节点
#   bash scripts/emergency.sh health_check     # 健康检查
# ============================================================

set -e
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_DIR="$(dirname "$SCRIPT_DIR")"
cd "$PROJECT_DIR"

PRIMARY_HOST="$(grep -A1 '\[ivorysql_primary\]' inventory.ini | tail -1 | awk '{print $1}')"
STANDBY_HOST="$(grep -A1 '\[ivorysql_standby\]' inventory.ini | tail -1 | awk '{print $1}')"
MONITOR_HOST="$(grep -A1 '\[monitor\]' inventory.ini | tail -1 | awk '{print $1}')"

ACTION="${1:-status}"
BIN_DIR="/usr/ivory-5/bin"
DATA_DIR="/usr/ivory-5/data"
LOG_DIR="/usr/ivory-5/log"

show_status() {
  echo "============================================================"
  echo "IvorySQL 5.3 集群状态"
  echo "时间: $(date '+%Y-%m-%d %H:%M:%S')"
  echo "============================================================"

  echo ""
  echo "--- 主节点 ($PRIMARY_HOST) ---"
  ansible ivorysql_primary -m shell -a "
    echo 'Process:'; ps -ef | grep postgres | grep -v grep | head -5
    echo 'Streaming Replication:'
    su - ivorysql -c '$BIN_DIR/psql -U ivorysql -p 5432 -d ivorysql -c \"SELECT pid,application_name,client_addr,state,sync_state,write_lag,flush_lag,replay_lag FROM pg_stat_replication\"'
  " 2>/dev/null

  echo ""
  echo "--- 备节点 ($STANDBY_HOST) ---"
  ansible ivorysql_standby -m shell -a "
    echo 'Process:'; ps -ef | grep postgres | grep -v grep | head -5
    echo 'Recovery Status:'
    su - ivorysql -c '$BIN_DIR/psql -U ivorysql -p 5432 -d ivorysql -c \"SELECT pg_is_in_recovery()\"'
  " 2>/dev/null
}

promote_standby() {
  echo "============================================================"
  echo "!!! 提升备节点为主节点 !!!"
  echo "============================================================"
  echo "警告：此操作会使备节点脱离流复制，成为独立主节点"
  echo "请在确认主节点已完全故障后执行"
  echo ""
  read -p "确认执行? (输入 yes 继续): " confirm
  if [[ "$confirm" != "yes" ]]; then
    echo "已取消"
    exit 0
  fi

  echo "正在提升备节点..."
  ansible ivorysql_standby -m shell -a "
    su - ivorysql -c '$BIN_DIR/pg_ctl -D $DATA_DIR promote'
    sleep 3
    su - ivorysql -c '$BIN_DIR/psql -U ivorysql -p 5432 -d ivorysql -c \"SELECT pg_is_in_recovery()\"'
  " -b
  echo "备节点提升完成，现在可以接受写操作"
}

rebuild_standby() {
  echo "============================================================"
  echo "重建备节点 (从主节点重新 pg_basebackup)"
  echo "============================================================"
  echo "警告：此操作会清空备节点数据并重新复制"
  echo ""
  read -p "确认执行? (输入 yes 继续): " confirm
  if [[ "$confirm" != "yes" ]]; then
    echo "已取消"
    exit 0
  fi

  echo "停止备节点..."
  ansible ivorysql_standby -m shell -a "
    su - ivorysql -c '$BIN_DIR/pg_ctl -D $DATA_DIR -m fast stop' || true
  " -b

  echo "清空并重建..."
  ansible-playbook playbooks/deploy_cluster.yml --tags standby
  echo "备节点重建完成"
}

restart_primary() {
  echo "重启主节点..."
  ansible ivorysql_primary -m shell -a "
    su - ivorysql -c '$BIN_DIR/pg_ctl -D $DATA_DIR -l $LOG_DIR/ivorysql.log restart'
  " -b
  echo "主节点重启完成"
}

restart_standby() {
  echo "重启备节点..."
  ansible ivorysql_standby -m shell -a "
    su - ivorysql -c '$BIN_DIR/pg_ctl -D $DATA_DIR -l $LOG_DIR/ivorysql.log restart'
  " -b
  echo "备节点重启完成"
}

health_check() {
  echo "============================================================"
  echo "IvorySQL 集群健康检查"
  echo "时间: $(date '+%Y-%m-%d %H:%M:%S')"
  echo "============================================================"

  # 检查主节点
  echo ""
  echo "[主节点连通性]"
  if ansible ivorysql_primary -m ping -o 2>/dev/null | grep -q SUCCESS; then
    echo "  ✅ 主节点 ($PRIMARY_HOST) 可达"

    # 检查 PostgreSQL 进程
    PG_RUNNING=$(ansible ivorysql_primary -m shell -a "
      ps -ef | grep 'postgres' | grep -v grep | wc -l
    " 2>/dev/null | tail -1 | grep -o '[0-9]*')
    if [[ "$PG_RUNNING" -gt 0 ]]; then
      echo "  ✅ PostgreSQL 进程运行中 (进程数: $PG_RUNNING)"
    else
      echo "  ❌ PostgreSQL 进程未运行"
    fi

    # 检查流复制
    WAL_SENDER=$(ansible ivorysql_primary -m shell -a "
      ps -ef | grep 'walsender' | grep -v grep | wc -l
    " 2>/dev/null | tail -1 | grep -o '[0-9]*')
    echo "  ℹ️  WAL Sender 进程数: ${WAL_SENDER:-0}"
  else
    echo "  ❌ 主节点不可达"
  fi

  # 检查备节点
  echo ""
  echo "[备节点连通性]"
  if ansible ivorysql_standby -m ping -o 2>/dev/null | grep -q SUCCESS; then
    echo "  ✅ 备节点 ($STANDBY_HOST) 可达"

    PG_RUNNING=$(ansible ivorysql_standby -m shell -a "
      ps -ef | grep 'postgres' | grep -v grep | wc -l
    " 2>/dev/null | tail -1 | grep -o '[0-9]*')
    if [[ "$PG_RUNNING" -gt 0 ]]; then
      echo "  ✅ PostgreSQL 进程运行中 (进程数: $PG_RUNNING)"
    else
      echo "  ❌ PostgreSQL 进程未运行"
    fi

    # 备节点恢复状态
    IN_RECOVERY=$(ansible ivorysql_standby -m shell -a "
      su - ivorysql -c '$BIN_DIR/psql -U ivorysql -p 5432 -d ivorysql -t -c \"SELECT pg_is_in_recovery()\"'
    " 2>/dev/null | tail -1 | tr -d '[:space:]')
    if [[ "$IN_RECOVERY" == "t" ]]; then
      echo "  ✅ 备节点处于恢复模式（正常）"
    else
      echo "  ⚠️  备节点不在恢复模式"
    fi
  else
    echo "  ❌ 备节点不可达"
  fi

  # 检查监控
  echo ""
  echo "[监控平台]"
  if ansible monitor -m ping -o 2>/dev/null | grep -q SUCCESS; then
    echo "  ✅ 监控主机 ($MONITOR_HOST) 可达"
  else
    echo "  ❌ 监控主机不可达"
  fi

  echo ""
  echo "============================================================"
}

# 主入口
case "$ACTION" in
  status)
    show_status
    ;;
  promote)
    promote_standby
    ;;
  rebuild_standby)
    rebuild_standby
    ;;
  restart_primary)
    restart_primary
    ;;
  restart_standby)
    restart_standby
    ;;
  health_check)
    health_check
    ;;
  *)
    echo "用法: bash scripts/emergency.sh [status|promote|rebuild_standby|restart_primary|restart_standby|health_check]"
    exit 1
    ;;
esac
