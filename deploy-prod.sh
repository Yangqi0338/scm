#!/bin/bash
# building-scm 生产环境一键部署 (本地 Git Bash 运行)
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

set -euo pipefail

SERVER="root@115.120.251.147"
REMOTE_DIR="/home/prod/platform-service-scm"
BASE_MAIN="/d/project/zhai/Base"
PLUGIN_MAIN="/d/project/zhai/Plugin"
SCM_DIR="/d/project/zhai/building-scm"
JAR_NAME="building-scm-1.0.0-SNAPSHOT.jar"
STAMP_FILE="$SCM_DIR/.deploy-prod-stamp"

MVN=$(command -v mvnd || command -v mvn)
echo "构建工具: $MVN"

# ---- 工作区发现: 主仓 + 所有 worktree, 有未提交改动的优先; 也可用 BASE_DIR=xxx ./deploy-prod.sh 显式指定 ----
pick_repo() {  # $1=主仓路径 $2=显示名; stdout 只输出选定的路径
    local main="$1" name="$2" wt
    local -a cands=()
    while IFS= read -r wt; do
        [ -d "$wt" ] || continue
        if [ -n "$(git -C "$wt" status --porcelain 2>/dev/null | head -1)" ]; then
            cands+=("$wt")
        fi
    done < <(git -C "$main" worktree list --porcelain 2>/dev/null | sed -n 's/^worktree //p')
    if [ "${#cands[@]}" -eq 0 ]; then echo "$main"; return; fi
    if [ "${#cands[@]}" -eq 1 ]; then echo "${cands[0]}"; return; fi
    if [ -t 0 ]; then
        echo "多个 $name 工作区有未提交改动, 选择用哪个构建:" >&2
        local i=1
        for wt in "${cands[@]}"; do echo "  $i) $wt" >&2; i=$((i+1)); done
        echo "  $i) $main (主仓)" >&2
        local sel
        read -r -p "编号 [默认 1]: " sel
        sel=${sel:-1}
        if [ "$sel" -ge 1 ] && [ "$sel" -lt "$i" ] 2>/dev/null; then
            echo "${cands[$((sel-1))]}"
        else
            echo "$main"
        fi
        return
    fi
    echo "${cands[0]}"
}
BASE_DIR="${BASE_DIR:-$(pick_repo "$BASE_MAIN" Base)}"
PLUGIN_DIR="${PLUGIN_DIR:-$(pick_repo "$PLUGIN_MAIN" Plugin)}"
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
    files=$( { git -C "$repo" diff --name-only "$stamp"; git -C "$repo" ls-files --others --exclude-standard; } | sort -u )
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

build_repo() {  # $1=名字 $2=仓目录 $3=FULL|NONE|模块列表
    case "$3" in
        FULL) echo "==> $1 全量构建并 deploy 到云效"
              (cd "$2" && "$MVN" clean deploy -DskipTests -P rdc) ;;
        NONE) echo "==> $1 无变更, 跳过" ;;
        *)    echo "==> $1 变更模块: $3"
              (cd "$2" && "$MVN" deploy -DskipTests -P rdc -pl "$3" -am) ;;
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
"$MVN" clean package -DskipTests
rm -rf dist
java -Djarmode=tools -jar "target/$JAR_NAME" extract --destination dist 2>/dev/null

# 3. 增量上传 (本地 sha256 清单 vs 远端清单, 只传差异)
echo "==> [4/4] 增量同步到 $SERVER:$REMOTE_DIR"
cd dist
find . -type f | sort | xargs sha256sum > /tmp/scm-local.manifest
ssh "$SERVER" "mkdir -p $REMOTE_DIR && cd $REMOTE_DIR && find . -type f ! -path './logs/*' ! -path './tmp/*' ! -name nohup.out ! -name deploy.sh 2>/dev/null | sort | xargs -r sha256sum" > /tmp/scm-remote.manifest || true

# 变化/新增的文件 (本地 Git Bash 的 sha256sum 输出带 * 二进制标记, 统一剥掉再比对)
awk 'NR==FNR { k=$2; sub(/^\*/,"",k); rh[k]=$1; next } { k=$2; sub(/^\*/,"",k); if (!(k in rh) || rh[k]!=$1) print substr(k,3) }' /tmp/scm-remote.manifest /tmp/scm-local.manifest > /tmp/scm-changed.txt
# 远端需要删除的文件 (本地已不存在)
awk 'NR==FNR { k=$2; sub(/^\*/,"",k); lh[k]=1; next } { k=$2; sub(/^\*/,"",k); if (!(k in lh)) print substr(k,3) }' /tmp/scm-local.manifest /tmp/scm-remote.manifest > /tmp/scm-removed.txt

CHANGED=$(wc -l < /tmp/scm-changed.txt)
REMOVED=$(wc -l < /tmp/scm-removed.txt)
echo "    变化 $CHANGED 个文件, 删除 $REMOVED 个文件"

if [ "$CHANGED" -gt 0 ]; then
    # 临时包放 REMOTE_DIR 内且带唯一后缀: 避开 /tmp 权限/多用户残留/并发部署冲突
    UPLOAD_TGZ=".scm-upload-$(date +%s).tgz"
    tar -czf /tmp/scm-upload.tgz -T /tmp/scm-changed.txt
    scp -q /tmp/scm-upload.tgz "$SERVER:$REMOTE_DIR/$UPLOAD_TGZ"
    ssh "$SERVER" "cd $REMOTE_DIR && tar -xzf $UPLOAD_TGZ && rm -f $UPLOAD_TGZ"
    rm -f /tmp/scm-upload.tgz
fi
if [ "$REMOVED" -gt 0 ]; then
    REMOVED_TXT=".scm-removed-$(date +%s).txt"
    scp -q /tmp/scm-removed.txt "$SERVER:$REMOTE_DIR/$REMOVED_TXT"
    ssh "$SERVER" "cd $REMOTE_DIR && while IFS= read -r f; do rm -f \"\$f\"; done < $REMOVED_TXT && rm -f $REMOVED_TXT"
fi

# 4. 同步服务器启停脚本并重启
scp -q "$SCM_DIR/deploy-prod-server.sh" "$SERVER:$REMOTE_DIR/deploy.sh"
ssh "$SERVER" "cd $REMOTE_DIR && sh deploy.sh restart"

# 5. 记录本次部署的 commit 基线 (供下次自动检测 diff)
if [ "$MODE" != "skip" ]; then
    {
        echo "BASE=$(git -C "$BASE_DIR" rev-parse HEAD)"
        echo "PLUGIN=$(git -C "$PLUGIN_DIR" rev-parse HEAD)"
    } > "$STAMP_FILE"
fi

echo "==> 部署完成"
