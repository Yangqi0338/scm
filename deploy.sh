#!/bin/bash
# building-scm 测试环境一键部署 (本地 Git Bash 运行)
#
# 用法:
#   ./deploy.sh                交互选择 Base/Plugin 处理方式:
#                                a) 自动检测变更模块精准构建 (默认, 依赖 .deploy-stamp)
#                                f) 全量构建
#                                s) 跳过, 只构建 scm
#   ./deploy.sh --with-base    直接全量构建 Base+Plugin (免交互)
#   ./deploy.sh --skip-base    直接跳过 Base+Plugin (免交互)
#
# 机制: 分层解压 (薄 jar + lib/) + sha256 增量上传, 日常发版只传变化的文件
# 注意: Base/Plugin 改了代码必须先构建 install/deploy, 否则 scm 打出来的包是旧的
# 跳过测试用 -Dmaven.test.skip=true: -DskipTests 只跳过执行, 仍会 testCompile 并因测试源码错误中断
# 配置: 本机目录/服务器读同目录 deploy.conf (不提交), 密码建议放环境变量 DEPLOY_PASS 防泄露

set -euo pipefail

# 本机目录/服务器配置放同目录 deploy.conf (已 gitignore, 每人一份); 密码用环境变量 DEPLOY_PASS
# 首次使用: cp deploy.conf.example deploy.conf 后按本机情况修改
SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
CONF="$SCRIPT_DIR/deploy.conf"
if [ ! -f "$CONF" ]; then
    echo "错误: 缺少本机配置 $CONF"
    echo "请先执行 cp deploy.conf.example deploy.conf 并按本机目录/服务器/密码修改"
    exit 1
fi
# shellcheck source=/dev/null
. "$CONF"

missing=""
for v in SERVER REMOTE_DIR BASE_DIR PLUGIN_DIR SCM_DIR JAR_NAME; do
    eval "vval=\${$v:-}"
    [ -n "$vval" ] || missing="$missing $v"
done
if [ -n "$missing" ]; then
    echo "错误: $CONF 缺少配置:$missing"
    exit 1
fi

STAMP_FILE="$SCM_DIR/.deploy-stamp"
DEPLOY_TMP="$SCM_DIR/target/.deploy-tmp"

# ---- 免密登录: 密码优先取环境变量 DEPLOY_PASS, 其次 deploy.conf 的 PASS (都空则回退交互输入) ----
PASS="${DEPLOY_PASS:-${PASS:-}}"
export DEPLOY_PASS="$PASS"   # 供 ssh askpass 反向调用自身时继承
SELF="$SCRIPT_DIR/$(basename "$0")"
# 本脚本兼任 askpass 助手: ssh 反向调用自身并带上 DEPLOY_ASKPASS=1 时, 直接输出密码
if [ "${DEPLOY_ASKPASS:-}" = "1" ]; then
    printf '%s\n' "$PASS"
    exit 0
fi
if [ -n "$PASS" ]; then
    export DEPLOY_ASKPASS=1 SSH_ASKPASS="$SELF" SSH_ASKPASS_REQUIRE=force
    echo "认证方式: 环境变量/配置内置密码 (免交互)"
else
    echo "认证方式: 密码为空, 回退为交互输入密码"
fi

MVN=$(command -v mvnd || command -v mvn)
echo "构建工具: $MVN"
echo "Base 工作区: $BASE_DIR"
echo "Plugin 工作区: $PLUGIN_DIR"

# ---- 三档选择 ----
MODE=""
case "${1:-}" in
    --with-base) MODE=full ;;
    --skip-base) MODE=skip ;;
esac
if [ -z "$MODE" ]; then
    if [ -t 0 ]; then
        echo "Base/Plugin 处理方式:"
        echo "  a) 自动检测变更模块, 精准构建 (默认)"
        echo "  f) 全量构建 (拿不准/改了根pom/bom 时选这个)"
        echo "  s) 跳过, 只构建 scm"
        read -r -p "选择 [a/f/s]: " ans
        case "$ans" in
            f|F) MODE=full ;;
            s|S) MODE=skip ;;
            *)   MODE=auto ;;
        esac
    else
        MODE=auto
    fi
fi
echo "Base/Plugin 模式: $MODE"

# ---- 变更模块检测: 输出 FULL(需全量) / NONE(无变更) / 逗号分隔模块路径 ----
detect_modules() {
    local repo="$1" stamp="$2" files f d
    if [ -z "$stamp" ] || ! git -C "$repo" cat-file -e "${stamp}^{commit}" 2>/dev/null; then
        echo "FULL"; return   # 无 stamp 或 stamp 失效(切分支/重clone), 兜底全量
    fi
    # quotePath=false: 中文/特殊字符文件名默认会被 git 加引号转义, 导致下方 dirname 向上找不到 pom 而误判 FULL
    files=$( { git -C "$repo" -c core.quotePath=false diff --name-only "$stamp"; git -C "$repo" -c core.quotePath=false ls-files --others --exclude-standard; } | sort -u )
    if [ -z "$files" ]; then
        echo "NONE"; return
    fi
    local mods=""
    while IFS= read -r f; do
        d=$(dirname "$f")
        # 向上找最近的含 pom.xml 的目录 = 变更所属模块
        while [ "$d" != "." ] && [ ! -f "$repo/$d/pom.xml" ]; do d=$(dirname "$d"); done
        if [ "$d" = "." ] || [ "$d" = "bom" ]; then
            echo "FULL"; return   # 根 pom / bom 是全局件, 兜底全量
        fi
        mods="$mods$d\n"
    done <<< "$files"
    printf '%b' "$mods" | sort -u | paste -sd,
}

# 必须禁用 maven build cache: 命中缓存会还原出 0 class 的空壳 jar(如 ddd-model),
# 下游模块编译报"程序包不存在"; clean 无法绕过, 只有该参数能强制真编译
build_repo() {  # $1=名字 $2=仓目录 $3=FULL|NONE|模块列表
    case "$3" in
        FULL) echo "==> $1 全量构建并 deploy 到云效"
              (cd "$2" && "$MVN" clean deploy -Dmaven.test.skip=true -Dmaven.build.cache.enabled=false -P rdc) ;;
        NONE) echo "==> $1 无变更, 跳过" ;;
        *)    echo "==> $1 变更模块: $3"
              (cd "$2" && "$MVN" clean deploy -Dmaven.test.skip=true -Dmaven.build.cache.enabled=false -P rdc -pl "$3" -am) ;;
    esac
}

# 1. 按序构建上游仓 (顺序不可乱: Base -> Plugin -> scm)
BASE_STAMP=$(grep '^BASE=' "$STAMP_FILE" 2>/dev/null | cut -d= -f2 || true)
PLUGIN_STAMP=$(grep '^PLUGIN=' "$STAMP_FILE" 2>/dev/null | cut -d= -f2 || true)

if [ "$MODE" = "skip" ]; then
    echo "==> [1/4] 跳过 Base (已选择)"
    echo "==> [2/4] 跳过 Plugin (已选择)"
elif [ "$MODE" = "full" ]; then
    build_repo "[1/4] Base" "$BASE_DIR" FULL
    build_repo "[2/4] Plugin" "$PLUGIN_DIR" FULL
else
    build_repo "[1/4] Base" "$BASE_DIR" "$(detect_modules "$BASE_DIR" "$BASE_STAMP")"
    build_repo "[2/4] Plugin" "$PLUGIN_DIR" "$(detect_modules "$PLUGIN_DIR" "$PLUGIN_STAMP")"
fi

# 2. 构建 scm 并分层解压
# 注意: 必须 clean —— 裸 package 时 maven-jar-plugin 检测归档无变化会跳过写入,
# SNAPSHOT 依赖内容更新(文件名不变)不会触发重打包, 会把旧的嵌套依赖发上去
echo "==> [3/4] 打包 scm 并解压分层"
cd "$SCM_DIR"
"$MVN" clean package -Dmaven.test.skip=true
rm -rf dist
java -Djarmode=tools -jar "target/$JAR_NAME" extract --destination dist 2>/dev/null

# 打包事故防御: lib 里"有源码资源但几乎没有 class"的模块 jar = 半成品, 直接中止不上传
bad=""
for j in dist/lib/*-SNAPSHOT.jar; do
    counts=$(unzip -l "$j" | awk '/\.class$/ {c++} /\.java$/ {j++} END {print (c+0)" "(j+0)}')
    if [ "${counts#* }" -ge 5 ] && [ "${counts%% *}" -le 1 ]; then
        bad="$bad $(basename "$j")(class=${counts%% *}/java=${counts#* })"
    fi
done
if [ -n "$bad" ]; then
    echo "错误: 以下模块 jar 是半成品:$bad"
    echo "原因通常是构建并发/缓存污染, 对对应模块单独 clean install 后重跑本脚本"
    exit 1
fi

# 3. 增量上传 (本地 sha256 清单 vs 远端清单, 只传差异)
echo "==> [4/4] 增量同步到 $SERVER:$REMOTE_DIR"
mkdir -p "$DEPLOY_TMP"   # 在 clean package 之后创建, 否则会被 clean 掉
cd dist
find . -type f | sort | xargs sha256sum > "$DEPLOY_TMP"/scm-local.manifest
ssh "$SERVER" "mkdir -p $REMOTE_DIR && cd $REMOTE_DIR && find . -type f ! -path './logs/*' ! -path './tmp/*' ! -name nohup.out ! -name deploy.sh 2>/dev/null | sort | xargs -r sha256sum" > "$DEPLOY_TMP"/scm-remote.manifest || true

# 变化/新增的文件 (本地 Git Bash 的 sha256sum 输出带 * 二进制标记, 统一剥掉再比对)
awk 'NR==FNR { k=$2; sub(/^\*/,"",k); rh[k]=$1; next } { k=$2; sub(/^\*/,"",k); if (!(k in rh) || rh[k]!=$1) print substr(k,3) }' "$DEPLOY_TMP"/scm-remote.manifest "$DEPLOY_TMP"/scm-local.manifest > "$DEPLOY_TMP"/scm-changed.txt
# 远端需要删除的文件 (本地已不存在)
awk 'NR==FNR { k=$2; sub(/^\*/,"",k); lh[k]=1; next } { k=$2; sub(/^\*/,"",k); if (!(k in lh)) print substr(k,3) }' "$DEPLOY_TMP"/scm-local.manifest "$DEPLOY_TMP"/scm-remote.manifest > "$DEPLOY_TMP"/scm-removed.txt

CHANGED=$(wc -l < "$DEPLOY_TMP"/scm-changed.txt)
REMOVED=$(wc -l < "$DEPLOY_TMP"/scm-removed.txt)
echo "    变化 $CHANGED 个文件, 删除 $REMOVED 个文件"

if [ "$CHANGED" -gt 0 ]; then
    # 临时包放 REMOTE_DIR 内且带唯一后缀: 避开 /tmp 权限/多用户残留/并发部署冲突
    UPLOAD_TGZ=".scm-upload-$(date +%s).tgz"
    tar -czf "$DEPLOY_TMP"/scm-upload.tgz -T "$DEPLOY_TMP"/scm-changed.txt
    scp -q "$DEPLOY_TMP"/scm-upload.tgz "$SERVER:$REMOTE_DIR/$UPLOAD_TGZ"
    ssh "$SERVER" "cd $REMOTE_DIR && tar -xzf $UPLOAD_TGZ && rm -f $UPLOAD_TGZ"
    rm -f "$DEPLOY_TMP"/scm-upload.tgz
fi
if [ "$REMOVED" -gt 0 ]; then
    REMOVED_TXT=".scm-removed-$(date +%s).txt"
    scp -q "$DEPLOY_TMP"/scm-removed.txt "$SERVER:$REMOTE_DIR/$REMOVED_TXT"
    ssh "$SERVER" "cd $REMOTE_DIR && while IFS= read -r f; do rm -f \"\$f\"; done < $REMOVED_TXT && rm -f $REMOVED_TXT"
fi

# 4. 同步服务器启停/排障脚本并重启
# 远端用 dash 解析, 本地 CRLF 直传会让远端报 "set: -: invalid option", 上传前先剥掉 \r
tr -d '\r' < "$SCM_DIR/deploy-server.sh" > "$DEPLOY_TMP/deploy.sh"
scp -q "$DEPLOY_TMP/deploy.sh" "$SERVER:$REMOTE_DIR/deploy.sh"
# 同步只读排障脚本; 远端统一 LF 与可执行权限
tr -d '\r' < "$SCM_DIR/query-log.sh" > "$DEPLOY_TMP/query-log.sh"
scp -q "$DEPLOY_TMP/query-log.sh" "$SERVER:$REMOTE_DIR/query-log.sh"
ssh "$SERVER" "chmod +x $REMOTE_DIR/query-log.sh"
ssh "$SERVER" "cd $REMOTE_DIR && sh deploy.sh restart"

# 5. 记录本次部署的 commit 基线 (供下次自动检测 diff)
if [ "$MODE" != "skip" ]; then
    {
        echo "BASE=$(git -C "$BASE_DIR" rev-parse HEAD)"
        echo "PLUGIN=$(git -C "$PLUGIN_DIR" rev-parse HEAD)"
    } > "$STAMP_FILE"
fi

echo "==> 部署完成"
