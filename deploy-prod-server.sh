#!/bin/bash
# platform-service-scm 服务器端启停脚本 (由本地 deploy.sh 自动上传, 勿手改服务器上的副本)
set -e

APP_HOME="/home/prod/platform-service-scm"
PROFILE="prod"
APP_ID=/run/platform-service-scm/app.pid
ARG_STR="-agentlib:jdwp=transport=dt_socket,server=y,suspend=n,address=*:5010"

start() {
    cd "$APP_HOME"
    # 只取顶层薄 jar, 不看 lib/ 里的依赖 jar
    JAR_NAME=$(find . -maxdepth 1 -name '*.jar' | head -1)
    if [ -z "$JAR_NAME" ]; then
        echo "错误: 未找到顶层 jar 文件"
        exit 1
    fi
    sh /usr/local/bin/SetEnv-java.sh
    # prod 的 /tmp 被加了 chattr +i 不可写, JVM 临时目录改到应用目录下 (easyexcel/上传等依赖临时文件)
    mkdir -p "$APP_HOME/tmp"
    echo "Starting platform-service-scm with $JAR_NAME ..."
    nohup java $ARG_STR -Dspring.profiles.active=$PROFILE -Djava.io.tmpdir="$APP_HOME/tmp" -jar "$JAR_NAME" > nohup.out 2>&1 &
    mkdir -p "$(dirname "$APP_ID")"
    echo $! > $APP_ID
    echo "Started with PID $(cat $APP_ID)"
}

stop() {
    if [ -f $APP_ID ]; then
        PID=$(cat $APP_ID)
        if kill -0 "$PID" 2>/dev/null; then
            kill "$PID"
            # 最多等 30 秒优雅退出
            for i in $(seq 1 30); do
                kill -0 "$PID" 2>/dev/null || break
                sleep 1
            done
            kill -9 "$PID" 2>/dev/null || true
            echo "Stopped platform-service-scm"
        else
            echo "Process $PID not running, removing stale pid file"
        fi
        rm -f $APP_ID
    else
        echo "platform-service-scm is not running"
    fi
}

case "$1" in
    start)   start ;;
    stop)    stop ;;
    restart) stop; start ;;
    *) echo "Usage: $0 {start|stop|restart}"; exit 1 ;;
esac
