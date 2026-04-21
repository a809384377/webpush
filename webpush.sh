#!/usr/bin/env bash
set -euo pipefail

# ──────────────────────────────────────────────────────────────
# webpush — 将本地 HTML 文件/目录一键发布到腾讯云 COS
# ──────────────────────────────────────────────────────────────

VERSION="1.0.0"
CONFIG_DIR="$HOME/.webpush"
CONFIG_FILE="$CONFIG_DIR/config"
SCRIPT_DIR="$(cd "$(dirname "$(readlink -f "$0" 2>/dev/null || python3 -c "import os,sys; print(os.path.realpath(sys.argv[1]))" "$0")")" && pwd)"

# ── 颜色 ─────────────────────────────────────────────────────
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[0;33m'
CYAN='\033[0;36m'
BOLD='\033[1m'
NC='\033[0m'

info()  { printf "${CYAN}[info]${NC}  %s\n" "$*"; }
ok()    { printf "${GREEN}[done]${NC}  %s\n" "$*"; }
warn()  { printf "${YELLOW}[warn]${NC}  %s\n" "$*"; }
err()   { printf "${RED}[error]${NC} %s\n" "$*" >&2; }

# ── 帮助 ─────────────────────────────────────────────────────
usage() {
    cat <<'EOF'
webpush — 本地 HTML 一键发布到线上

用法:
  webpush <file|dir> --project <name> [--name <page-name>] [--desc <description>]
  webpush --list
  webpush --delete <project-name>
  webpush --init

选项:
  <file|dir>          要发布的 HTML 文件或包含静态资源的目录
  -p, --project       项目名称（URL 路径中的目录名）
  -n, --name          页面名称（默认用原文件名；目录模式忽略此项）
  -d, --desc          项目描述（首次创建时使用）
  --list              列出所有已发布的项目
  --delete <name>     删除指定项目
  --init              初始化配置文件
  -h, --help          显示帮助
  -v, --version       显示版本

示例:
  webpush ./report.html --project q1-report
  webpush ./dist/ --project dashboard --desc "销售数据面板"
  webpush ./output.html -p demo -n monthly-report
EOF
}

# ── 加载配置 ──────────────────────────────────────────────────
load_config() {
    if [[ ! -f "$CONFIG_FILE" ]]; then
        printf "${RED}[miss]${NC} ~/.webpush/config 不存在 → 需要提供: COS_BUCKET, COS_REGION, CUSTOM_DOMAIN(可选)\n" >&2
        err "请运行 webpush --check 查看完整诊断，或提供配置信息"
        exit 1
    fi
    # shellcheck source=/dev/null
    source "$CONFIG_FILE"

    # 验证必要配置
    if [[ -z "${COS_BUCKET:-}" ]]; then
        printf "${RED}[miss]${NC} COS_BUCKET 未设置 → 请在 ~/.webpush/config 中填写\n" >&2
        exit 1
    fi
    if [[ -z "${COS_REGION:-}" ]]; then
        printf "${RED}[miss]${NC} COS_REGION 未设置 → 请在 ~/.webpush/config 中填写\n" >&2
        exit 1
    fi

    PROTOCOL="${PROTOCOL:-https}"
    # 构建基础 URL
    if [[ -n "${CUSTOM_DOMAIN:-}" ]]; then
        BASE_URL="${PROTOCOL}://${CUSTOM_DOMAIN}"
    else
        BASE_URL="http://${COS_BUCKET}.cos-website.${COS_REGION}.myqcloud.com"
    fi
}

# ── 检查依赖 ──────────────────────────────────────────────────
check_deps() {
    local has_error=0
    if ! command -v coscmd &>/dev/null; then
        printf "${RED}[miss]${NC} coscmd 未安装 → 需要运行: pip install coscmd\n" >&2
        has_error=1
    fi
    if ! command -v python3 &>/dev/null; then
        printf "${RED}[miss]${NC} python3 未找到 → 需要安装 Python 3\n" >&2
        has_error=1
    fi
    if [[ $has_error -eq 1 ]]; then
        exit 1
    fi
}

# ── 环境诊断 ──────────────────────────────────────────────────
do_check() {
    local has_miss=0

    # 1. coscmd
    if command -v coscmd &>/dev/null; then
        printf "${GREEN}[ok]${NC}   coscmd 已安装 ($(coscmd --version 2>/dev/null || echo 'unknown'))\n"
    else
        printf "${RED}[miss]${NC} coscmd 未安装 → 需要运行: pip install coscmd\n"
        has_miss=1
    fi

    # 2. python3
    if command -v python3 &>/dev/null; then
        printf "${GREEN}[ok]${NC}   python3 已安装 ($(python3 --version 2>/dev/null))\n"
    else
        printf "${RED}[miss]${NC} python3 未找到 → 需要安装 Python 3\n"
        has_miss=1
    fi

    # 3. ~/.cos.conf
    if [[ -f "$HOME/.cos.conf" ]]; then
        printf "${GREEN}[ok]${NC}   ~/.cos.conf 已配置\n"
    else
        printf "${RED}[miss]${NC} ~/.cos.conf 不存在 → 需要提供: COS_SECRET_ID, COS_SECRET_KEY, COS_BUCKET, COS_REGION\n"
        has_miss=1
    fi

    # 4. ~/.webpush/config
    if [[ -f "$CONFIG_FILE" ]]; then
        printf "${GREEN}[ok]${NC}   ~/.webpush/config 已配置\n"
        # shellcheck source=/dev/null
        source "$CONFIG_FILE"
        if [[ -n "${COS_BUCKET:-}" ]]; then
            printf "${GREEN}[ok]${NC}   COS_BUCKET=${COS_BUCKET}\n"
        else
            printf "${RED}[miss]${NC} COS_BUCKET 未设置 → 请在 ~/.webpush/config 中填写\n"
            has_miss=1
        fi
        if [[ -n "${COS_REGION:-}" ]]; then
            printf "${GREEN}[ok]${NC}   COS_REGION=${COS_REGION}\n"
        else
            printf "${RED}[miss]${NC} COS_REGION 未设置 → 请在 ~/.webpush/config 中填写\n"
            has_miss=1
        fi
        if [[ -n "${CUSTOM_DOMAIN:-}" ]]; then
            printf "${GREEN}[ok]${NC}   CUSTOM_DOMAIN=${CUSTOM_DOMAIN}\n"
        else
            printf "${YELLOW}[skip]${NC} CUSTOM_DOMAIN 未设置（可选，将使用 COS 默认域名）\n"
        fi
    else
        printf "${RED}[miss]${NC} ~/.webpush/config 不存在 → 需要提供: COS_BUCKET, COS_REGION, CUSTOM_DOMAIN(可选)\n"
        has_miss=1
    fi

    echo ""
    if [[ $has_miss -eq 0 ]]; then
        ok "环境检查通过，webpush 已就绪"
    else
        err "存在缺失项，请补充上述 [miss] 标记的配置"
    fi
    return $has_miss
}

# ── 初始化配置 ────────────────────────────────────────────────
do_init() {
    mkdir -p "$CONFIG_DIR"
    if [[ -f "$CONFIG_FILE" ]]; then
        warn "配置文件已存在: $CONFIG_FILE"
        read -rp "是否覆盖? [y/N] " answer
        [[ "$answer" =~ ^[Yy]$ ]] || { info "取消初始化"; exit 0; }
    fi
    cat > "$CONFIG_FILE" <<'CONF'
# webpush 配置文件
# 腾讯云 COS 配置（必填）
COS_BUCKET=webpush-pages-APPID
COS_REGION=ap-hongkong

# 自定义域名（可选，不配则用 COS 默认域名）
# CUSTOM_DOMAIN=pages.yourdomain.com

# 协议（默认 https）
PROTOCOL=https
CONF
    ok "配置文件已创建: $CONFIG_FILE"
    info "请编辑该文件填入你的 COS Bucket 信息"
}

# ── 带提示的上传（检测 coscmd 的 Skip same local file）────────
upload_with_notice() {
    local src="$1"
    local dst="$2"
    local out
    if ! out=$(coscmd upload "$src" "$dst" 2>&1); then
        err "上传失败: $dst"
        echo "$out" >&2
        exit 1
    fi
    if grep -q "Skip same local file" <<<"$out"; then
        warn "内容未变化，coscmd 跳过了上传: $dst"
        warn "如需强制刷新，请先修改文件内容或删除后重传"
        return 1  # 调用方可据此决定是否跳过 CDN 刷新
    fi
    return 0
}

# ── CDN 刷新（PurgeUrlsCache / PurgePathCache）────────────────
purge_cdn() {
    local mode="$1"  # url | path
    shift
    # 无自定义域名说明没走 CDN，直接跳过
    if [[ -z "${CUSTOM_DOMAIN:-}" ]]; then
        return 0
    fi
    if [[ $# -eq 0 ]]; then
        return 0
    fi

    # 从 ~/.cos.conf 读取凭据（INI 格式，字段小写）
    local cos_conf="$HOME/.cos.conf"
    if [[ ! -f "$cos_conf" ]]; then
        warn "CDN 刷新跳过：~/.cos.conf 不存在"
        return 0
    fi
    local secret_id secret_key
    secret_id=$(awk -F'=' '/^[[:space:]]*secret_id[[:space:]]*=/{gsub(/[[:space:]]/,"",$2); print $2; exit}' "$cos_conf")
    secret_key=$(awk -F'=' '/^[[:space:]]*secret_key[[:space:]]*=/{gsub(/[[:space:]]/,"",$2); print $2; exit}' "$cos_conf")
    if [[ -z "$secret_id" || -z "$secret_key" ]]; then
        warn "CDN 刷新跳过：无法从 ~/.cos.conf 读取 secret_id/secret_key"
        return 0
    fi

    info "刷新 CDN 缓存（$mode）: $*"

    if ! python3 - "$mode" "$secret_id" "$secret_key" "$@" <<'PYEOF'
import sys
try:
    from tencentcloud.common import credential
    from tencentcloud.common.profile.client_profile import ClientProfile
    from tencentcloud.common.profile.http_profile import HttpProfile
    from tencentcloud.cdn.v20180606 import cdn_client, models
except ImportError:
    sys.stderr.write("缺少 tencentcloud SDK，请运行: pip install tencentcloud-sdk-python-cdn\n")
    sys.exit(2)

mode, secret_id, secret_key, *targets = sys.argv[1:]
cred = credential.Credential(secret_id, secret_key)
profile = ClientProfile()
profile.httpProfile = HttpProfile()
profile.httpProfile.endpoint = "cdn.tencentcloudapi.com"
client = cdn_client.CdnClient(cred, "", profile)

try:
    if mode == "url":
        req = models.PurgeUrlsCacheRequest()
        req.Urls = targets
        resp = client.PurgeUrlsCache(req)
    elif mode == "path":
        req = models.PurgePathCacheRequest()
        req.Paths = targets
        req.FlushType = "flush"
        resp = client.PurgePathCache(req)
    else:
        sys.stderr.write(f"未知刷新模式: {mode}\n")
        sys.exit(1)
    print(f"  TaskId={resp.TaskId}")
except Exception as e:
    sys.stderr.write(f"CDN API 调用失败: {e}\n")
    sys.exit(1)
PYEOF
    then
        warn "CDN 刷新失败（可到控制台手动刷新：https://console.cloud.tencent.com/cdn/refresh）"
        return 0
    fi
    ok "CDN 缓存刷新已提交（通常 1-5 分钟全网生效）"
}

# ── 下载远程 projects.json ────────────────────────────────────
download_meta() {
    local tmp_dir
    tmp_dir=$(mktemp -d)
    META_LOCAL="$tmp_dir/projects.json"

    if coscmd download "/_meta/projects.json" "$META_LOCAL" 2>/dev/null; then
        : # 下载成功
    else
        # 文件不存在，创建空结构
        echo '{"projects":[]}' > "$META_LOCAL"
    fi
}

# ── 更新 projects.json ───────────────────────────────────────
update_meta() {
    local project_name="$1"
    local description="${2:-}"
    local pages_json="$3"  # JSON array string of page objects
    local today
    today=$(date +%Y-%m-%d)

    python3 - "$META_LOCAL" "$project_name" "$description" "$pages_json" "$today" <<'PYEOF'
import json, sys

meta_path = sys.argv[1]
project_name = sys.argv[2]
description = sys.argv[3]
pages_json = sys.argv[4]
today = sys.argv[5]

with open(meta_path, "r") as f:
    data = json.load(f)

new_pages = json.loads(pages_json)

# 查找已有项目
existing = None
for p in data["projects"]:
    if p["name"] == project_name:
        existing = p
        break

if existing:
    # 合并页面列表（按 name 去重，新的覆盖旧的）
    page_map = {pg["name"]: pg for pg in existing.get("pages", [])}
    for pg in new_pages:
        page_map[pg["name"]] = pg
    existing["pages"] = list(page_map.values())
    existing["updated"] = today
    if description:
        existing["description"] = description
else:
    data["projects"].append({
        "name": project_name,
        "description": description,
        "pages": new_pages,
        "created": today,
        "updated": today,
    })

# 按更新时间降序排序
data["projects"].sort(key=lambda x: x.get("updated", ""), reverse=True)

with open(meta_path, "w") as f:
    json.dump(data, f, ensure_ascii=False, indent=2)
PYEOF
}

# ── 删除项目元数据 ────────────────────────────────────────────
remove_from_meta() {
    local project_name="$1"
    python3 - "$META_LOCAL" "$project_name" <<'PYEOF'
import json, sys

meta_path = sys.argv[1]
project_name = sys.argv[2]

with open(meta_path, "r") as f:
    data = json.load(f)

data["projects"] = [p for p in data["projects"] if p["name"] != project_name]

with open(meta_path, "w") as f:
    json.dump(data, f, ensure_ascii=False, indent=2)
PYEOF
}

# ── 生成并上传索引页 ──────────────────────────────────────────
update_index() {
    local tmp_dir
    tmp_dir=$(dirname "$META_LOCAL")
    local index_html="$tmp_dir/index.html"

    # 生成索引页
    python3 "$SCRIPT_DIR/generate-index.py" "$META_LOCAL" "$index_html" "$BASE_URL"

    # 上传 projects.json 和 index.html（元数据不必提示 Skip）
    coscmd upload "$META_LOCAL" "/_meta/projects.json" >/dev/null 2>&1
    coscmd upload "$index_html" "/index.html" >/dev/null 2>&1
    ok "索引页已更新: ${BASE_URL}/"
}

# ── 刷新索引页 CDN 缓存（发布后索引必然变化）─────────────────
purge_index_cdn() {
    purge_cdn url "${BASE_URL}/" "${BASE_URL}/index.html"
}

# ── 提取 HTML <title> ─────────────────────────────────────────
extract_title() {
    local file="$1"
    python3 -c "
import re, sys
with open(sys.argv[1], 'r', errors='ignore') as f:
    content = f.read(4096)
m = re.search(r'<title[^>]*>(.*?)</title>', content, re.IGNORECASE | re.DOTALL)
print(m.group(1).strip() if m else '')
" "$file"
}

# ── 上传文件 ──────────────────────────────────────────────────
do_upload() {
    local source="$1"
    local project="$2"
    local name="${3:-}"
    local desc="${4:-}"

    check_deps
    load_config
    download_meta

    local pages_json="[]"
    local today
    today=$(date +%Y-%m-%d)

    if [[ -f "$source" ]]; then
        # ─ 单文件模式 ─
        local filename
        if [[ -n "$name" ]]; then
            # 确保有 .html 后缀
            [[ "$name" == *.html ]] || name="${name}.html"
            filename="$name"
        else
            filename=$(basename "$source")
        fi

        local cos_path="/${project}/${filename}"
        info "上传文件: ${source} -> ${cos_path}"
        local uploaded_new=1
        upload_with_notice "$source" "$cos_path" || uploaded_new=0

        local title
        title=$(extract_title "$source")
        [[ -z "$title" ]] && title="$filename"

        pages_json=$(python3 -c "
import json
print(json.dumps([{'name': '$filename', 'title': $(python3 -c "import json; print(json.dumps('$title'))"), 'updated': '$today'}]))
")

        ok "已发布: ${BASE_URL}/${project}/${filename}"
        UPLOADED_URLS=("${BASE_URL}/${project}/${filename}")
        UPLOAD_MODE="url"
        UPLOAD_HAS_NEW=$uploaded_new

    elif [[ -d "$source" ]]; then
        # ─ 目录模式 ─
        local cos_path="/${project}/"
        info "上传目录: ${source} -> ${cos_path}"
        local dir_out
        if ! dir_out=$(coscmd upload -r "${source%/}/" "$cos_path" 2>&1); then
            err "目录上传失败"
            echo "$dir_out" >&2
            exit 1
        fi
        if grep -q "Skip same local file" <<<"$dir_out"; then
            local skip_count
            skip_count=$(grep -c "Skip same local file" <<<"$dir_out")
            warn "有 ${skip_count} 个文件内容未变化被 coscmd 跳过"
        fi
        UPLOADED_URLS=("${BASE_URL}/${project}/")
        UPLOAD_MODE="path"
        UPLOAD_HAS_NEW=1  # 目录模式保守起见总是刷新

        # 扫描目录中的 HTML 文件，构建页面列表
        pages_json=$(python3 - "$source" "$today" <<'PYEOF'
import json, os, re, sys

source_dir = sys.argv[1]
today = sys.argv[2]
pages = []

for root, dirs, files in os.walk(source_dir):
    for f in sorted(files):
        if f.lower().endswith(".html"):
            full_path = os.path.join(root, f)
            rel_path = os.path.relpath(full_path, source_dir)
            # 提取 title
            title = ""
            try:
                with open(full_path, "r", errors="ignore") as fh:
                    content = fh.read(4096)
                m = re.search(r"<title[^>]*>(.*?)</title>", content, re.IGNORECASE | re.DOTALL)
                if m:
                    title = m.group(1).strip()
            except:
                pass
            if not title:
                title = rel_path
            pages.append({"name": rel_path, "title": title, "updated": today})

print(json.dumps(pages, ensure_ascii=False))
PYEOF
)

        ok "已发布: ${BASE_URL}/${project}/"
    else
        err "路径不存在: $source"
        exit 1
    fi

    # 更新元数据和索引
    update_meta "$project" "$desc" "$pages_json"
    update_index

    # 刷新 CDN 缓存
    # - 如果文件内容有变化则刷发布路径本身
    # - 索引页每次都变，固定刷新
    if [[ "${UPLOAD_HAS_NEW:-1}" == "1" ]] && [[ ${#UPLOADED_URLS[@]} -gt 0 ]]; then
        purge_cdn "$UPLOAD_MODE" "${UPLOADED_URLS[@]}"
    fi
    purge_index_cdn
}

# ── 列出项目 ──────────────────────────────────────────────────
do_list() {
    check_deps
    load_config
    download_meta

    python3 - "$META_LOCAL" "$BASE_URL" <<'PYEOF'
import json, sys

meta_path = sys.argv[1]
base_url = sys.argv[2]

with open(meta_path, "r") as f:
    data = json.load(f)

projects = data.get("projects", [])
if not projects:
    print("(暂无已发布的项目)")
    sys.exit(0)

print(f"{'项目':<25} {'页面数':>5}  {'更新时间':<12} URL")
print("-" * 80)
for p in projects:
    pages = p.get("pages", [])
    url = f"{base_url}/{p['name']}/"
    desc = f" - {p['description']}" if p.get("description") else ""
    print(f"{p['name']:<25} {len(pages):>5}  {p.get('updated', 'N/A'):<12} {url}{desc}")
    for pg in pages:
        print(f"  {'':23} {pg['name']}")
PYEOF
}

# ── 删除项目 ──────────────────────────────────────────────────
do_delete() {
    local project="$1"
    check_deps
    load_config

    read -rp "确认删除项目 '$project' 及其所有文件? [y/N] " answer
    [[ "$answer" =~ ^[Yy]$ ]] || { info "取消删除"; exit 0; }

    info "删除 COS 文件: /${project}/"
    coscmd delete -r -f "/${project}/" 2>/dev/null || true

    download_meta
    remove_from_meta "$project"
    update_index

    # 刷新 CDN，否则删除后 CDN 仍会返回缓存里的旧文件
    purge_cdn path "${BASE_URL}/${project}/"
    purge_index_cdn

    ok "项目 '$project' 已删除"
}

# ── 主入口 ────────────────────────────────────────────────────
main() {
    if [[ $# -eq 0 ]]; then
        usage
        exit 0
    fi

    local source=""
    local project=""
    local name=""
    local desc=""
    local action="upload"  # upload | list | delete | init

    while [[ $# -gt 0 ]]; do
        case "$1" in
            -h|--help)    usage; exit 0 ;;
            -v|--version) echo "webpush $VERSION"; exit 0 ;;
            --check)      action="check"; shift ;;
            --init)       action="init"; shift ;;
            --list)       action="list"; shift ;;
            --delete)     action="delete"; project="${2:-}"; shift; shift ;;
            -p|--project) project="$2"; shift; shift ;;
            -n|--name)    name="$2"; shift; shift ;;
            -d|--desc)    desc="$2"; shift; shift ;;
            -*)           err "未知选项: $1"; usage; exit 1 ;;
            *)
                if [[ -z "$source" ]]; then
                    source="$1"
                else
                    err "多余参数: $1"
                    exit 1
                fi
                shift
                ;;
        esac
    done

    case "$action" in
        check)  do_check ;;
        init)   do_init ;;
        list)   do_list ;;
        delete)
            if [[ -z "$project" ]]; then
                err "--delete 需要指定项目名"
                exit 1
            fi
            do_delete "$project"
            ;;
        upload)
            if [[ -z "$source" ]]; then
                err "请指定要发布的文件或目录"
                usage
                exit 1
            fi
            if [[ -z "$project" ]]; then
                err "请指定项目名: --project <name>"
                exit 1
            fi
            # 项目名只允许小写字母、数字、连字符
            if [[ ! "$project" =~ ^[a-z0-9][a-z0-9-]*$ ]]; then
                err "项目名只允许小写字母、数字和连字符，且不能以连字符开头"
                exit 1
            fi
            do_upload "$source" "$project" "$name" "$desc"
            ;;
    esac
}

main "$@"
