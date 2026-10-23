#!/usr/bin/env bash
# 平台错误日志查询 (服务器端/SSH 均可运行)
#
# 用法:
#   ./query-log.sh <traceId> [keyword ...]
#
# 说明:
#   - traceId 必传; 日志中匹配 [trace:<traceId>]
#   - 只查 logs/error/app*.log (ERROR 日志)
#   - keyword 可传 0..N 个, 全部命中才输出 (AND)
#   - 每个命中块输出前 20 行 + 所有含 com.newzkl.platform 的栈帧
#   - 可用 LOG_DIR 覆盖日志目录, 默认脚本同级 logs/error
set -euo pipefail

usage() {
    cat <<'EOF'
用法: query-log.sh <traceId> [keyword ...]

示例:
  ./query-log.sh 7f3c9a1b2d4e5f60
  ./query-log.sh 7f3c9a1b2d4e5f60 memberPayment OrderRepositoryImpl
  LOG_DIR=/home/dev/platform-service-scm/logs/error ./query-log.sh 7f3c9a1b2d4e5f60
EOF
}

if [ "${1:-}" = "-h" ] || [ "${1:-}" = "--help" ]; then
    usage
    exit 0
fi

TRACE_ID="${1:-}"
if [ -z "$TRACE_ID" ]; then
    usage >&2
    exit 2
fi
shift || true
KEYWORDS=("$@")

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
LOG_DIR="${LOG_DIR:-$SCRIPT_DIR/logs/error}"

shopt -s nullglob
FILES=("$LOG_DIR"/app*.log)
if [ "${#FILES[@]}" -eq 0 ]; then
    echo "未找到错误日志: $LOG_DIR/app*.log" >&2
    exit 1
fi

found=0
for f in "${FILES[@]}"; do
    mapfile -t line_nos < <(grep -nF "[trace:${TRACE_ID}]" "$f" | cut -d: -f1 || true)
    for ln in "${line_nos[@]}"; do
        # 从 trace 行起, 到下一个时间戳行前为一个错误块; 上限 80 行
        block="$(sed -n "${ln},$((ln + 80))p" "$f" \
            | awk 'NR > 1 && /^[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9] / { exit } { print }')"

        ok=1
        for kw in "${KEYWORDS[@]}"; do
            if ! printf '%s\n' "$block" | grep -Fq -- "$kw"; then
                ok=0
                break
            fi
        done
        [ "$ok" -eq 1 ] || continue

        found=1
        echo "=== ${f}:${ln} ==="
        printf '%s\n' "$block" | head -n 20

        frames="$(printf '%s\n' "$block" | grep -F 'com.newzkl.platform' | awk '!seen[$0]++' || true)"
        if [ -n "$frames" ]; then
            echo "--- com.newzkl.platform frames ---"
            printf '%s\n' "$frames" | head -n 20
        fi
    done
done

if [ "$found" -eq 0 ]; then
    echo "未命中: trace=${TRACE_ID} keywords=${KEYWORDS[*]:-<none>} log=${LOG_DIR}" >&2
    exit 1
fi
