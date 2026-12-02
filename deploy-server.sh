#!/bin/bash
# scm 服务器端启停脚本 (由 deploy.sh 自动上传为远端 deploy.sh, 勿手改服务器上的副本)
# 与 deploy.sh 的区别: APP_HOME 取脚本所在目录, PROFILE / JAVA_BIN / APP_NAME 由部署端传入,
# 所以同一份脚本可服务多台目录不同的服务器
set -e

APP_HOME=$(cd "$(dirname "$0")" && pwd)
APP_NAME="${APP_NAME:-scm}"
PROFILE="${PROFILE:-prod}"
JAVA_BIN="${JAVA_BIN:-/opt/java/bin/java}"
APP_ID="$APP_HOME/.app.pid"
# 调试端口可在部署端用 JAVA_DEBUG_OPTS="" 关闭
JAVA_DEBUG_OPTS="${JAVA_DEBUG_OPTS--agentlib:jdwp=transport=dt_socket,server=y,suspend=n,address=*:5010}"

start() {
    if [ ! -x "$JAVA_BIN" ]; then
        JAVA_BIN=$(command -v java || true)
    fi
    if [ -z "$JAVA_BIN" ] || [ ! -x "$JAVA_BIN" ]; then
        echo "错误: 未找到可执行的 java, 请用 JAVA_BIN 指定绝对路径"
        exit 1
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
    echo "Starting $APP_NAME ($PROFILE) with $JAR_NAME via $JAVA_BIN ..."
    nohup "$JAVA_BIN" $JAVA_DEBUG_OPTS -Dspring.profiles.active="$PROFILE" \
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
            echo "Stopped $APP_NAME"
        else
            echo "Process $PID not running, removing stale pid file"
        fi
        rm -f "$APP_ID"
    else
        echo "$APP_NAME is not running"
    fi
}

case "$1" in
    start)   start ;;
    stop)    stop ;;
    restart) stop; start ;;
    *) echo "Usage: $0 {start|stop|restart}"; exit 1 ;;
esac
