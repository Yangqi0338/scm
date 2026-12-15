#!/bin/bash
# scm 服务器端启停脚本
# - 由 deploy.sh 上传时，会按 deploy-<服务器>.conf 的值替换下面 DEPLOY_VARS 区，再上传为远端 deploy.sh
# - 也可以手动把 DEPLOY_VARS 区的值替换为对应 deploy-<服务器>.conf 的值，改名为 deploy.sh 后直接在 Linux 使用
# - APP_HOME 取脚本所在目录，便于同一份脚本部署到不同目录
set -e

# ==== DEPLOY_VARS_BEGIN ====
NAME="scm"
PROFILE="prod"
JAVA="java"
PRE_SCRIPT=""
NACOS_ADDR=""
DEBUG_PORT="5010"
# ==== DEPLOY_VARS_END ====

APP_HOME=$(cd "$(dirname "$0")" && pwd)
APP_ID="$APP_HOME/.app.pid"
# 调试端口可在部署端用 JAVA_DEBUG_OPTS="" 关闭
JAVA_DEBUG_OPTS="${JAVA_DEBUG_OPTS--agentlib:jdwp=transport=dt_socket,server=y,suspend=n,address=*:${DEBUG_PORT}}"

start() {
    if [ ! -x "$JAVA" ]; then
        JAVA=$(command -v java || true)
    fi
    if [ -z "$JAVA" ] || [ ! -x "$JAVA" ]; then
        echo "错误: 未找到可执行的 java, 请用 JAVA 指定绝对路径"
        exit 1
    fi

    # 执行预脚本 (如环境初始化, 设置 JAVA_HOME 等)
    if [ -n "$PRE_SCRIPT" ]; then
        echo "执行预脚本: $PRE_SCRIPT"
        eval "$PRE_SCRIPT"
    fi

    cd "$APP_HOME"
    # 只取顶层薄 jar, 不看 lib/ 里的依赖 jar
    JAR_NAME=$(find . -maxdepth 1 -name '*.jar' | head -1)
    if [ -z "$JAR_NAME" ]; then
        echo "错误: 未找到顶层 jar 文件"
        exit 1
    fi

    # 部分环境 /tmp 不可写, JVM 临时目录固定到应用目录下
    mkdir -p "$APP_HOME/tmp" "$APP_HOME/logs"
    NACOS_OPTS=""
    if [ -n "$NACOS_ADDR" ]; then
        NACOS_OPTS="-Dnacos.addr=$NACOS_ADDR"
    fi
    echo "Starting $NAME ($PROFILE) with $JAR_NAME via $JAVA ..."
    nohup "$JAVA" $JAVA_DEBUG_OPTS $NACOS_OPTS -Dspring.profiles.active="$PROFILE" \
        -Djava.io.tmpdir="$APP_HOME/tmp" -jar "$JAR_NAME" > nohup.out 2>&1 &
    echo $! > "$APP_ID"
    echo "Started with PID $(cat "$APP_ID")"
}

stop() {
    if [ -f "$APP_ID" ]; then
        PID=$(cat "$APP_ID")
        if kill -0 "$PID" 2>/dev/null; then
            kill "$PID"
            # 最多等 30 秒优雅退出
            for i in $(seq 1 30); do
                kill -0 "$PID" 2>/dev/null || break
                sleep 1
            done
            kill -9 "$PID" 2>/dev/null || true
            echo "Stopped $NAME"
        else
            echo "Process $PID not running, removing stale pid file"
        fi
        rm -f "$APP_ID"
    else
        echo "$NAME is not running"
    fi
}

case "$1" in
    start)   start ;;
    stop)    stop ;;
    restart) stop; start ;;
    *) echo "Usage: $0 {start|stop|restart}"; exit 1 ;;
esac
