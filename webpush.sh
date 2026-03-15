#!/usr/bin/env bash
set -euo pipefail

# ──────────────────────────────────────────────────────────────
# webpush — 将本地 HTML 文件/目录一键发布到腾讯云 COS
# ──────────────────────────────────────────────────────────────

VERSION="1.0.0"
CONFIG_DIR="$HOME/.webpush"
CONFIG_FILE="$CONFIG_DIR/config"
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"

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
        err "配置文件不存在，请先运行: webpush --init"
        exit 1
    fi
    # shellcheck source=/dev/null
    source "$CONFIG_FILE"

    # 验证必要配置
    if [[ -z "${COS_BUCKET:-}" ]]; then
        err "配置缺少 COS_BUCKET，请检查 $CONFIG_FILE"
        exit 1
    fi
    if [[ -z "${COS_REGION:-}" ]]; then
        err "配置缺少 COS_REGION，请检查 $CONFIG_FILE"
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
    if ! command -v coscmd &>/dev/null; then
        err "coscmd 未安装。请运行: pip install coscmd"
        exit 1
    fi
    if ! command -v python3 &>/dev/null; then
        err "python3 未找到"
        exit 1
    fi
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

    # 上传 projects.json 和 index.html
    coscmd upload "$META_LOCAL" "/_meta/projects.json" >/dev/null 2>&1
    coscmd upload "$index_html" "/index.html" >/dev/null 2>&1
    ok "索引页已更新: ${BASE_URL}/"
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
        coscmd upload "$source" "$cos_path" >/dev/null 2>&1

        local title
        title=$(extract_title "$source")
        [[ -z "$title" ]] && title="$filename"

        pages_json=$(python3 -c "
import json
print(json.dumps([{'name': '$filename', 'title': $(python3 -c "import json; print(json.dumps('$title'))"), 'updated': '$today'}]))
")

        ok "已发布: ${BASE_URL}/${project}/${filename}"

    elif [[ -d "$source" ]]; then
        # ─ 目录模式 ─
        local cos_path="/${project}/"
        info "上传目录: ${source} -> ${cos_path}"
        coscmd upload -r "${source%/}/" "$cos_path" >/dev/null 2>&1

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
