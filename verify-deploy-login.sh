#!/bin/bash
# 测试机免密登录自检: 校验环境变量 DEPLOY_PASS (或 deploy.conf 的 PASS) 能否直接登录
#
# 用法:
#   ./verify-deploy-login.sh          读取 SERVER 与密码并尝试 ssh 登录
#
# 机制与 deploy.sh 一致: 脚本自身兼任 ssh 的 askpass 助手, 密码优先取环境变量 DEPLOY_PASS

set -uo pipefail

SCM_DIR="$(cd "$(dirname "$0")" && pwd)"
CONF="$SCM_DIR/deploy.conf"

# SERVER 取自 deploy.conf; PASS 优先环境变量 DEPLOY_PASS, 其次 deploy.conf 的 PASS= 行
SERVER=$(grep -m1 '^SERVER=' "$CONF" 2>/dev/null | sed 's/^SERVER=//; s/^"//; s/"$//')
PASS="${DEPLOY_PASS:-}"
if [ -z "$PASS" ]; then
    PASS=$(grep -m1 '^PASS=' "$CONF" 2>/dev/null | sed 's/^PASS=//; s/^"//; s/"$//')
fi

# ssh 反向调用自身时, 直接把密码吐给 ssh
if [ "${DEPLOY_ASKPASS:-}" = "1" ]; then
    printf '%s\n' "$PASS"
    exit 0
fi

if [ -z "$PASS" ]; then
    echo "跳过: 环境变量 DEPLOY_PASS 与 $CONF 的 PASS 均为空, 请先设置真实密码"
    exit 1
fi

echo "校验 $SERVER (密码取自环境变量/配置, 长度 ${#PASS})"
set +e
out=$(DEPLOY_ASKPASS=1 SSH_ASKPASS="$SCM_DIR/$(basename "$0")" SSH_ASKPASS_REQUIRE=force \
      ssh -o NumberOfPasswordPrompts=1 -o ConnectTimeout=10 "$SERVER" 'echo LOGIN_OK' 2>&1)
rc=$?
set -e

if [ "$rc" -eq 0 ] && grep -q LOGIN_OK <<< "$out"; then
    echo "OK: 密码正确, ssh 免交互登录成功"
else
    echo "FAIL: 登录失败 (ssh 退出码 $rc)"
    grep -v 'post-quantum\|store now, decrypt later\|may need to be upgraded' <<< "$out" | tail -3
    exit 1
fi