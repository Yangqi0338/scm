#!/bin/bash
# scm 多服务器一键部署 (本地 Git Bash 运行)
#
# 用法:
#   ./deploy-scm.sh                         交互选择服务器与 Base/Plugin 处理方式
#   ./deploy-scm.sh --server dev            直接指定服务器 (免交互)
#   ./deploy-scm.sh --list                  列出可用服务器
#   ./deploy-scm.sh --server dev --with-base    全量构建 Base+Plugin
#   ./deploy-scm.sh --server dev --skip-base    跳过 Base+Plugin, 只构建 scm
#
#   Base/Plugin 交互选项:
#     a) 自动检测变更模块精准构建 (默认, 依赖 .deploy-stamp.<服务器>)
#     f) 全量构建
#     s) 跳过, 只构建 scm
#
# 机制: 分层解压 (薄 jar + lib/) + sha256 增量上传, 日常发版只传变化的文件
# 配置:
#   deploy.conf              本机目录/密码
#   deploy-servers.conf      服务器清单 (SERVERS 列表)
#   deploy-<servername>.conf 服务器配置 (NAME/HOST/REMOTE_DIR/PROFILE/JAVA/PRE_SCRIPT/NACOS_ADDR/DEBUG_PORT)
#                            上传时会用其中的运行参数替换 deploy-server.sh 的 DEPLOY_VARS 区，生成远端独立 deploy.sh

set -euo pipefail

# ssh/scp 反向调用本脚本作为 askpass 助手时, 直接输出父进程已解析好的密码
# 必须放在参数解析之前: ssh 会把密码提示串作为参数传入, 否则会被当成非法参数
if [ "${DEPLOY_ASKPASS:-}" = "1" ]; then
    printf '%s\n' "${DEPLOY_PASS_RESOLVED:-}"
    exit 0
fi

usage() {
    sed -n '2,19p' "$0" | sed 's/^# \{0,1\}//'
}

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
CONF="$SCRIPT_DIR/deploy.conf"
SERVERS_MD="$SCRIPT_DIR/deploy-servers.md"

# ---- 参数解析 ----
TARGET=""
MODE=""
LIST_ONLY=""
while [ $# -gt 0 ]; do
    case "$1" in
        --server|-s)
            TARGET="${2:-}"
            if [ -z "$TARGET" ]; then
                echo "错误: --server 需要服务器名称"
                exit 1
            fi
            shift 2
            ;;
        --with-base) MODE=full; shift ;;
        --skip-base) MODE=skip; shift ;;
        --list)      LIST_ONLY=1; shift ;;
        -h|--help)   usage; exit 0 ;;
        *) echo "错误: 未知参数 $1"; usage >&2; exit 1 ;;
    esac
done

# ---- 服务器清单 (从 deploy-servers.md 解析) ----
if [ ! -f "$SERVERS_MD" ]; then
    echo "错误: 缺少服务器清单 $SERVERS_MD"
    exit 1
fi
# 从 md 中提取 "- servername" 格式的列表项
SERVERS=$(grep '^ *- ' "$SERVERS_MD" | sed 's/^ *- //' | tr '\n' ' ' | sed 's/ $//')

if [ -z "${SERVERS:-}" ]; then
    echo "错误: $SERVERS_MD 中未找到服务器配置"
    exit 1
fi

list_targets() {
    local i=1 s conf_file host dir profile
    for s in $SERVERS; do
        conf_file="$SCRIPT_DIR/deploy-${s}.conf"
        if [ ! -f "$conf_file" ]; then
            echo "  $i) $s - 配置文件缺失: $conf_file" >&2
            i=$((i + 1))
            continue
        fi
        # 临时加载配置文件获取信息
        (
            . "$conf_file"
            printf '  %d) %-10s %-24s %s (profile=%s)\n' "$i" "$s" "$HOST" "$REMOTE_DIR" "$PROFILE"
        )
        i=$((i + 1))
    done
}

load_target() {
    if ! [[ "$TARGET" =~ ^[A-Za-z][A-Za-z0-9_]*$ ]]; then
        echo "错误: 非法服务器名称 '$TARGET' (只能字母开头, 只含字母/数字/下划线)"
        exit 1
    fi
    local found="" s
    for s in $SERVERS; do
        [ "$s" = "$TARGET" ] && found=1
    done
    if [ -z "$found" ]; then
        echo "错误: 服务器 '$TARGET' 不在 SERVERS 列表中"
        list_targets
        exit 1
    fi

    local target_conf="$SCRIPT_DIR/deploy-${TARGET}.conf"
    if [ ! -f "$target_conf" ]; then
        echo "错误: 缺少服务器配置文件 $target_conf"
        exit 1
    fi

    # 加载服务器配置
    # shellcheck source=/dev/null
    . "$target_conf"

    # 检查必需配置
    if [ -z "${HOST:-}" ] || [ -z "${REMOTE_DIR:-}" ] || [ -z "${PROFILE:-}" ] || [ -z "${NAME:-}" ]; then
        echo "错误: 服务器 '$TARGET' 配置文件 $target_conf 缺少必需变量 NAME / HOST / REMOTE_DIR / PROFILE"
        exit 1
    fi

    SERVER="$HOST"
    TARGET_PASS="${PASS:-}"
    NAME="${NAME:-scm}"
    JAVA="${JAVA:-java}"
    PRE_SCRIPT="${PRE_SCRIPT:-}"
    NACOS_ADDR="${NACOS_ADDR:-}"
    DEBUG_PORT="${DEBUG_PORT:-5010}"
}

sh_single_quote() {
    local value="$1"
    printf "'%s'" "${value//\'/\'\\\'\'}"
}

# 用 deploy-<server>.conf 的运行参数替换 deploy-server.sh 的 DEPLOY_VARS 区，生成远端可独立使用的 deploy.sh
render_remote_deploy_script() {
    local template="$1" out="$2" block="$DEPLOY_TMP/deploy-vars.block"
    if ! grep -q '^# ==== DEPLOY_VARS_BEGIN ====$' "$template"; then
        echo "错误: deploy-server.sh 缺少 DEPLOY_VARS_BEGIN 标记" >&2
        exit 1
    fi
    {
        echo "NAME=$(sh_single_quote "$NAME")"
        echo "PROFILE=$(sh_single_quote "$PROFILE")"
        echo "JAVA=$(sh_single_quote "$JAVA")"
        echo "PRE_SCRIPT=$(sh_single_quote "$PRE_SCRIPT")"
        echo "NACOS_ADDR=$(sh_single_quote "$NACOS_ADDR")"
        echo "DEBUG_PORT=$(sh_single_quote "$DEBUG_PORT")"
    } > "$block"
    awk -v blockfile="$block" '
        BEGIN { while ((getline line < blockfile) > 0) block = block line ORS }
        /^# ==== DEPLOY_VARS_BEGIN ====$/ { print; printf "%s", block; skip = 1; next }
        /^# ==== DEPLOY_VARS_END ====$/ { skip = 0 }
        !skip { print }
    ' "$template" > "$out"
}

if [ -n "$LIST_ONLY" ]; then
    echo "可用服务器:"
    list_targets
    exit 0
fi

# ---- 选择服务器: 参数优先, 否则交互菜单 ----
if [ -z "$TARGET" ]; then
    if [ -t 0 ]; then
        echo "请选择部署目标服务器:"
        list_targets
        read -r -p "输入序号或名称: " ans
        case "$ans" in
            '')
                echo "错误: 未选择服务器"
                exit 1
                ;;
            *[!0-9]*)
                TARGET="$ans"
                ;;
            *)
                local_i=1
                for s in $SERVERS; do
                    if [ "$local_i" = "$ans" ]; then
                        TARGET="$s"
                        break
                    fi
                    local_i=$((local_i + 1))
                done
                if [ -z "$TARGET" ]; then
                    echo "错误: 序号 '$ans' 超出范围"
                    exit 1
                fi
                ;;
        esac
    else
        echo "错误: 非交互环境必须用 --server <名称> 指定服务器"
        list_targets >&2
        exit 1
    fi
fi
load_target
echo "部署目标: $TARGET ($SERVER:$REMOTE_DIR, profile=$PROFILE)"

# ---- 本机配置 (目录) ----
if [ ! -f "$CONF" ]; then
    echo "错误: 缺少本机配置 $CONF"
    echo "请先执行 cp deploy.conf.example deploy.conf 并按本机目录修改"
    exit 1
fi
# shellcheck source=/dev/null
. "$CONF"

missing=""
for v in BASE_DIR PLUGIN_DIR DIR JAR_NAME; do
    eval "vval=\${$v:-}"
    [ -n "$vval" ] || missing="$missing $v"
done
if [ -n "$missing" ]; then
    echo "错误: $CONF 缺少配置:$missing"
    exit 1
fi

STAMP_FILE="$DIR/.deploy-stamp.$TARGET"
DEPLOY_TMP="$DIR/target/.deploy-tmp"

# ---- 密码处理: 优先 deploy-<servername>.conf 的 PASS, 其次环境变量 DEPLOY_PASS ----
PASS="${TARGET_PASS:-${DEPLOY_PASS:-}}"
SELF="$SCRIPT_DIR/$(basename "$0")"
if [ -n "$PASS" ]; then
    export DEPLOY_ASKPASS=1 SSH_ASKPASS="$SELF" SSH_ASKPASS_REQUIRE=force
    export DEPLOY_PASS_RESOLVED="$PASS"
    echo "认证方式: 密码已配置 (目标 $TARGET, 免交互)"
else
    echo "认证方式: 密码为空, 回退为交互输入密码"
fi

# ---- Nacos 地址处理: 优先 deploy-<servername>.conf 的 NACOS_ADDR ----
if [ -n "${NACOS_ADDR:-}" ]; then
    echo "Nacos 地址: $NACOS_ADDR (将写入远端 deploy.sh: -Dnacos.addr)"
fi

# 默认使用 mvnd，临时切换到 Maven 可设置 MAVEN_CMD=mvn
MVN="${MAVEN_CMD:-mvnd}"
if ! command -v "$MVN" >/dev/null 2>&1; then
    echo "未找到构建工具 $MVN，请检查 PATH 或设置 MAVEN_CMD=mvn" >&2
    exit 1
fi
echo "构建工具: $MVN"
echo "Base 工作区: $BASE_DIR"
echo "Plugin 工作区: $PLUGIN_DIR"

# ---- Base/Plugin 处理方式 ----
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
cd "$DIR"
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
echo "==> [4/4] 增量同步到 $TARGET ($SERVER:$REMOTE_DIR)"
mkdir -p "$DEPLOY_TMP"   # 在 clean package 之后创建, 否则会被 clean 掉
cd dist
find . -type f | sort | xargs sha256sum > "$DEPLOY_TMP"/scm-local.manifest
ssh "$SERVER" "mkdir -p $REMOTE_DIR && cd $REMOTE_DIR && find . -type f ! -path './logs/*' ! -path './tmp/*' ! -name nohup.out ! -name deploy.sh ! -name query-log.sh ! -name .app.pid 2>/dev/null | sort | xargs -r sha256sum" > "$DEPLOY_TMP"/scm-remote.manifest || true

# 变化/新增的文件 (本地 Git Bash 的 sha256sum 输出带 * 二进制标记, 统一剥掉再比对)
# 用 FILENAME 而非 NR==FNR 判断输入文件: 新服务器远端清单为空时 NR==FNR 会误判, 导致全部文件被跳过
awk 'FILENAME==ARGV[1] { k=$2; sub(/^\*/,"",k); rh[k]=$1; next } { k=$2; sub(/^\*/,"",k); if (!(k in rh) || rh[k]!=$1) print substr(k,3) }' "$DEPLOY_TMP"/scm-remote.manifest "$DEPLOY_TMP"/scm-local.manifest > "$DEPLOY_TMP"/scm-changed.txt
# 远端需要删除的文件 (本地已不存在)
awk 'FILENAME==ARGV[1] { k=$2; sub(/^\*/,"",k); lh[k]=1; next } { k=$2; sub(/^\*/,"",k); if (!(k in lh)) print substr(k,3) }' "$DEPLOY_TMP"/scm-local.manifest "$DEPLOY_TMP"/scm-remote.manifest > "$DEPLOY_TMP"/scm-removed.txt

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
# 同时把当前 deploy-<server>.conf 的运行参数写入 deploy-server.sh 的 DEPLOY_VARS 区，
# 生成可在服务器上直接 `sh deploy.sh start|stop|restart` 使用的独立脚本
tr -d '\r' < "$SCRIPT_DIR/deploy-server.sh" > "$DEPLOY_TMP/deploy-server.template"
render_remote_deploy_script "$DEPLOY_TMP/deploy-server.template" "$DEPLOY_TMP/deploy.sh"
scp -q "$DEPLOY_TMP/deploy.sh" "$SERVER:$REMOTE_DIR/deploy.sh"
if [ -f "$SCRIPT_DIR/query-log.sh" ]; then
    tr -d '\r' < "$SCRIPT_DIR/query-log.sh" > "$DEPLOY_TMP/query-log.sh"
    scp -q "$DEPLOY_TMP/query-log.sh" "$SERVER:$REMOTE_DIR/query-log.sh"
    ssh "$SERVER" "chmod +x $REMOTE_DIR/query-log.sh"
fi
ssh "$SERVER" "chmod +x $REMOTE_DIR/deploy.sh && cd $REMOTE_DIR && sh deploy.sh restart"

# 5. 记录本次部署的 commit 基线 (供下次自动检测 diff, 按服务器各存一份)
if [ "$MODE" != "skip" ]; then
    {
        echo "BASE=$(git -C "$BASE_DIR" rev-parse HEAD)"
        echo "PLUGIN=$(git -C "$PLUGIN_DIR" rev-parse HEAD)"
    } > "$STAMP_FILE"
fi

echo "==> 部署完成: $TARGET ($SERVER:$REMOTE_DIR)"
