#!/usr/bin/env bash
# 容器首次初始化（数据目录为空）时由 mysql 官方 entrypoint 执行
# 作用：创建 nacos_config / xxl_job 库与业务账号，并导入官方表结构
set -euo pipefail

: "${MYSQL_ROOT_PASSWORD:?MYSQL_ROOT_PASSWORD 未设置}"
: "${NACOS_DB_PASSWORD:?NACOS_DB_PASSWORD 未设置}"
: "${XXL_JOB_DB_PASSWORD:?XXL_JOB_DB_PASSWORD 未设置}"

mysql -uroot -p"${MYSQL_ROOT_PASSWORD}" <<SQL
CREATE DATABASE IF NOT EXISTS nacos_config DEFAULT CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
CREATE DATABASE IF NOT EXISTS xxl_job DEFAULT CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;

CREATE USER IF NOT EXISTS 'nacos'@'%' IDENTIFIED BY '${NACOS_DB_PASSWORD}';
GRANT ALL PRIVILEGES ON nacos_config.* TO 'nacos'@'%';

CREATE USER IF NOT EXISTS 'xxl_job'@'%' IDENTIFIED BY '${XXL_JOB_DB_PASSWORD}';
GRANT ALL PRIVILEGES ON xxl_job.* TO 'xxl_job'@'%';

FLUSH PRIVILEGES;
SQL

mysql -uroot -p"${MYSQL_ROOT_PASSWORD}" nacos_config < /opt/schema/nacos-schema.sql
mysql -uroot -p"${MYSQL_ROOT_PASSWORD}" < /opt/schema/xxl-job-tables.sql

touch /var/lib/mysql/.scm-init-done
