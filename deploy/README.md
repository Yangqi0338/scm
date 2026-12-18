# SCM 双机部署手册（华为云 Ubuntu 24.04 全新机器）

本目录位于 scm 仓库 `deploy/` 下，面向**两台全新华为云 ECS**（Ubuntu 24.04 server 64bit）：

| 目录 | 机器 | 部署内容 |
|---|---|---|
| `scm/` | 应用机 `10.0.0.20` | scm Jar（systemd 运行），**不装 Docker、不装 MySQL** |
| `others/` | 中间件机 `10.0.0.10` | Docker Compose：MySQL、Redis、Nacos、RocketMQ、XXL-Job Admin |
| `nginx/` | 参考模板 | 宿主机 Nginx 的 HTTPS + 前端 + `/api` 反代配置，启用 HTTPS 时使用 |
| `nacos/` | Nacos 控制台 | 6 个 Data ID 的配置模板 |

业务库 `platform_scm` 使用华为云 RDS for MySQL 8.0；Nacos 与 XXL-Job 使用中间件机上的 MySQL 8.0 容器（`nacos_config`、`xxl_job`），容器首次启动自动建库导表。应用机不装数据库。`10.0.0.10` / `10.0.0.20` 是示例内网 IP，落地时全部替换为实际地址。

> 全文命令默认以 `root` 登录执行。华为云 Ubuntu 镜像允许 root 密码登录；若改用普通用户，请给每条命令加 `sudo`。
>
> 本文每一步给出「操作 + 命令 + 预期结果」。首次部署请按顺序执行，不要跳过验证步骤。

## 0. 部署总览

### 0.1 机器规格建议

| 机器 | 规格建议 | 系统盘 | 数据盘 | 说明 |
|---|---|---|---|---|
| 应用机 `scm-app` | 4 vCPU / 8 GiB | 40 GiB | 可不加 | 只跑一个 scm Jar，JVM 堆建议 2–4 GiB |
| 中间件机 `scm-middleware` | 4 vCPU / 8 GiB | 40 GiB | 100 GiB 起（挂到 `/opt`） | Nacos 512m + NameServer 512m + Broker 1g + MySQL + Redis + XXL，8 GiB 更稳 |
| 云 RDS | MySQL 8.0，2 vCPU / 4 GiB 起 | — | 100 GiB 起 | 只存 `platform_scm`，与应用机同 VPC，仅放行应用机 |

> 镜像页显示的 `(10GiB)` 指最小系统盘。Docker 镜像、Nacos、RocketMQ 数据与日志非常占空间，**中间件机 10 GiB 一定不够**，必须按上表加数据盘；应用机也建议系统盘 ≥ 40 GiB（Jar + 日志 + heap dump）。

### 0.2 软件版本

| 组件 | 版本 | 安装方式 |
|---|---|---|
| 操作系统 | Ubuntu 24.04 LTS（noble） | 华为云公共镜像 |
| Docker Engine | 26.x / 27.x | 华为云 docker-ce 镜像源 apt 安装 |
| Docker Compose | v2.20+（插件） | `docker-compose-plugin` |
| Redis | 7.2-alpine | 容器镜像 |
| Nacos | 2.4.3 | 容器镜像（`MODE=standalone`，配置存中间件 MySQL） |
| RocketMQ | 5.3.1 | 容器镜像 |
| XXL-Job Admin | 2.4.1 | 容器镜像（元数据存中间件 MySQL） |
| JRE | 21 | Ubuntu 源 `openjdk-21-jre-headless`（或 Adoptium 离线包） |
| Nginx | 1.24（Ubuntu 源） | 中间件机 apt 安装，systemd 管理，非容器 |
| MySQL | 8.0 | 中间件机容器（`nacos_config`、`xxl_job`）+ 华为云 RDS（`platform_scm`） |

### 0.3 端口清单

RDS 在云上。中间件 MySQL 可将 3306 映射到宿主机供远程管理，但**只允许指定运维/办公 IP**，禁止对全网开放。

| 机器 | 端口 | 用途 | 允许来源 |
|---|---:|---|---|
| 应用机 | 22 | SSH | 运维网段 |
| 应用机 | 9001 | scm HTTP | 仅中间件机 IP（Nginx 反代） |
| 应用机 | 11083 | XXL 执行器 | 仅中间件机 IP |
| 中间件机 | 22 | SSH | 运维网段 |
| 中间件机 | 80 | 宿主机 Nginx 默认站点（阶段一） | 网关 / 公网或 CDN |
| 中间件机 | 443 | 后续启用 HTTPS 时再放行 | 网关 / 公网或 CDN |
| 中间件机 | 3306 | 中间件 MySQL 远程管理 | 仅指定运维/办公 IP |
| 中间件机 | 6379 | Redis | 仅应用机 IP |
| 中间件机 | 8848 / 9848 / 9849 | Nacos | 仅应用机 IP（8848 额外放运维网段） |
| 中间件机 | 9876 | RocketMQ NameServer | 仅应用机 IP |
| 中间件机 | 10909 / 10911 | RocketMQ Broker | 仅应用机 IP |
| 中间件机 | 8180 | XXL-Job Admin | 仅应用机 IP（额外放运维网段） |

### 0.4 执行顺序

1. 华为云控制台：VPC、安全组、两台 ECS、数据盘、RDS（第 1 节）。
2. 两台机器通用初始化：镜像源、时区、工具、防火墙（第 2 节）。
3. 中间件机：安装 Docker 与 Compose（第 3 节）。
4. 中间件机：上传 `others/`、配置 `.env`、启动中间件（MySQL 首次启动自动初始化）、建 Topic（第 4 节）。
5. Nacos：创建命名空间与 6 个 Data ID（第 5 节）。
6. 应用机：安装 JRE 21、上传 Jar、配置 systemd 并启动（第 6 节）。
7. 中间件机：apt 安装宿主机 Nginx（阶段一），HTTPS 与反代后续按 4.11 节启用。
8. 首次启动验证（第 7 节）。

## 1. 华为云控制台准备

> 本节全部在浏览器控制台完成，不登录服务器。做完一项目记一项目，第 1.6 节有汇总表。

### 1.1 创建 VPC 与子网

1. 登录华为云控制台，区域选实际使用区域（示例：华北-北京四 `cn-north-4`）。
2. 进入 **网络控制台 → 虚拟私有云 VPC → 创建 VPC**。
3. 参数：
   - 名称：`scm-vpc`
   - IPv4 网段：`10.0.0.0/16`
   - 子网名称：`scm-subnet`，子网网段 `10.0.0.0/24`
4. 创建完成后，在子网列表确认可用 IP 数量充足（/24 足够）。
5. 预期：VPC 列表出现 `scm-vpc`，子网 `scm-subnet` 状态「正常」。

### 1.2 创建安全组（三张）

进入 **网络控制台 → 访问控制 → 安全组 → 创建安全组**，按机器分别创建，不要共用一张。

**A. 应用机安全组 `scm-app-sg`（入方向）**

| 优先级 | 协议 | 端口 | 源地址 | 用途 |
|---:|---|---|---|---|
| 1 | TCP | 22 | 运维网段（如 `203.0.113.0/24`） | SSH |
| 2 | TCP | 9001 | `10.0.0.10/32` | scm HTTP（仅 Nginx 反代） |
| 3 | TCP | 11083 | `10.0.0.10/32` | XXL 执行器 |

出方向默认「允许全部」，保持不变。

**B. 中间件机安全组 `scm-mw-sg`（入方向）**

| 优先级 | 协议 | 端口 | 源地址 | 用途 |
|---:|---|---|---|---|
| 1 | TCP | 22 | 运维网段 | SSH |
| 2 | TCP | 80 | 公网 / CDN | 宿主机 Nginx 默认站；443 启用 HTTPS 后再加 |
| 3 | TCP | 8848 | 运维网段 + `10.0.0.20/32` | Nacos 控制台 / 应用 |
| 4 | TCP | 8180 | 运维网段 + `10.0.0.20/32` | XXL 控制台 / 应用 |
| 5 | TCP | 6379 | `10.0.0.20/32` | Redis |
| 6 | TCP | 9848, 9849 | `10.0.0.20/32` | Nacos gRPC |
| 7 | TCP | 9876 | `10.0.0.20/32` | RocketMQ NameServer |
| 8 | TCP | 10909, 10911 | `10.0.0.20/32` | RocketMQ Broker |

**C. RDS 安全组 `scm-rds-sg`（入方向）**

| 优先级 | 协议 | 端口 | 源地址 | 用途 |
|---:|---|---|---|---|
| 1 | TCP | 3306 | `10.0.0.20/32` | 应用机（scm） |

### 1.3 创建两台 ECS

1. 进入 **计算 → 弹性云服务器 ECS → 购买弹性云服务器**。
2. 按以下参数创建第一台（重复一遍创建第二台）：

| 参数 | 应用机 | 中间件机 |
|---|---|---|
| 计费模式 | 按需 / 包年包月 | 同左 |
| 区域 / 可用区 | 与 VPC 同区域 | 同左 |
| 规格 | 4 vCPU / 8 GiB（如 `s6.xlarge.2`） | 4 vCPU / 8 GiB（`s6.xlarge.2`） |
| 镜像 | 公共镜像 → Ubuntu → **Ubuntu 24.04 server 64bit** | 同左 |
| 系统盘 | 通用型 SSD，40 GiB | 通用型 SSD，40 GiB |
| 网络 | `scm-vpc` / `scm-subnet` | 同左 |
| 内网 IP | **手动指定 `10.0.0.20`** | **手动指定 `10.0.0.10`** |
| 安全组 | `scm-app-sg` | `scm-mw-sg` |
| 弹性公网 IP | 按需购买（5 Mbit/s 起） | 按需购买 |
| 登录方式 | 密码（或密钥对） | 同左 |
| 名称 | `scm-app` | `scm-middleware` |

3. 创建完成后，在 ECS 列表核对：状态「运行中」、内网 IP 与上表一致。
4. 预期：能用 SSH 客户端连上两台机器（第 2.1 节验证）。

> 若内网 IP 创建后要改，停机改 IP 会连带影响 RocketMQ `brokerIP1`、Nacos 注册、安全组，尽量一次指定好。

### 1.4 挂载数据盘（仅中间件机，10 GiB 系统盘必做）

1. 控制台 **存储 → 云硬盘 EVS → 购买磁盘**：可用区选与 ECS 相同，类型通用型 SSD，容量 100 GiB。
2. 购买后点 **挂载**，选择 `scm-middleware`。
3. SSH 登录中间件机，确认新盘（通常是 `/dev/vdb`）：

```bash
lsblk
```

预期：能看到 `vdb`，且**没有**挂载点、没有分区。

4. 格式化并挂载到 `/opt`（全新空盘才执行；`mkfs` 会清空该盘数据）：

```bash
mkfs.ext4 -L scm-data /dev/vdb
mkdir -p /opt
mount LABEL=scm-data /opt
echo 'LABEL=scm-data /opt ext4 defaults,nofail 0 2' >> /etc/fstab
systemctl daemon-reload
df -h /opt
```

5. 预期：`df -h /opt` 显示约 100 GiB，挂载点 `/opt`。
6. 验证开机自动挂载（可选）：`reboot` 后重新登录，`df -h /opt` 仍在。

> 应用机如果也加了数据盘，同样挂到 `/opt`，步骤一致，标签换成 `scm-data-app` 避免混淆。

### 1.5 创建云 RDS for MySQL

1. 进入 **数据库 → 云数据库 RDS → 购买实例**。
2. 参数：
   - 引擎：MySQL 8.0
   - 实例类型：测试用单机；生产用主备
   - 规格：2 vCPU / 4 GiB 起，存储 100 GiB 起（按数据量评估）
   - 网络：`scm-vpc` / `scm-subnet`（与应用机同 VPC；中间件机不再连接 RDS）
   - 安全组：`scm-rds-sg`
   - 端口：3306
   - 管理员账号：`root`，设置强密码并保存
   - SSL：按公司要求；强制 SSL 时 Nacos `platform-db.yml` 的 JDBC URL 要改 `useSSL=true`
3. 创建完成后，在实例详情页记录：
   - **内网地址**（形如 `192.168.x.x` 或域名）
   - 端口 `3306`
   - 管理员账号 / 密码
4. 在 RDS 控制台 / DMS 连接实例，创建业务库与账号（`<SCM_DB_PASSWORD>` 要与 Nacos `platform-db.yml` 的 `password` 一致）：

```sql
CREATE DATABASE IF NOT EXISTS platform_scm DEFAULT CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
CREATE USER IF NOT EXISTS 'scm'@'%' IDENTIFIED BY '<SCM_DB_PASSWORD>';
GRANT ALL PRIVILEGES ON platform_scm.* TO 'scm'@'%';
FLUSH PRIVILEGES;
```

5. 预期：实例状态「正常」，应用机能连通 3306（第 2.8 节验证）。`platform_scm` 的业务表由应用首次启动时 AutoTable 创建，不需要手工导表；Nacos / XXL 的库在中间件 MySQL 容器里，不在 RDS。

### 1.6 部署信息记录表（先填好再上机）

| 项目 | 值（示例） | 你的值 |
|---|---|---|
| 应用机内网 IP | `10.0.0.20` | |
| 中间件机内网 IP | `10.0.0.10` | |
| RDS 内网地址 | `192.168.0.100` | |
| RDS 端口 | `3306` | |
| RDS 管理员账号 / 密码 | `root` / `******` | |
| RDS 是否强制 SSL | 否 | |
| 运维网段 | `203.0.113.0/24` | |
| SSH 登录方式 | 密码 | |

## 2. 两台机器通用初始化

> 第 2 节所有命令**两台机器都要执行**，只有 2.7 防火墙规则不同。

### 2.1 SSH 登录

在本地终端执行（Windows 可用 PowerShell / Git Bash / Xshell）：

```bash
ssh root@10.0.0.10
ssh root@10.0.0.20
```

- 首次连接输入 `yes` 接受指纹，再输入控制台设置的密码。
- 预期：登录后提示符类似 `root@scm-middleware:~#`。

### 2.2 系统信息核对

```bash
lsb_release -a
uname -r
nproc
free -h
df -h
```

预期：

- `Description: Ubuntu 24.04.x LTS`
- 内存、磁盘与购买规格一致；`df -h /opt` 在中间件机应有约 100 GiB。

设置主机名（可选但推荐，便于日志辨认）：

```bash
hostnamectl set-hostname scm-middleware   # 应用机改为 scm-app
```

### 2.3 配置华为云 Ubuntu 软件源

Ubuntu 24.04 使用 deb822 格式的 `/etc/apt/sources.list.d/ubuntu.sources`。先备份再替换：

```bash
cp /etc/apt/sources.list.d/ubuntu.sources /etc/apt/sources.list.d/ubuntu.sources.bak

tee /etc/apt/sources.list.d/ubuntu.sources >/dev/null <<'EOF'
Types: deb
URIs: https://repo.huaweicloud.com/ubuntu/
Suites: noble noble-updates noble-backports noble-security
Components: main restricted universe multiverse
Signed-By: /usr/share/keyrings/ubuntu-archive-keyring.gpg
EOF

apt update
```

预期：`apt update` 不报 404，最后提示 `All packages are up to date` 或列出可升级包。

> 部分华为云 Ubuntu 镜像默认已指向 `repo.huaweicloud.com`，若 `apt update` 本来就正常，可跳过本节。

### 2.4 时区与时间同步

```bash
timedatectl set-timezone Asia/Shanghai
systemctl enable --now systemd-timesyncd
timedatectl
```

预期：`Time zone: Asia/Shanghai (CST, +0800)`，`System clock synchronized: yes`。

### 2.5 安装基础工具

```bash
apt install -y curl wget vim unzip tar netcat-openbsd lsof rsync ca-certificates gnupg jq htop
```

验证：

```bash
nc -h 2>&1 | head -1
```

预期：输出 netcat 用法（Ubuntu 的 `nc` 必须由 `netcat-openbsd` 提供，否则连通性检查命令不存在）。

### 2.6 文件句柄与内核参数

```bash
tee /etc/security/limits.d/99-scm.conf >/dev/null <<'EOF'
* soft nofile 65535
* hard nofile 65535
root soft nofile 65535
root hard nofile 65535
EOF

tee /etc/sysctl.d/99-scm.conf >/dev/null <<'EOF'
fs.file-max = 2097152
net.ipv4.tcp_tw_reuse = 1
EOF

sysctl --system
```

预期：命令回显新参数，无 error。

### 2.7 防火墙

华为云安全组（第 1.2 节）是主防线，`ufw` 为第二层，可按公司规范决定是否开启。Ubuntu 默认 `ufw` 为 inactive；开启前**必须先放行 SSH**，否则会把自己锁在外面。以下命令中的 `<运维网段>` 要换成实际网段（如 `203.0.113.0/24`）。

**应用机：**

```bash
ufw default deny incoming
ufw default allow outgoing
ufw allow from <运维网段> to any port 22 proto tcp
ufw allow from 10.0.0.10 to any port 9001 proto tcp
ufw allow from 10.0.0.10 to any port 11083 proto tcp
ufw enable
ufw status numbered
```

预期：`Status: active`，22、9001（仅中间件机）、11083 三条规则存在。

**中间件机：**

- Docker 发布端口会**绕过 ufw**；中间件端口靠「安全组 + 4.9 节 DOCKER-USER 链」限制。Nginx 装在宿主机（非容器），80/443 由 ufw 与安全组共同管控。
- 如仍要开 ufw，只放行 SSH：

```bash
ufw default deny incoming
ufw default allow outgoing
ufw allow from <运维网段> to any port 22 proto tcp
ufw enable
```

### 2.8 连通性基线检查

服务未启动时端口不通是正常的。先验证网络层（`Connection refused` 表示网络可达但服务未起，`timed out` 表示被安全组/防火墙拦截）：

```bash
# 应用机 -> RDS（中间件机不再连接 RDS）
nc -vz <RDS 内网地址> 3306

# 应用机 -> 中间件机
nc -vz 10.0.0.10 6379
nc -vz 10.0.0.10 8848
nc -vz 10.0.0.10 9848
nc -vz 10.0.0.10 9876
nc -vz 10.0.0.10 10911
nc -vz 10.0.0.10 8180

# 中间件机 -> 应用机
nc -vz 10.0.0.20 11083
```

预期：应用机到 RDS 的 3306 此时就应 `succeeded`；其余端口在服务启动前 `refused` 属正常，启动后复查。

若需要在不启动服务的情况下验证防火墙，可在目标机临时 `nc -l 8848`，另一台执行 `nc -vz`，完成后 `Ctrl+C` 结束。

## 3. 中间件机：安装 Docker（全新 Ubuntu，无 Docker）

> 以下全部在 `10.0.0.10`（中间件机）执行。前提：第 1.4 节已完成，`/opt` 已挂载数据盘。

### 3.1 确认当前没有 Docker

```bash
docker --version
docker compose version
```

预期：`command not found`。如果意外存在旧版本，先执行 3.2。

### 3.2 清理可能存在的旧包

```bash
apt remove -y docker.io docker-compose docker-compose-v2 podman-docker containerd runc 2>/dev/null || true
```

> `apt remove` 不会删镜像和容器数据；全新机器上通常没有旧包，命令无输出也正常。

### 3.3 添加 docker-ce 华为云镜像源

```bash
install -m 0755 -d /etc/apt/keyrings
curl -fsSL https://mirrors.huaweicloud.com/docker-ce/linux/ubuntu/gpg \
  | gpg --dearmor -o /etc/apt/keyrings/docker.gpg
chmod a+r /etc/apt/keyrings/docker.gpg

tee /etc/apt/sources.list.d/docker.list >/dev/null <<'EOF'
deb [arch=amd64 signed-by=/etc/apt/keyrings/docker.gpg] https://mirrors.huaweicloud.com/docker-ce/linux/ubuntu noble stable
EOF

apt update
```

预期：`apt update` 输出包含 `mirrors.huaweicloud.com/docker-ce`，无 GPG 报错。

> 华为云源不可用时，把 `https://mirrors.huaweicloud.com/docker-ce` 换成官方 `https://download.docker.com`，其余不变。
> 鲲鹏（ARM64）机器把源里的 `arch=amd64` 改为 `arch=arm64`，其余相同。

### 3.4 安装 Docker Engine 与 Compose 插件

```bash
apt install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
systemctl enable --now docker
docker version
docker compose version
```

预期：

- `docker version` 同时显示 Client 与 Server，版本 26.x / 27.x；
- `docker compose version` 为 `v2.20.0` 或更高。

### 3.5 把 Docker 数据目录迁到数据盘并配置加速

10 GiB 系统盘放不下镜像与容器层，必须把 `data-root` 放到 `/opt`。

```bash
systemctl stop docker docker.socket containerd

mkdir -p /opt/docker
rsync -a /var/lib/docker/ /opt/docker/

mkdir -p /etc/docker
tee /etc/docker/daemon.json >/dev/null <<'JSON'
{
  "data-root": "/opt/docker",
  "registry-mirrors": ["https://<你的SWR镜像加速地址>", "https://docker.m.daocloud.io"],
  "log-driver": "json-file",
  "log-opts": { "max-size": "100m", "max-file": "3" }
}
JSON

systemctl start docker
docker info | grep -E 'Docker Root Dir|Registry Mirrors' -A2
```

说明：

- SWR 加速地址在华为云 **容器镜像服务 SWR → 镜像资源 → 镜像加速器** 获取，形如 `https://xxxxxx.mirror.swr.myhuaweicloud.com`；没有就删掉数组里的那一项。
- 加速器只影响 Docker Hub 拉取；`nacos/nacos-server`、`apache/rocketmq`、`xuxueli/xxl-job-admin` 都来自 Docker Hub，国内必须配，否则 4.6 拉取会超时。
- 预期：`Docker Root Dir: /opt/docker`，`Registry Mirrors` 列出配置项。

### 3.6 验证 Docker 可用

```bash
docker run --rm hello-world
```

预期：输出 `Hello from Docker!`。失败先查 3.5 的加速器与 `systemctl status docker`。

### 3.7 可选：允许普通用户使用 Docker

```bash
usermod -aG docker <用户名>
```

重新登录生效。仅方便运维，不强制。

## 4. 中间件机：上传文件、配置并启动服务

> 以下仍在 `10.0.0.10` 执行。`scp` 命令在**本地开发机**的 scm 仓库根目录执行。

### 4.1 上传 `others/` 目录

本地（仓库根目录）：

```bash
ssh root@10.0.0.10 'mkdir -p /opt/scm-middleware'
scp -r deploy/others/. root@10.0.0.10:/opt/scm-middleware/
```

> `others/.` 结尾的 `/.` 不能省，否则 `.env.example`、`.gitignore` 等隐藏文件不会上传。

服务器上确认：

```bash
find /opt/scm-middleware -type f | sort
```

预期正好 7 个文件：

```text
/opt/scm-middleware/.env.example
/opt/scm-middleware/.gitignore
/opt/scm-middleware/docker-compose.yml
/opt/scm-middleware/mysql/init/00-init.sh
/opt/scm-middleware/mysql/schema/nacos-schema.sql
/opt/scm-middleware/mysql/schema/xxl-job-tables.sql
/opt/scm-middleware/rocketmq/broker/conf/broker.conf.template
```

`mysql/init/00-init.sh` 在 MySQL 容器首次启动时自动建库、建账号并导入两份官方表结构，不需要额外上传或手工执行。

### 4.2 生成 `.env`

```bash
cd /opt/scm-middleware
cp .env.example .env

# 生成 32 位十六进制密码（不含特殊字符，避免 .env / SQL 转义问题）
echo "MYSQL_ROOT_PASSWORD=$(openssl rand -hex 16)"
echo "NACOS_DB_PASSWORD=$(openssl rand -hex 16)"
echo "XXL_JOB_DB_PASSWORD=$(openssl rand -hex 16)"
echo "REDIS_PASSWORD=$(openssl rand -hex 16)"
echo "XXL_JOB_ACCESS_TOKEN=$(openssl rand -hex 16)"
```

把输出逐项填进 `.env`，同时填写：

| 变量 | 填法 |
|---|---|
| `MIDDLEWARE_HOST_IP` | 中间件机内网 IP，如 `10.0.0.10`（写入 RocketMQ `brokerIP1`） |
| `BIND_IP` | 建议填中间件机内网 IP `10.0.0.10`：容器端口只监听内网，天然不暴露公网 |
| `MYSQL_ROOT_PASSWORD` | 中间件 MySQL 容器 root 密码，容器首次启动使用 |
| `NACOS_DB_PASSWORD` / `XXL_JOB_DB_PASSWORD` | 容器首次初始化时创建 `nacos`、`xxl_job` 账号的密码 |
| `REDIS_PASSWORD` / `XXL_JOB_ACCESS_TOKEN` | 上面生成的值，**务必抄到密码库** |

编辑并收紧权限：

```bash
vim .env
chmod 600 .env
grep -v '^#' .env | grep -v '^$'
```

预期：每条变量都有值，文件权限 `-rw-------`。

> 密码只含字母数字、长度 ≥ 20；`REDIS_PASSWORD` 与 `XXL_JOB_ACCESS_TOKEN` 要同步写入 Nacos（5.4 节）。RDS 的 `scm` 密码不在这份 `.env` 里，见 1.5 / 5.4 节。

### 4.3 创建挂载目录并授权

```bash
cd /opt/scm-middleware

mkdir -p redis/data nacos/data nacos/logs mysql/data \
         rocketmq/namesrv/logs rocketmq/broker/logs rocketmq/broker/store \
         xxl-job/logs

# 容器内运行用户：RocketMQ=3000，MySQL=999
chown -R 3000:3000 rocketmq
chown -R 999:999 mysql/data

chmod +x mysql/init/00-init.sh
ls -ld rocketmq/broker/store mysql/data
```

预期：`rocketmq/broker/store` 属主 `3000`，`mysql/data` 属主 `999`；否则 Broker / MySQL 启动会报 `Permission denied`。

### 4.4 中间件 MySQL 初始化（首次启动自动）

`mysql` 容器首次启动（`mysql/data` 为空）时，官方 entrypoint 自动执行 `mysql/init/00-init.sh`：

- 创建 `nacos_config`、`xxl_job` 两个库（utf8mb4）；
- 创建 `nacos`、`xxl_job` 账号并只授权各自库；
- 导入 Nacos 2.4.3（12 张表）与 XXL-Job 2.4.1（8 张表）官方表结构；
- 写入 `.scm-init-done` 标记，健康检查通过后 Nacos / XXL 才启动。

注意：

- MySQL 映射宿主机 3306 仅供远程管理，必须用安全组/防火墙限制来源；Nacos / XXL 仍走 `scm-net` 内网。
- 只在首次启动执行；`mysql/data` 已有数据时不会重跑。
- 修改 `NACOS_DB_PASSWORD` / `XXL_JOB_DB_PASSWORD` 后，需清空 `mysql/data` 重建容器才生效（会丢中间件数据）。

### 4.5 启动前检查

```bash
cd /opt/scm-middleware

test -x mysql/init/00-init.sh || chmod +x mysql/init/00-init.sh
grep -rlU $'\r' mysql/init || echo "无 CRLF"
docker compose config >/dev/null && echo "compose 配置 OK"
```

预期：`无 CRLF`、`compose 配置 OK`。`00-init.sh` 带 CRLF 会导致 MySQL 初始化失败。

### 4.6 启动中间件

```bash
cd /opt/scm-middleware
docker compose pull
docker compose up -d mysql redis nacos namesrv broker xxl-job-admin
docker compose ps
```

预期：6 个组件 `STATUS` 为 `Up`（mysql、redis、nacos、namesrv、broker、xxl-job-admin）；MySQL 首次初始化约 20–60 秒，Nacos 首次启动约 1–2 分钟。Nginx 安装在宿主机，见 4.11 节。

如果 Nacos / XXL 反复 `Restarting`：先确认 `docker compose ps` 中 mysql 为 `healthy`，再看 `docker logs --tail 100 scm-mysql`；表结构未导入或密码不一致会在这里报错。

### 4.7 逐项验证

```bash
cd /opt/scm-middleware

# MySQL：应输出 12（nacos_config）和 8（xxl_job）
docker exec scm-mysql sh -c 'MYSQL_PWD="$MYSQL_ROOT_PASSWORD" mysql -uroot -Nse "SHOW TABLES FROM nacos_config"' | wc -l
docker exec scm-mysql sh -c 'MYSQL_PWD="$MYSQL_ROOT_PASSWORD" mysql -uroot -Nse "SHOW TABLES FROM xxl_job"' | wc -l

# Redis：应输出 PONG
docker exec -it scm-redis redis-cli -a "$(grep '^REDIS_PASSWORD=' .env | cut -d= -f2-)" ping

# Nacos：HTTP 200，响应体含 UP
curl -fsS http://127.0.0.1:8848/nacos/v1/console/health/readiness

# RocketMQ：两条日志都应出现 boot success
docker logs --tail 100 scm-rocketmq-namesrv | grep -i 'boot success'
docker logs --tail 100 scm-rocketmq-broker | grep -i 'boot success'

# XXL-Job Admin：应返回 302 / 200
curl -I http://127.0.0.1:8180/xxl-job-admin
```

### 4.8 创建业务 Topic

Topic 名称必须与 Nacos `scm.yml` 的 `spring.rocketmq.topic` 一致，默认 `platform-topic`：

```bash
docker exec -it scm-rocketmq-broker sh -c \
  'cd /home/rocketmq/rocketmq-5.3.1/bin && sh mqadmin updateTopic -n namesrv:9876 -c DefaultCluster -t platform-topic'
```

验证路由：

```bash
docker exec -it scm-rocketmq-broker sh -c \
  'cd /home/rocketmq/rocketmq-5.3.1/bin && sh mqadmin topicRoute -n namesrv:9876 -t platform-topic'
```

预期：输出包含 `brokerName` 与 `brokerAddrs`，`brokerAddrs` 的地址是 `10.0.0.10:10911`（不是容器 IP）。

### 4.9 限制 Docker 端口来源（DOCKER-USER 链）

`.env` 里 `BIND_IP=10.0.0.10` 已让端口只监听内网；再加一层 iptables 白名单，防止误改成 `0.0.0.0` 后暴露公网。Docker 发布的端口会绕过 ufw，必须用 `DOCKER-USER`：

```bash
apt install -y iptables-persistent

iptables -I DOCKER-USER -p tcp -m multiport \
  --dports 6379,8848,9848,9849,9876,10909,10911,8180 -j DROP
iptables -I DOCKER-USER -s 10.0.0.20/32 -p tcp -m multiport \
  --dports 6379,8848,9848,9849,9876,10909,10911,8180 -j RETURN

netfilter-persistent save
iptables -S DOCKER-USER
```

说明：

- 第二条 `-I` 会插到链首，所以顺序为 `RETURN(应用机) → DROP(其他) → Docker 默认规则`，符合预期。
- `netfilter-persistent save` 把规则写入 `/etc/iptables/rules.v4`，重启保留；安装 `iptables-persistent` 时会询问是否保存当前规则，选「是」。
- 需要运维网段直接打开 Nacos / XXL 控制台时，再加一条 `-s <运维网段>/24 ... -j RETURN` 后重新 save；或走 SSH 隧道（推荐）：
  `ssh -L 8848:10.0.0.10:8848 root@10.0.0.10`，本地访问 `http://127.0.0.1:8848/nacos`。

### 4.10 重启自检（建议做一次）

```bash
systemctl reboot
```

重新登录后：

```bash
docker compose -f /opt/scm-middleware/docker-compose.yml ps
iptables -S DOCKER-USER
df -h /opt
```

预期：容器自动 `Up`（`restart: unless-stopped`），iptables 规则仍在，`/opt` 自动挂载。

### 4.11 Nginx（阶段一：宿主机安装，仅启用 80 默认站）

Nginx 直接装在宿主机，由 systemd 管理，不再使用容器；`docker-compose.yml` 中已无 nginx 服务。

**1. 建目录**

```bash
mkdir -p /opt/platform /var/html/platform/dist
```

作用：`/opt/platform` 放证书，`/var/html/platform/dist` 放前端构建产物，由宿主机 Nginx 直接读取。

**2. 安装并启动**

```bash
apt update
apt install -y nginx
systemctl enable --now nginx
systemctl status nginx --no-pager
```

**3. 验证**

```bash
nginx -v
ss -tlnp | grep -E ':80|:443'
curl -I http://127.0.0.1
curl -I http://<中间件机内网IP>
```

预期：`nginx/1.24.0 (Ubuntu)`；80 由 `nginx: master process` 监听，443 暂无监听；`curl` 返回 `HTTP/1.1 200 OK`（页面为 "Welcome to nginx!"）。

阶段一安全组只放行 80；443 等证书就绪后再放行，应用机 9001 不对外开放。

**后续启用 HTTPS 与反代**

1. 按附录 D 申请证书，放到 `/opt/platform/fullchain.pem`、`privkey.pem`；
2. 把 `deploy/nginx/platform.conf.example` 复制为 `/etc/nginx/conf.d/platform.conf`，替换 `<SCM_APP_IP>`；
3. 把前端 `dist/` 上传到 `/var/html/platform/dist`；
4. 移走默认站点（避免 `default_server` 抢 Host），校验并重载：

```bash
mv /etc/nginx/sites-enabled/default /etc/nginx/sites-enabled/default.bak
nginx -t
systemctl reload nginx
tail -n 50 /var/log/nginx/error.log
```

**已部署过容器 Nginx 的迁移（彻底卸载）**

```bash
cd /opt/scm-middleware
docker compose stop nginx
docker compose rm -f nginx
docker rmi nginx:1.27-alpine
rm -rf /opt/scm-middleware/nginx
```

说明：

- `docker compose rm -f nginx` 删除容器；`docker rmi` 删除镜像；`rm -rf /opt/scm-middleware/nginx` 删除容器配置目录（宿主机方案不用它）。
- `/opt/platform` 与 `/var/html/platform/dist` **不要删**，宿主机 Nginx 继续使用。
- 先停容器再装宿主机 Nginx，顺序反了会报 80/443 被占用。
- 保留旧 compose 文件时执行 `docker compose up -d` 会重建 nginx 容器抢端口，所以必须使用已移除 nginx 服务的新 `docker-compose.yml`；过渡期只对指定服务操作，如 `docker compose up -d mysql redis nacos namesrv broker xxl-job-admin`。

## 5. Nacos 初始化

### 5.1 打开控制台

浏览器访问 `http://10.0.0.10:8848/nacos`。

- 当前 `docker-compose.yml` 设置 `NACOS_AUTH_ENABLE=false`，通常直接进入控制台，不要求登录。
- 若出现登录页：默认 `nacos / nacos`（以镜像提示为准）；生产环境建议开启鉴权，见 10.4 节。

> 公网无法访问 8848 是正常的（安全组只放行应用机与运维网段）。运维本机不在放行网段时用 SSH 隧道：
> `ssh -L 8848:10.0.0.10:8848 root@10.0.0.10`，然后访问 `http://127.0.0.1:8848/nacos`。

### 5.2 创建命名空间

1. 左侧 **命名空间 → 新建命名空间**。
2. 参数：
   - 命名空间 ID：**必须填 `platform-service`**（代码按 ID 读取，不是按名称）
   - 命名空间名：`platform-service`
   - 描述：`scm 生产环境`
3. 预期：命名空间列表出现 ID 为 `platform-service` 的记录。

### 5.3 创建 6 个 Data ID

切到 `platform-service` 命名空间，**配置管理 → 配置列表 → +**，Group 保持 `DEFAULT_GROUP`，格式选 `YAML`，逐个创建：

| Data ID | 内容来源 |
|---|---|
| `scm.yml` | `nacos/scm.yml` |
| `platform-db.yml` | `nacos/platform-db.yml` |
| `platform-thirdParty.yml` | `nacos/platform-thirdParty.yml` |
| `platform-web.yml` | `nacos/platform-web.yml` |
| `platform-share-config.yml` | `nacos/platform-share-config.yml` |
| `platform-gateway.yml` | `nacos/platform-gateway.yml` |

> 6 个配置**即使内容为空也必须存在**，缺任一个应用启动失败（`spring.config.import` 找不到配置）。
> 配置内容在仓库 `deploy/nacos/*.yml`（`nacos/` 不随 4.1 节上传），在构建机或本地仓库打开文件，复制内容到控制台即可。

### 5.4 替换模板占位符

| 占位符 | 取值 |
|---|---|
| `<MYSQL_HOST>` / `<MYSQL_PORT>` | RDS 内网地址与端口 |
| `<SCM_HOST_IP>` | 应用机内网 IP，如 `10.0.0.20`（执行器 IP、platform.api）；启用 Nginx 时 gateway-url 改用 `https://platform.ccskzj.cn` |
| `<MIDDLEWARE_HOST_IP>` | 中间件机内网 IP，如 `10.0.0.10`（Redis、RocketMQ、Nacos、XXL） |
| `<SCM_DB_PASSWORD>` | RDS 中 `scm` 账号的密码（1.5 节创建） |
| `<REDIS_PASSWORD>` | 中间件机 `.env` 的 `REDIS_PASSWORD` |
| `<XXL_JOB_ACCESS_TOKEN>` | 中间件机 `.env` 的 `XXL_JOB_ACCESS_TOKEN` |
| `<XXL_ADMIN_PASSWORD>` | XXL 控制台修改后的 admin 密码（先填占位，5.6 节登录后回填） |
| `<PLATFORM_APP_ID>` / `<PLATFORM_APP_SECRET>` | 仅同环境部署 platform 入口时需要；只部署 scm 时保留占位 |

要点：

- `platform-db.yml`：MySQL 指向云 RDS，Redis 指向中间件机，`auto-table.enable: true`（首次启动建表）。
- `scm.yml`：RocketMQ / XXL 指向中间件机；执行器 `ip` 指向应用机；`scm.sys.gateway-url` 启用 Nginx 时填 `https://platform.ccskzj.cn`。
- RDS 强制 SSL 时：`platform-db.yml` 的 JDBC URL 把 `useSSL=false` 改为 `useSSL=true`；XXL 连接的是中间件 MySQL 容器，不受 RDS SSL 影响。

### 5.5 校验

1. 配置列表应正好 6 条，Data ID、Group `DEFAULT_GROUP`、命名空间 `platform-service` 全部正确。
2. 逐条点「编辑」复查：不应残留任何 `<...>` 占位符（平台内部占位按 5.4 说明决定是否保留）。
3. 预期：6 条配置均「已发布」。

### 5.6 修改 XXL 控制台密码（启动后回填）

1. 访问 `http://10.0.0.10:8180/xxl-job-admin`，默认 `admin / 123456`。
2. 右上角修改密码，新密码回填 Nacos `scm.yml` 的 `xxl.job.password`。
3. 预期：重新登录成功，Nacos 配置「已发布」。

## 6. 应用机：JRE + systemd

> 以下在 `10.0.0.20`（应用机）执行；6.2 构建步骤在**有 JDK/Maven 的构建机**执行。

### 6.1 安装 JRE 21

Ubuntu 24.04 自带源提供 OpenJDK 21：

```bash
apt install -y openjdk-21-jre-headless
ln -sfn /usr/lib/jvm/java-21-openjdk-amd64 /opt/java
/opt/java/bin/java -version
```

预期：`openjdk version "21.0.x"`。`/opt/java` 是 `scm.service` 里写死的 Java 路径，不要省略软链。

> 鲲鹏（ARM64）机器上 JVM 目录是 `/usr/lib/jvm/java-21-openjdk-arm64`，把软链命令里的路径相应替换。

> 内网机器没有外网/源里没有 21 时，用 Adoptium 离线包：
>
> ```bash
> mkdir -p /opt/java
> tar -xzf OpenJDK21U-jre_x64_linux_hotspot_*.tar.gz -C /opt/java --strip-components=1
> /opt/java/bin/java -version
> ```

### 6.2 构建 Jar（在构建机执行）

构建机要求 JDK 21 + Maven（推荐 `mvnd`）。按 `Base → Plugin → scm` 顺序，**两个入口互不依赖，不要构建 platform**：

```bash
cd Base        && mvnd -Dmaven.test.skip=true clean install
cd ../Plugin   && mvnd -Dmaven.test.skip=true clean install
cd ../scm      && mvnd -Dmaven.test.skip=true clean package

ls -lh target/scm-*.jar
scp target/scm-1.0.0-SNAPSHOT.jar root@10.0.0.20:/tmp/scm.jar
```

预期：`target/` 下出现 `scm-1.0.0-SNAPSHOT.jar`（版本号以 `scm/pom.xml` 的 `revision` 为准），上传成功。

> 没有 `mvnd` 时用 `mvn`，参数相同。首次构建需能访问 Maven 仓库；内网环境先在构建机配好 `settings.xml` 镜像。

### 6.3 上传部署文件、创建用户与配置

本地（scm 仓库根目录）：

```bash
ssh root@10.0.0.20 'mkdir -p /opt/scm-app'
scp -r deploy/scm/. root@10.0.0.20:/opt/scm-app/
```

应用机上：

```bash
useradd -r -s /sbin/nologin -d /opt/scm-app scm 2>/dev/null || true
mkdir -p /opt/scm-app/logs /opt/scm-app/tmp
mv /tmp/scm.jar /opt/scm-app/scm.jar

install -d -m 700 /etc/scm
cp /opt/scm-app/scm.env.example /etc/scm/scm.env
chmod 600 /etc/scm/scm.env
vim /etc/scm/scm.env
```

`scm.env` 至少核对：

| 变量 | 值 |
|---|---|
| `SPRING_PROFILES_ACTIVE` | `prod` |
| `SPRING_CLOUD_NACOS_CONFIG_SERVER_ADDR` / `SPRING_CLOUD_NACOS_DISCOVERY_SERVER_ADDR` | `10.0.0.10:8848` |
| `NACOS_ADDR` | `10.0.0.10:8848` |
| `NACOS_NAMESPACE` | `platform-service` |
| `SPRING_CLOUD_NACOS_DISCOVERY_IP` | **应用机内网 IP `10.0.0.20`** |
| `JAVA_OPTS` | 8 GiB 机器建议 `-Xms2g -Xmx2g`；4 GiB 机器降到 `-Xmx1536m` |

> `application-prod.yml` 把 Nacos 地址写死为旧环境地址，必须用上述环境变量覆盖，否则会连到旧 Nacos。
> `scm.service` 的 `After=... mysqld.service` 在本方案中不存在该服务，systemd 会忽略，不影响启动。

安装 systemd 单元并启动：

```bash
cp /opt/scm-app/scm.service /etc/systemd/system/scm.service
chown -R scm:scm /opt/scm-app
systemctl daemon-reload
systemctl enable --now scm
systemctl status scm --no-pager
```

预期：`Active: active (running)`。

### 6.4 启动成功标志

```bash
journalctl -u scm -n 200 --no-pager
tail -f /opt/scm-app/logs/app.log
```

看到以下三行即启动完成：

```text
Tomcat started on port 9001
Started ScmApplication in ... seconds
AutoTable执行结束
```

首次启动 AutoTable 会在 RDS `platform_scm` 建表，耗时 1–3 分钟；期间不要反复重启。

### 6.5 启停、日志、升级与回滚

```bash
systemctl status scm
systemctl restart scm
systemctl stop scm
journalctl -u scm -f
tail -f /opt/scm-app/logs/app.log
tail -f /opt/scm-app/logs/error/app.log
```

升级：

```bash
systemctl stop scm
cp /opt/scm-app/scm.jar /opt/scm-app/scm.jar.bak-$(date +%F)
# 本地重新 scp 新 Jar 到 /tmp/scm.jar 后：
mv /tmp/scm.jar /opt/scm-app/scm.jar
chown scm:scm /opt/scm-app/scm.jar
systemctl start scm
```

回滚：把 `scm.jar.bak-日期` 覆盖回 `scm.jar`，`chown scm:scm` 后重启。

## 7. 首次启动验证

### 7.1 应用注册到 Nacos

Nacos 控制台 → **服务管理 → 服务列表**，命名空间 `platform-service`：

- 预期：出现服务 `scm`，实例 `10.0.0.20:9001`，健康状态「健康」。
- 若 IP 显示 `172.x.x.x`（容器网段）：检查应用机 `/etc/scm/scm.env` 的 `SPRING_CLOUD_NACOS_DISCOVERY_IP`，改完 `systemctl restart scm`。

### 7.2 XXL 执行器上线

1. 访问 `http://10.0.0.10:8180/xxl-job-admin`（或 SSH 隧道）。
2. **执行器管理 → 新增**：AppName `scm-executor`，注册方式「自动注册」。
3. 预期：约 30 秒内「在线机器」出现 `http://10.0.0.20:11083/`。
4. 记下该执行器的**分组 ID**（示例执行器为 1，新建通常为 2），回填 Nacos `scm.yml`：

```yaml
xxl:
  job:
    groupIds: "2"
```

5. 等 Nacos 配置自动刷新，或 `systemctl restart scm` 使配置生效。

### 7.3 应用健康检查

应用机上：

```bash
ss -tlnp | grep -E '9001|11083'
curl -i http://10.0.0.20:9001/
```

预期：两个端口处于 `LISTEN`；curl 返回 401 或 404（说明 HTTP 服务已起来，鉴权/路由生效）。

### 7.4 AutoTable 建表结果

在华为云 DMS（或任意能访问 RDS 的客户端）执行：

```sql
SELECT COUNT(*) AS tables_cnt FROM information_schema.tables WHERE table_schema='platform_scm';
```

预期：`tables_cnt` 明显大于 0（Base + Plugin 全量表数量）。为 0 时检查 `platform-db.yml` 的 `auto-table.model-package: com.newzkl.platform`。

### 7.5 RocketMQ 路由与消费者

```bash
docker exec -it scm-rocketmq-broker sh -c \
  'cd /home/rocketmq/rocketmq-5.3.1/bin && sh mqadmin topicRoute -n namesrv:9876 -t platform-topic'
docker exec -it scm-rocketmq-broker sh -c \
  'cd /home/rocketmq/rocketmq-5.3.1/bin && sh mqadmin consumerProgress -n namesrv:9876 -g scm-producer-group' 2>/dev/null || true
```

预期：路由存在且 `brokerAddrs` 为 `10.0.0.10:10911`；应用日志中无 `No route info of this topic`。

### 7.6 网络与端口复查

```bash
# 应用机 -> 中间件机
nc -vz 10.0.0.10 6379
nc -vz 10.0.0.10 8848
nc -vz 10.0.0.10 9876
nc -vz 10.0.0.10 8180
# 中间件机 -> 应用机
nc -vz 10.0.0.20 11083
```

预期：全部 `succeeded`。任一不通，按「安全组 → ufw → DOCKER-USER → 服务监听地址」顺序排查。

## 8. 数据库初始化策略

云 RDS 上 `platform_scm` 的两种来源，二选一。

### 8.1 从现有环境恢复（生产推荐）

保留旧库的表结构、`flyway_schema_history` 与业务数据：

1. 旧环境执行 `mysqldump` 导出 `platform_scm.sql`（含建表与数据）。
2. 用 DMS 的「数据导入」上传 `platform_scm.sql`；或在能访问 RDS 的机器用客户端导入：

```bash
mysql -h<RDS 内网地址> -P3306 -uscm -p platform_scm < platform_scm.sql
```

3. Nacos `platform-db.yml` 改为：
   - `spring.flyway.enabled: true`，`locations` 沿用原环境；
   - `auto-table.enable: false`。
4. `platform-thirdParty.yml`、`platform-share-config.yml` 建议从原环境导出后只改地址/密码，避免漏项。

### 8.2 全新空库（验证 / 演示）

保持模板默认：

- `spring.flyway.enabled: false`
- `auto-table.enable: true`
- `auto-table.model-package: com.newzkl.platform`

首次启动等日志出现 `AutoTable执行结束`，按需补种子数据（账号、字典、商品、权限、RBAC 等），确认后再把 `auto-table.enable` 改回 `false`。

> 全新空库缺少种子数据，不能直接当生产库使用；生产必须走 8.1。

## 9. 日常运维

### 9.1 例行检查（建议每天）

中间件机：

```bash
cd /opt/scm-middleware
docker compose ps
df -h / /opt
free -h
docker system df
curl -fsS http://127.0.0.1:8848/nacos/v1/console/health/readiness && echo
nginx -t
curl -I http://127.0.0.1
```

应用机：

```bash
systemctl status scm --no-pager
df -h /
ss -tlnp | grep -E '9001|11083'
tail -n 100 /opt/scm-app/logs/error/app.log
```

### 9.2 备份

- **RDS**：优先开启自动备份（控制台 → 备份恢复）；手工逻辑备份用 DMS 导出，或在能访问 RDS 的机器执行 `mysqldump`。
- **中间件 MySQL**（Nacos / XXL 数据）：

```bash
mkdir -p /opt/backup
docker exec scm-mysql sh -c 'MYSQL_PWD="$MYSQL_ROOT_PASSWORD" mysqldump -uroot --single-transaction nacos_config' \
  > /opt/backup/nacos_config-$(date +%F-%H%M).sql
docker exec scm-mysql sh -c 'MYSQL_PWD="$MYSQL_ROOT_PASSWORD" mysqldump -uroot --single-transaction xxl_job' \
  > /opt/backup/xxl_job-$(date +%F-%H%M).sql
```

- **Nacos 配置**：控制台「配置导出」定期导出，或依赖上面的 `nacos_config` 备份。
- **应用**：升级前备份 Jar（6.5 节）；`/etc/scm/scm.env` 与 `.env` 存密码库，不入 Git。

### 9.3 常见维护动作

| 场景 | 操作 |
|---|---|
| 改 Nacos 配置 | 控制台发布后，应用侧 `@RefreshScope` 自动生效；不生效则 `systemctl restart scm` |
| 重启单个中间件 | `docker compose restart nacos`（或 `redis` / `namesrv` / `broker` / `xxl-job-admin`） |
| 新增 Topic | 仿 4.8 节执行 `mqadmin updateTopic` |
| Docker 磁盘占用高 | 先 `docker system df` 定位；确认无用后 `docker image prune -f`（只清悬空镜像） |
| 系统盘告警 | 中间件机 Docker 数据应在 `/opt/docker`；应用机重点清 `logs/` 下过期日志与 heap dump |
| 证书 / 域名变更 | 替换中间件机 `/opt/platform/` 证书后 `nginx -t && systemctl reload nginx`；域名变化同步 Nginx `server_name` 与 Nacos `scm.sys.gateway-url` |
| 机器迁移 | 按第 1、3、4 节重建中间件机，改 `.env` 与 Nacos 地址；应用机沿用 Jar |

### 9.4 重启顺序

- 整体重启：先中间件机（Redis → Nacos → RocketMQ → XXL），再应用机。
- 应用会重试 Nacos/RocketMQ，短期顺序颠倒不会丢数据，但会在日志里刷连接失败，属预期。

### 9.5 远程连接中间件 MySQL

compose 已把 3306 映射到 `${BIND_IP}`（如 `192.168.0.74`），公网经 EIP 访问时需安全组放行，来源只填你的公网 IP/32。

MySQL 官方镜像默认只创建 `root@localhost`，远程用 root 会报 1045。建议新建管理账号：

```bash
docker exec -it scm-mysql sh -c 'mysql -uroot -p"$MYSQL_ROOT_PASSWORD"'
```

```sql
CREATE USER IF NOT EXISTS 'scm_dba'@'%' IDENTIFIED BY '<强密码>';
GRANT ALL PRIVILEGES ON nacos_config.* TO 'scm_dba'@'%';
GRANT ALL PRIVILEGES ON xxl_job.* TO 'scm_dba'@'%';
FLUSH PRIVILEGES;
```

客户端连接参数：

| 项 | 值 |
|---|---|
| 主机 | 中间件机公网 EIP |
| 端口 | 3306 |
| 用户 | `scm_dba` |
| 数据库 | `xxl_job` 或 `nacos_config` |

注意：业务库 `platform_scm` 在 RDS，不在这台容器里；它要单独连 RDS。

如确需远程 `root`（不推荐，权限过大），MySQL 官方镜像默认只有 `root@localhost`，需要额外创建：

```sql
CREATE USER IF NOT EXISTS 'root'@'%' IDENTIFIED BY '<与 .env 的 MYSQL_ROOT_PASSWORD 一致>';
GRANT ALL PRIVILEGES ON *.* TO 'root'@'%' WITH GRANT OPTION;
FLUSH PRIVILEGES;
```

`root@'%'` 与 `root@localhost` 是两个独立账号；`IF NOT EXISTS` 遇到已存在的账号不会改密码，需要改密码时用 `ALTER USER 'root'@'%' IDENTIFIED BY '...'`。root 密码要保持与 `.env` 的 `MYSQL_ROOT_PASSWORD` 一致，否则 MySQL 容器健康检查会失败。

本机确认端口已发布：

```bash
docker port scm-mysql
ss -tlnp | grep 3306
```

安全要求：

- 安全组只放行指定 IP，禁止 `0.0.0.0/0`；
- 管理账号密码独立且足够强，不要复用 `.env` 里的业务密码；
- 用完后移除 compose 的 `3306` 映射或改为 `127.0.0.1:3306:3306` + SSH 隧道。

改动端口后执行 `docker compose up -d mysql` 重建容器；数据在 `mysql/data`，不会丢，Nacos / XXL 会自动重连。

## 10. 安全要求

### 10.1 网络

- 华为云安全组只放行 0.3 节列出的来源；RDS 安全组只放行应用机内网 IP。
- 中间件 MySQL 的 3306 如映射到公网，必须只允许指定运维 IP，禁止 `0.0.0.0/0`；用完后建议移除映射或改回回环。
- 中间件机 `.env` 的 `BIND_IP` 填内网 IP，配合 4.9 节 DOCKER-USER 白名单，禁止中间件端口暴露公网。
- 应用机 9001 只允许中间件机访问；阶段一公网只开 80，启用 HTTPS 后再开 443，由中间件机宿主机 Nginx 终止 TLS（SSE 配置见 `nginx/platform.conf.example`）。
- 运维访问 Nacos / XXL 控制台走 SSH 隧道，或单独放行运维网段。

### 10.2 文件与账号

- 中间件机 `.env`、应用机 `/etc/scm/scm.env` 权限必须 `600`，只存本机，不进 Git、不进聊天工具。
- RDS 业务账号 `scm` 只授予 `platform_scm`；中间件 MySQL 的 `nacos` / `xxl_job` 只授予各自库，root 仅容器初始化与运维使用。
- 应用进程使用 `scm` 系统用户（`nologin`），不要用 root 跑 Jar。

### 10.3 默认密码

- XXL-Job 默认 `admin/123456` 必须修改，并同步 Nacos `scm.yml` 的 `xxl.job.password`。
- 中间件 MySQL 的 root、`nacos`、`xxl_job` 密码全部由 `.env` 注入，禁止弱口令；`.env` 权限 600。
- Redis 必须设置 `REDIS_PASSWORD`（compose 已强制 `--requirepass`）。
- Nacos 当前关闭鉴权（`NACOS_AUTH_ENABLE=false`），仅适用于「安全组严格限制 + 内网」场景；如开放给更多来源，必须开启鉴权。

### 10.4 开启 Nacos 鉴权（可选，生产建议）

1. 在 `.env` 增加：

```bash
NACOS_AUTH_TOKEN=<openssl rand -base64 32 的 Base64 串>
NACOS_AUTH_IDENTITY_KEY=<自定义key>
NACOS_AUTH_IDENTITY_VALUE=<自定义value>
```

2. 修改 `docker-compose.yml` 中 nacos 环境变量：

```yaml
NACOS_AUTH_ENABLE: "true"
NACOS_AUTH_TOKEN: ${NACOS_AUTH_TOKEN}
NACOS_AUTH_IDENTITY_KEY: ${NACOS_AUTH_IDENTITY_KEY}
NACOS_AUTH_IDENTITY_VALUE: ${NACOS_AUTH_IDENTITY_VALUE}
```

3. `docker compose up -d nacos` 重建容器。
4. 应用侧在 Nacos 配置中补充用户名/密码（`spring.cloud.nacos.username` / `password`），并 `systemctl restart scm`。
5. 预期：控制台要求登录，应用仍能注册与拉取配置。

### 10.5 日志

- `prod` profile 启动日志会打印短信通行码，限制 `/opt/scm-app/logs` 访问权限（默认 `scm:scm`）。
- Docker 日志已限制 `100m × 3`；应用日志按 Logback 策略滚动，仍需监控磁盘。

## 11. 常见问题

| 现象 | 处理 |
|---|---|
| `apt update` 报 404 / 源不可达 | 按 2.3 节重配华为云 `ubuntu.sources`；检查 DNS `resolvectl status`、出网 EIP |
| `docker: command not found` | 第 3 节未完成或 3.4 安装失败，`apt install -y docker-ce ...` 重跑 |
| `docker compose pull` 超时 / `TLS handshake timeout` | 3.5 节加速器未生效或地址无效；`docker info` 查 Registry Mirrors；或用附录 B 离线导入 |
| `docker info` 的 Docker Root Dir 仍是 `/var/lib/docker` | 3.5 节 `daemon.json` 未生效：`systemctl daemon-reload && systemctl restart docker`，再查 JSON 语法 |
| RocketMQ 报 `Permission denied` | 4.3 节漏了 `chown 3000:3000 rocketmq` |
| Nacos / XXL 反复重启 | 先看 `docker compose ps` 中 mysql 是否 `healthy`；`docker logs --tail 100 scm-mysql`；确认 `.env` 密码与初始化时一致 |
| MySQL 容器初始化失败 | 看 `docker logs scm-mysql`：常见为 `00-init.sh` 带 CRLF、`mysql/data` 属主不是 999、schema 文件缺失（4.1 少传 `mysql/schema/`）；修复后若数据目录仍是半初始化状态，确认可清空后删除 `mysql/data` 内容再重建容器 |
| 改了 Nacos/XXL 数据库密码不生效 | 初始化只在空数据目录执行；确认后清空 `mysql/data` 再 `docker compose up -d --force-recreate mysql`（会丢中间件数据） |
| Nacos/XXL 表数量不对 | 执行 4.7 的 `SHOW TABLES` 检查；为 0 说明初始化脚本未执行，查 `docker logs scm-mysql` |
| 应用连库失败 | `platform-db.yml` 地址/密码错误、RDS 安全组缺应用机 IP、强制 SSL 但 URL 仍 `useSSL=false` |
| 应用仍连旧 Nacos（如 `124.71.x.x`） | `/etc/scm/scm.env` 的 `SPRING_CLOUD_NACOS_*` 未生效；改完 `systemctl restart scm` |
| systemd 启动失败 | `journalctl -u scm -n 200`；重点看 `/opt/java/bin/java -version`、`/etc/scm/scm.env` 存在且格式正确 |
| 启动报 `Could not resolve placeholder 'feishu.tracking.switch'` | `platform-web.yml` 缺少该键 |
| 报找不到 `scm.yml` / `platform-db.yml` | 命名空间 ID 必须 `platform-service`；Group `DEFAULT_GROUP`；6 个 Data ID 必须齐全 |
| `No route info of this topic` | Topic 未建（4.8）、`brokerIP1` 不是 `10.0.0.10`、应用机到 10911 不通；应用侧必须配 `10.0.0.10:9876` |
| `brokerIP1` 显示 `172.x.x.x` | `.env` 的 `MIDDLEWARE_HOST_IP` 未改；改后 `docker compose up -d broker` 重建 |
| XXL 执行器不在线 | 执行器 IP 必须是 `10.0.0.20`；应用机 11083 已放行；accessToken 与 Nacos 一致；`groupIds` 已回填 |
| 表结构为空 / 表很少 | `auto-table.model-package: com.newzkl.platform` 是否生效；首次启动是否等到 `AutoTable执行结束` |
| 登录接口 401 | `platform.secure.skip-url` 未放行登录路径，建议从原环境导出原值 |
| 应用 OOM | 调整 `scm.env` 的 `JAVA_OPTS`，堆内存不超过物理内存一半 |
| 开启 ufw 后 SSH 断开 | 从控制台 VNC 登录，`ufw allow from <运维网段> to any port 22` 后 `ufw reload` |
| 端口 9001/8180 被占用 | `ss -tlnp | grep 9001` 定位进程；应用机与中间件机不要部署到同一台 |

## 附录 A：Ubuntu 24.04 系统源与网络

- 24.04 的源文件是 `/etc/apt/sources.list.d/ubuntu.sources`（deb822 格式），不是 `/etc/apt/sources.list`；两者同时存在会导致重复源警告。
- 华为云镜像默认 DNS 一般可用；若 `apt update` 解析失败：

```bash
resolvectl status
cat /etc/resolv.conf
# 临时验证
ping -c 2 repo.huaweicloud.com
```

- 确认 ECS 已绑定 EIP 或配置 NAT 网关；没有出网时只能走内网镜像源 / 离线安装（附录 B）。
- 时间漂移会影响 TLS、Nacos、RocketMQ，务必保证 2.4 节 `System clock synchronized: yes`。

## 附录 B：离线安装 Docker 与离线导入镜像

适用于 ECS 完全无外网、或 Docker Hub 拉取长期失败的场景。

### B.1 离线安装 Docker（Ubuntu 24.04）

在**另一台能上网、同为 Ubuntu 24.04 amd64** 的机器上：

```bash
# 先按 3.3 节配好 docker 源
mkdir -p /tmp/docker-debs && cd /tmp/docker-debs
apt-get download docker-ce docker-ce-cli containerd.io \
  docker-buildx-plugin docker-compose-plugin
ls *.deb
```

把 `*.deb` 上传到中间件机后：

```bash
cd /tmp/docker-debs
dpkg -i *.deb || apt install -f -y
systemctl enable --now docker
docker compose version
```

> 若 `apt install -f` 仍需联网补依赖，说明下载机与目标机基础包版本不一致；改用与目标机同镜像的临时 ECS 下载。

### B.2 离线导入中间件镜像

在能拉到镜像的机器（已装 Docker）上：

```bash
docker pull redis:7.2-alpine
docker pull nacos/nacos-server:v2.4.3
docker pull apache/rocketmq:5.3.1
docker pull xuxueli/xxl-job-admin:2.4.1
docker pull mysql:8.0.45

docker save -o scm-images.tar \
  redis:7.2-alpine \
  nacos/nacos-server:v2.4.3 \
  apache/rocketmq:5.3.1 \
  xuxueli/xxl-job-admin:2.4.1 \
  mysql:8.0.45
```

上传到中间件机后：

```bash
docker load -i scm-images.tar
docker images
cd /opt/scm-middleware
docker compose up -d          # 不要加 pull，直接用本地镜像
```

预期：`docker images` 能看到 5 个镜像（RocketMQ 镜像被 namesrv / broker 共用），`docker compose ps` 全部 `Up`。Nginx 用 apt 安装，不参与镜像导入。

## 附录 C：上线验收清单

| # | 检查项 | 验证方式 | 通过 |
|---:|---|---|---|
| 1 | 两台 ECS 内网 IP 固定 | 控制台 + `ip a` | ☐ |
| 2 | 安全组按 0.3 节收敛 | 控制台规则截图 | ☐ |
| 3 | RDS 白名单含应用机 IP | 应用机 `nc -vz <RDS> 3306` | ☐ |
| 4 | `/opt` 数据盘自动挂载 | `df -h /opt`、重启后复查 | ☐ |
| 5 | Docker 数据目录在 `/opt/docker` | `docker info` | ☐ |
| 6 | 中间件 6 个容器 `Up`（mysql 为 `healthy`） | `docker compose ps` | ☐ |
| 7 | Nacos 就绪 | readiness 接口返回 200 | ☐ |
| 8 | `platform-topic` 已建且路由正确 | `mqadmin topicRoute` | ☐ |
| 9 | Nacos 6 个 Data ID 齐全且无占位符 | 控制台逐条检查 | ☐ |
| 10 | 应用启动三标志出现 | `journalctl -u scm` | ☐ |
| 11 | Nacos 实例 `10.0.0.20:9001` 健康 | 服务列表 | ☐ |
| 12 | XXL 执行器在线且 `groupIds` 已回填 | 控制台 + `scm.yml` | ☐ |
| 13 | `platform_scm` 表数量正常 | 7.4 节 SQL | ☐ |
| 14 | 9001 返回 401/404 | `curl -i` | ☐ |
| 15 | 密码已入密码库、`.env`/`scm.env` 权限 600 | `ls -l` | ☐ |
| 16 | 中间件 MySQL 表结构 `nacos_config` 12 / `xxl_job` 8 | 4.7 节 `SHOW TABLES` | ☐ |
| 17 | （阶段二）80 跳转 443、HTTPS 首页正常 | `curl -I http/https` | ☐ |
| 18 | （阶段二）`/api` 反代到应用机 9001 正常 | `curl https://<域名>/api/` | ☐ |
| 19 | 宿主机 Nginx 已安装并 80 返回 200 | `nginx -v`、`curl -I http://127.0.0.1` | ☐ |

## 附录 D：Let's Encrypt 证书申请（certbot + DNS 验证）

适用于没有现成证书、但能修改 `ccskzj.cn` DNS 记录的情况。DNS-01 验证不占用 80/443，宿主机 Nginx 可以保持运行。

### D.1 域名规划

当前 Nginx `server_name` 是：

```text
platform.ccskzj.cn
www.platform.ccskzj.cn
```

注意：

- `*.ccskzj.cn` **不覆盖** `www.platform.ccskzj.cn`（二级子域），只覆盖 `platform.ccskzj.cn`、`www.ccskzj.cn`；
- 最稳妥是为两个精确域名同时签发：`-d platform.ccskzj.cn -d www.platform.ccskzj.cn`；
- 如坚持通配符，可申请 `*.platform.ccskzj.cn` + `platform.ccskzj.cn`。

### D.2 安装 certbot

```bash
apt update
apt install -y certbot
certbot --version
```

### D.3 手动 DNS 验证并签发

```bash
certbot certonly --manual --preferred-challenges dns \
  --cert-name platform.ccskzj.cn \
  -d platform.ccskzj.cn -d www.platform.ccskzj.cn \
  -m <你的邮箱> --agree-tos --no-eff-email
```

按提示为每个域名添加 TXT 记录。华为云 DNS：**云解析服务 DNS → 公网域名 → ccskszj.cn → 解析记录集 → 添加记录集**：

| 主机记录 | 类型 | 值 |
|---|---|---|
| `_acme-challenge.platform` | TXT | certbot 输出的随机串 |
| `_acme-challenge.www.platform` | TXT | certbot 输出的随机串 |

验证生效（应显示带引号的 TXT 值）：

```bash
dig +short TXT _acme-challenge.platform.ccskzj.cn
dig +short TXT _acme-challenge.www.platform.ccskzj.cn
```

确认后回终端按回车，证书生成在：

```text
/etc/letsencrypt/live/platform.ccskzj.cn/fullchain.pem
/etc/letsencrypt/live/platform.ccskzj.cn/privkey.pem
```

### D.4 部署到宿主机 Nginx

宿主机 Nginx 读取 `/opt/platform` 下的证书文件，复制后校验并重载：

```bash
install -m 644 /etc/letsencrypt/live/platform.ccskzj.cn/fullchain.pem /opt/platform/fullchain.pem
install -m 600 /etc/letsencrypt/live/platform.ccskzj.cn/privkey.pem  /opt/platform/privkey.pem

nginx -t
systemctl reload nginx
tail -n 50 /var/log/nginx/error.log
```

验证证书与访问：

```bash
openssl x509 -in /opt/platform/fullchain.pem -noout -subject -dates -ext subjectAltName
curl -I https://platform.ccskzj.cn
```

确保 DNS A 记录已指向中间件机 EIP，否则浏览器仍打不开。

### D.5 续期

Let's Encrypt 证书 90 天有效，分两种方式：

**方式一：手动续期（每 90 天）**

重复 D.3，再执行 D.4 的复制与 `systemctl reload nginx`。

**方式二：华为云 DNS API 自动续期（参考 CSDN 文章方案 C）**

思路是用 `--manual-auth-hook` / `--manual-cleanup-hook` 调脚本自动增删 TXT 记录，再由 cron 执行 `certbot renew`。第三方脚本（文中 `jixiwen/certbot-letencrypt-wildcardcertificates-alydns-au`）会持有华为云 DNS AK/SK，使用前必须审查代码并只授予 DNS 权限。

部署钩子脚本 `/usr/local/bin/scm-cert-deploy.sh`：

```bash
#!/usr/bin/env bash
set -e
install -m 644 /etc/letsencrypt/live/platform.ccskzj.cn/fullchain.pem /opt/platform/fullchain.pem
install -m 600 /etc/letsencrypt/live/platform.ccskzj.cn/privkey.pem  /opt/platform/privkey.pem
systemctl reload nginx```

```bash
chmod +x /usr/local/bin/scm-cert-deploy.sh
```

先用 `--dry-run` 验证 hook 能自动加/删 TXT：

```bash
certbot certonly --manual --preferred-challenges dns --dry-run \
  --cert-name platform.ccskzj.cn \
  -d platform.ccskzj.cn -d www.platform.ccskzj.cn \
  --manual-auth-hook "/root/certbot-huawei/au.sh python hwy add" \
  --manual-cleanup-hook "/root/certbot-huawei/au.sh python hwy clean"
```

成功后加入 cron（每天 04:00 检查，剩余 30 天内才续期）：

```cron
0 4 * * * root certbot renew --manual --preferred-challenges dns \
  --deploy-hook "/usr/local/bin/scm-cert-deploy.sh" \
  --manual-auth-hook "/root/certbot-huawei/au.sh python hwy add" \
  --manual-cleanup-hook "/root/certbot-huawei/au.sh python hwy clean"
```

注意 Let's Encrypt 限速（同一注册域名每周最多 5 张新证书），调试阶段优先用 `--dry-run`。

---

维护约定：`deploy/` 下的 `docker-compose.yml`、`.env.example`、`nginx/platform.conf.example`、`scm.service`、`scm.env.example` 与 `nacos/*.yml` 是部署事实来源，修改它们时同步更新本手册对应小节。





