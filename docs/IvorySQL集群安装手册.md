# IvorySQL 5.3 流复制集群安装手册

> **版本**: v1.4  
> **日期**: 2026-06-14  
> **适用环境**: BigCloud Enterprise Linux 8.6 / RHEL 8 / CentOS 8  
> **部署方式**: Ansible 一键自动化部署  

### 变更记录

| 版本 | 日期 | 变更内容 |
|------|------|----------|
| v1.4 | 2026-06-14 | 新增双 postgres_exporter（主备独立采集）；新增综合监控+HA测试 Playbook；增强监控验证章节 |
| v1.3 | 2026-06-14 | 新增 Alertmanager 容器 + 10 条告警规则；新增 Grafana Dashboard 自动部署（PostgreSQL Overview ID 9628 + PostgreSQL Database ID 24298）；修复 postgres_exporter 密码认证（key=value→URL 编码）和 stat_bgwriter collector 兼容性问题 |
| v1.1 | 2026-06-14 | 修复 `become_user` 在 shell 模块下不生效的问题，改用 `su - ivorysql -c` 方式；修复 yum 包名 `ivorysql5-5.3` → `ivorysql5`；修复 handler 跨 role 不可用问题；修复 ansible.cfg callback 兼容性 |
| v1.0 | 2026-06-14 | 初始版本 |

---

## 目录

1. [架构概览](#1-架构概览)
2. [环境要求](#2-环境要求)
3. [文件清单](#3-文件清单)
4. [参数配置说明](#4-参数配置说明)
5. [一键部署步骤](#5-一键部署步骤)
6. [分步部署说明](#6-分步部署说明)
7. [部署验证](#7-部署验证)
8. [监控平台使用](#8-监控平台使用)
9. [日常运维命令](#9-日常运维命令)
10. [常见问题排查](#10-常见问题排查)
11. [环境复用指南](#11-环境复用指南)

---

## 1. 架构概览

### 1.1 集群拓扑

```
┌──────────────────────────────────────────────────────────┐
│                    IvorySQL 5.3 流复制集群                │
├──────────────────────────────────────────────────────────┤
│                                                          │
│  ┌─────────────────┐         流复制         ┌─────────────────┐
│  │  主节点 (Primary) │ ◄────────────────── │  备节点 (Standby) │
│  │  192.168.1.201   │ ──────────────────► │  192.168.1.202   │
│  │  Port: 5432      │     WAL Streaming    │  Port: 5432      │
│  │  读写             │                      │  只读             │
│  └────────┬────────┘                      └────────┬────────┘
│           │                                        │
│           │              ┌─────────────────┐        │
│           └──────────────│  监控主机 (Monitor)├──────┘
│                          │  192.168.1.200   │
│                          │  Prometheus:9090 │
│                          │  Grafana:3000    │
│                          └─────────────────┘
└──────────────────────────────────────────────────────────┘
```

### 1.2 组件说明

| 组件 | 主机 | 端口 | 说明 |
|------|------|------|------|
| IvorySQL Primary | 192.168.1.201 | 5432 | 主数据库节点，处理读写请求 |
| IvorySQL Standby | 192.168.1.202 | 5432 | 备数据库节点，通过流复制同步，仅读 |
| Prometheus | 192.168.1.200 | 9090 | 指标采集和存储 |
| Grafana | 192.168.1.200 | 3000 | 可视化监控面板 |
| Alertmanager | 192.168.1.200 | 9093 | 告警管理与路由 |
| Node Exporter | 192.168.1.200 | 9100 | 主机指标采集 |
| Postgres Exporter (Primary) | 192.168.1.200 | 9187 | 主节点数据库指标采集 |
| Postgres Exporter (Standby) | 192.168.1.200 | 9188 | 备节点数据库指标采集 |

### 1.3 安转路径

```
/usr/ivory-5/                    # IvorySQL 安装根目录
├── bin/                         # 二进制文件 (psql, pg_ctl, initdb...)
├── data/                        # 数据目录 (PGDATA)
├── log/                         # 日志目录
└── lib/                         # 库文件
```

---

## 2. 环境要求

### 2.1 硬件要求

| 资源 | 最低要求 | 推荐配置 |
|------|----------|----------|
| CPU | 2 核 | 4 核+ |
| 内存 | 4 GB | 8 GB+ |
| 磁盘 | 20 GB | 100 GB+ SSD |
| 网络 | 千兆 | 万兆 |

### 2.2 软件要求

| 软件 | 版本 | 说明 |
|------|------|------|
| 操作系统 | BCLinux 8.6 / RHEL 8 / CentOS 8 | x86_64 |
| Python（目标机） | >= 3.9 | Ansible 管理节点依赖 |
| Ansible（控制机） | >= 2.17 | macOS 上安装 |
| Docker CE | 最新稳定版 | 仅监控主机需要 |
| Docker Compose | v2.24+ | 仅监控主机需要 |

### 2.3 网络要求

- 所有节点之间网络互通
- 防火墙已关闭或已开放以下端口：
  - 5432 (IvorySQL)
  - 22 (SSH)
  - 9090 (Prometheus)
  - 3000 (Grafana)

---

## 3. 文件清单

```
ivorysql-cluster/
├── ansible.cfg                          # Ansible 主配置
├── inventory.ini                        # 主机清单（可在不同环境修改）
├── group_vars/
│   └── all.yml                          # 全局变量（关键参数，可复用时修改）
├── roles/
│   ├── ivorysql_common/                 # 通用角色（用户、YUM源、安装）
│   │   ├── tasks/main.yml
│   │   ├── handlers/main.yml
│   │   └── templates/ivorysql_env.sh.j2
│   ├── ivorysql_primary/                # 主节点角色
│   │   ├── tasks/main.yml
│   │   ├── handlers/main.yml
│   │   └── templates/
│   │       ├── postgresql.conf.j2       # 数据库配置模板
│   │       └── pg_hba.conf.j2           # 访问控制模板
│   ├── ivorysql_standby/                # 备节点角色
│   │   ├── tasks/main.yml
│   │   └── handlers/main.yml
│   └── monitor/                         # 监控角色
│       ├── tasks/main.yml
│       └── templates/
│           ├── docker-compose.yml.j2
│           ├── prometheus.yml.j2
│           └── grafana-datasources.yml.j2
├── playbooks/
│   ├── deploy_cluster.yml               # 一键部署剧本
│   ├── ha_test.yml                      # 高可用测试剧本
│   └── ha_monitor_test.yml              # 综合监控+HA测试剧本
├── scripts/
│   ├── ha_test.sh                       # 高可用测试 Shell 脚本
│   └── emergency.sh                     # 应急处理 Shell 脚本
└── docs/
    ├── IvorySQL集群安装手册.md           # 本文档
    ├── 高可用测试报告.md                 # 高可用测试报告模板
    └── 应急处理手册.md                   # 应急处理操作手册
```

---

## 4. 参数配置说明

### 4.1 主机清单配置 (`inventory.ini`)

```ini
[monitor]
# 修改为实际监控主机 IP
192.168.1.200

[ivorysql_primary]
# 修改为实际主节点 IP
192.168.1.201

[ivorysql_standby]
# 修改为实际备节点 IP
192.168.1.202

[all:vars]
ansible_user=root
ansible_password=oracle           # 修改为实际密码
```

### 4.2 全局变量配置 (`group_vars/all.yml`)

| 变量名 | 默认值 | 说明 |
|--------|--------|------|
| `primary_ip` | 192.168.1.201 | 主节点 IP |
| `standby_ip` | 192.168.1.202 | 备节点 IP |
| `monitor_ip` | 192.168.1.200 | 监控主机 IP |
| `ivorysql_port` | 5432 | 数据库端口 |
| `ivorysql_db_password` | IvorySQL@2026 | 数据库密码（**生产环境务必修改**） |
| `replication_password` | Replicator@2026 | 流复制密码（**生产环境务必修改**） |
| `synchronous_commit` | on | 同步复制开关 |
| `wal_keep_size` | 1024 | WAL 保留大小 (MB) |
| `max_wal_senders` | 10 | 最大 WAL 发送进程数 |

---

## 5. 一键部署步骤

### 5.1 前置条件检查

```bash
# 1. 确认控制机 Ansible 已安装
ansible --version

# 2. 确认目标主机连通性
cd /path/to/ivorysql-cluster
ansible all -m ping

# 3. 确认目标主机 Python 版本 >= 3.9
ansible all -m shell -a "python3 --version"
```

### 5.2 执行一键部署

```bash
# 完整部署（包括 IvorySQL 集群 + 监控平台）
ansible-playbook playbooks/deploy_cluster.yml 

# 仅部署 IvorySQL 集群（不含监控）
ansible-playbook playbooks/deploy_cluster.yml --skip-tags monitor

# 仅在已有集群上部署监控
ansible-playbook playbooks/deploy_cluster.yml --tags monitor

# 仅重置备节点（重新搭建流复制）
ansible-playbook playbooks/deploy_cluster.yml --tags standby
```

### 5.3 部署流程说明

执行 `deploy_cluster.yml` 后，Ansible 按以下顺序自动执行：

```
Step 1: 通用环境准备（主+备节点）
  ├── 关闭 SELinux
  ├── 关闭 firewalld
  ├── 创建 ivorysql 用户
  ├── 配置 YUM 源
  ├── 安装 IvorySQL 5.3 RPM 包
  ├── 设置目录权限
  └── 配置环境变量

Step 2: 部署主节点
  ├── 初始化数据库 (initdb)
  ├── 配置 postgresql.conf（流复制参数）
  ├── 配置 pg_hba.conf（访问控制）
  ├── 启动数据库服务
  └── 创建流复制用户和复制槽

Step 3: 部署备节点（搭建流复制）
  ├── 清空旧数据
  ├── 从主节点执行 pg_basebackup
  ├── 配置流复制参数
  └── 启动备节点数据库

Step 4: 验证集群状态
  └── 查询 pg_stat_replication 确认流复制正常

Step 5: 部署监控平台
  ├── 安装 Docker CE + Docker Compose
  ├── 部署 Prometheus + Grafana + Exporters
  └── 启动监控栈
```

预期执行时间：10-15 分钟（取决于网络速度和 yum 下载速度）

---

## 6. 分步部署说明

### 6.1 仅部署通用环境

```bash
ansible-playbook playbooks/deploy_cluster.yml --tags common
```

### 6.2 仅部署主节点

```bash
ansible-playbook playbooks/deploy_cluster.yml --tags common,primary
```

### 6.3 仅部署备节点

```bash
ansible-playbook playbooks/deploy_cluster.yml --tags common,standby
```

### 6.4 仅部署监控

```bash
ansible-playbook playbooks/deploy_cluster.yml --tags monitor
```

---

## 7. 部署验证

### 7.1 验证数据库服务

```bash
# 检查主节点
ansible ivorysql_primary -m shell -a "ps -ef | grep postgres | grep -v grep"

# 检查备节点
ansible ivorysql_standby -m shell -a "ps -ef | grep postgres | grep -v grep"
```

### 7.2 验证流复制状态

在主节点上执行：

```bash
ansible ivorysql_primary -m shell -a "su - ivorysql -c '/usr/ivory-5/bin/psql -U ivorysql -d ivorysql -c \"SELECT application_name,client_addr,state,sync_state,write_lsn,flush_lsn,replay_lsn FROM pg_stat_replication\"'"
```

预期输出：state 为 `streaming`，sync_state 为 `async` 或 `sync`。

### 7.3 验证数据同步

主节点创建测试数据：

```bash
ansible ivorysql_primary -m shell -a "su - ivorysql -c '/usr/ivory-5/bin/psql -U ivorysql -d ivorysql -c \"CREATE TABLE sync_test(id int, ts timestamp default now()); INSERT INTO sync_test(id) VALUES(1),(2),(3);\"'"
```

备节点查询验证：

```bash
ansible ivorysql_standby -m shell -a "su - ivorysql -c '/usr/ivory-5/bin/psql -U ivorysql -d ivorysql -c \"SELECT * FROM sync_test;\"'"
```

### 7.4 验证监控平台

**第一步：确认所有容器正常运行**

```bash
ansible monitor -m shell -a "docker ps --format '{% raw %}{{.Names}}{% endraw %} | {% raw %}{{.Status}}{% endraw %}'"
```

预期输出 6 个容器（全部 Up）：
```
prometheus              | Up X minutes
alertmanager            | Up X minutes
grafana                 | Up X minutes
node_exporter           | Up X minutes
postgres_exporter_primary | Up X minutes
postgres_exporter_standby | Up X minutes
```

**第二步：检查 Prometheus Targets**

访问 `http://192.168.1.200:9090/targets` 或使用命令：

```bash
curl -s http://192.168.1.200:9090/api/v1/targets | python3 -c "
import sys, json
for t in json.load(sys.stdin)['data']['activeTargets']:
    print('{}: {}'.format(t['labels']['job'], t['health']))
"
```

预期 4 个 target 全部 `up`：
- `prometheus` → up
- `node_exporter_monitor` → up
- `postgres_exporter_primary` → up
- `postgres_exporter_standby` → up

**第三步：验证告警规则加载**

```bash
curl -s http://192.168.1.200:9090/api/v1/rules | python3 -c "
import sys, json
for g in json.load(sys.stdin)['data']['groups']:
    print('{}: {} rules'.format(g['name'], len(g['rules'])))
"
```

预期输出：`ivorysql_cluster: 10 rules`

**第四步：确认无初始告警**

```bash
curl -s http://192.168.1.200:9090/api/v1/alerts | python3 -c "
import sys, json
alerts = json.load(sys.stdin)['data']['alerts']
firing = [a for a in alerts if a['state'] == 'firing']
print('Firing alerts: {}'.format(len(firing)))
"
```

预期：`Firing alerts: 0`

访问以下 URL（全部服务运行在 192.168.1.200 上）：

| 服务 | 端口 | 访问地址 | 说明 |
|------|------|----------|------|
| **Prometheus** | 9090 | `http://192.168.1.200:9090` | 指标采集与存储 |
| **Alertmanager** | 9093 | `http://192.168.1.200:9093` | 告警管理 |
| **Grafana** | 3000 | `http://192.168.1.200:3000` | 可视化面板，默认 admin/admin（可修改 group_vars） |

---

## 8. 监控平台使用

### 8.1 查看 Prometheus 指标

访问 `http://192.168.1.200:9090/targets`，确认以下 target 状态为 UP：

| Target | Job |
|--------|-----|
| localhost:9090 | prometheus |
| alertmanager:9093 | (内置) |
| 192.168.1.200:9100 | node_exporter_monitor |
| 192.168.1.200:9187 | postgres_exporter_primary |

### 8.2 Grafana 预置 Dashboard

部署时已自动导入 2 个 Dashboard，登录 Grafana 即可查看：

| Dashboard | 来源 | 说明 |
|-----------|------|------|
| PostgreSQL Overview | Grafana.com ID 9628 | CPU/内存/缓存/锁/事务核心指标 |
| PostgreSQL Database | Grafana.com ID 24298 | 连接分析/WAL/复制/查询性能深度指标 |

### 8.3 Alertmanager 告警规则

部署了 10 条告警规则（`ivorysql_cluster` 规则组），覆盖：

| 告警名称 | 级别 | 条件 |
|----------|------|------|
| `IvorySQLDown` | critical | `pg_up == 0` 持续 1 分钟 |
| `IvorySQLStandbyNotRecovering` | critical | 备节点退出恢复模式 (已被提升) |
| `IvorySQLHighConnections` | warning | 连接数 > 80% max_connections |
| `IvorySQLMaxConnections` | critical | 连接数 > 95% max_connections |
| `IvorySQLReplicationLag` | warning | 流复制 LSN 延迟 > 100MB |
| `IvorySQLReplicationLagCritical` | critical | 流复制 LSN 延迟 > 1GB |
| `IvorySQLReplicationDown` | critical | 流复制中断 (无 streaming 连接) |
| `IvorySQLLowCacheHitRate` | warning | 缓存命中率 < 90% |
| `IvorySQLHighRollbackRate` | warning | 事务回滚率 > 10% |
| `IvorySQLDiskUsageHigh` | info | 数据库活跃度较高 |

告警查看地址：`http://192.168.1.200:9093` 或 Grafana Dashboard 告警面板。

### 8.4 常用 Prometheus 查询

```promql
# 数据库连接数
pg_stat_database_numbackends

# 每秒事务数
rate(pg_stat_database_xact_commit[1m])

# 流复制 LSN 延迟(字节)
pg_stat_replication_pg_wal_lsn_diff{state="streaming"}

# 磁盘使用率
(1 - node_filesystem_avail_bytes{mountpoint="/"} / node_filesystem_size_bytes{mountpoint="/"}) * 100
```

---

## 9. 日常运维命令

### 9.1 数据库管理

```bash
# 查看集群状态
bash scripts/emergency.sh status

# 健康检查
bash scripts/emergency.sh health_check

# 重启主节点
bash scripts/emergency.sh restart_primary

# 重启备节点
bash scripts/emergency.sh restart_standby

# 高可用测试（不含监控告警验证）
bash scripts/ha_test.sh

# 综合监控+高可用测试（含 Prometheus/Alertmanager 告警联动）
bash scripts/ha_test.sh test_monitor
```

### 9.2 手动操作（在目标主机上）

```bash
# 切换至 ivorysql 用户
su - ivorysql

# 查看数据库状态
pg_ctl -D /usr/ivory-5/data status

# 启动数据库
pg_ctl -D /usr/ivory-5/data -l /usr/ivory-5/log/ivorysql.log start

# 停止数据库 (smart)
pg_ctl -D /usr/ivory-5/data stop

# 快速停止 (fast)
pg_ctl -D /usr/ivory-5/data -m fast stop

# 立即停止 (immediate，紧急情况)
pg_ctl -D /usr/ivory-5/data -m immediate stop

# 重新加载配置（无需重启）
pg_ctl -D /usr/ivory-5/data reload

# 连接数据库
psql -U ivorysql -d ivorysql

# 查看流复制状态 (主节点)
SELECT * FROM pg_stat_replication;

# 查看恢复状态 (备节点)
SELECT pg_is_in_recovery();
```

---

## 10. 常见问题排查

### 10.1 initdb 报 "cannot be run as root"

**现象**: `initdb: error: cannot be run as root`

**原因**: Ansible `become_user` 在 shell 模块下不生效，命令仍然以 root 身份执行。

**解决**: 已修复——使用 `su - ivorysql -c 'command'` 替代 `become_user`。如需手动执行：
```bash
ansible ivorysql_primary -m shell -a "su - ivorysql -c '/usr/ivory-5/bin/initdb -D /usr/ivory-5/data --encoding=UTF8'"
```

### 10.2 Yum 安装包失败 / RPM 文件不存在

**现象**: `No such file or directory: '/var/cache/dnf/ivorysql5-xxx/packages/IvorySQL-xxx.rpm'`

**原因**: DNF 缓存损坏或包名错误。

**解决**: 
```bash
# 清理缓存
ansible ivorysql_cluster -m shell -a "dnf clean all && dnf makecache"

# 确认正确包名
ansible ivorysql_cluster -m shell -a "dnf search ivory --disablerepo='*' --enablerepo='ivorysql5'"
```

### 10.3 Handler 'restart ivorysql' 找不到

**现象**: `The requested handler 'restart ivorysql' was not found`

**原因**: Ansible handler 是 role 作用域的，common role 的 handler 无法被 primary/standby role 引用。

**解决**: 已在 primary 和 standby role 中各添加一份 handlers/main.yml。

### 10.4 pg_basebackup 失败

```bash
# 检查主节点 pg_hba.conf 是否允许流复制连接
ansible ivorysql_primary -m shell -a "grep -E 'replication' /usr/ivory-5/data/pg_hba.conf"

# 检查端口连通性
ansible ivorysql_standby -m shell -a "nc -zv 192.168.1.201 5432"
```

### 10.4 Ansible ping 不通

```bash
# 检查 SSH 连通性
ssh -o StrictHostKeyChecking=no root@192.168.1.201

# 检查 Python 版本
ansible all -m raw -a "python3 --version"
```

### 10.5 流复制状态异常

```bash
# 检查 WAL sender/receiver 进程
ansible ivorysql_primary -m shell -a "ps -ef | grep walsender"
ansible ivorysql_standby -m shell -a "ps -ef | grep walreceiver"

# 检查备节点日志
ansible ivorysql_standby -m shell -a "tail -50 /usr/ivory-5/log/ivorysql.log"
```

### 10.7 Docker 镜像拉取失败（TLS handshake timeout）

**现象**: `Error response from daemon: Get "https://registry-1.docker.io/v2/": net/http: TLS handshake timeout`

**原因**: 网络无法直接访问 Docker Hub，需要配置国内镜像加速器。

**解决**:
```bash
# 配置 Docker 镜像加速器（阿里云 + DaoCloud + 腾讯云 + 网易多源）
ansible monitor -m shell -a '
cat > /etc/docker/daemon.json <<EOF
{
  "registry-mirrors": [
    "https://registry.cn-hangzhou.aliyuncs.com",
    "https://docker.m.daocloud.io",
    "https://dockerproxy.com",
    "https://mirror.ccs.tencentyun.com",
    "https://hub-mirror.c.163.com"
  ],
  "log-driver": "json-file",
  "log-opts": {
    "max-size": "100m",
    "max-file": "3"
  }
}
EOF
systemctl restart docker
' -b

# 重新启动监控栈
ansible-playbook playbooks/deploy_cluster.yml --tags monitor
```

> **注意**: 自 v1.2 起，`roles/monitor/tasks/main.yml` 已内置镜像加速器配置，全新部署时会自动配置。

---

## 11. 环境复用指南

本项目采用变量化和模板化设计，可轻松复用到不同环境。

### 11.1 快速迁移到新环境

只需修改 **两个文件**：

**1. `inventory.ini`** - 修改目标主机 IP 和凭据：

```ini
[monitor]
新监控IP

[ivorysql_primary]
新主节点IP

[ivorysql_standby]
新备节点IP

[all:vars]
ansible_user=root
ansible_password=新密码
```

**2. `group_vars/all.yml`** - 修改关键参数：

```yaml
primary_ip: "新主节点IP"
standby_ip: "新备节点IP"
monitor_ip: "新监控IP"
ivorysql_db_password: "新密码"
replication_password: "新密码"
```

### 11.2 适配不同 RHEL 版本

修改 `group_vars/all.yml` 中的 yum 源 URL：

```yaml
# RHEL/CentOS 7
ivorysql_yum_repo_url: "https://yum.highgo.com/dists/ivorysql-rpms/5/redhat/rhel-7-x86_64"

# RHEL/CentOS 8
ivorysql_yum_repo_url: "https://yum.highgo.com/dists/ivorysql-rpms/5/redhat/rhel-8-x86_64"

# RHEL/CentOS 9
ivorysql_yum_repo_url: "https://yum.highgo.com/dists/ivorysql-rpms/5/redhat/rhel-9-x86_64"
```

### 11.3 调整数据库参数

修改 `roles/ivorysql_primary/templates/postgresql.conf.j2` 模板：

- `shared_buffers`: 建议设为物理内存的 25%
- `effective_cache_size`: 建议设为物理内存的 50-75%
- `work_mem`: 根据并发连接数调整
- `max_connections`: 根据业务需求调整

---

> **文档版本**: v1.4  
> **最后更新**: 2026-06-14  
> **参考文档**: [IvorySQL 官方文档 - 集群搭建](https://docs.ivorysql.org/cn/ivorysql-doc/v5.3/4.2)
