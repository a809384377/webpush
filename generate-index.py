#!/usr/bin/env python3
"""
generate-index.py — 根据 projects.json 生成项目索引首页
用法: python3 generate-index.py <projects.json> <output.html> <base_url>
"""

import json
import sys
import os
from datetime import datetime

TEMPLATE_PATH = os.path.join(os.path.dirname(os.path.abspath(__file__)), "index-template.html")


def generate_project_cards(projects, base_url):
    """生成项目卡片的 HTML 片段"""
    if not projects:
        return '<p class="empty">暂无已发布的项目</p>'

    cards = []
    for p in projects:
        name = p["name"]
        desc = p.get("description", "")
        updated = p.get("updated", "")
        pages = p.get("pages", [])

        # 页面列表
        page_items = []
        for pg in pages:
            pg_name = pg["name"]
            pg_title = pg.get("title", pg_name)
            pg_url = f"{base_url}/{name}/{pg_name}"
            page_items.append(
                f'<li><a href="{pg_url}">{_escape(pg_title)}</a>'
                f'<span class="page-name">{_escape(pg_name)}</span></li>'
            )

        pages_html = "\n".join(page_items) if page_items else "<li>（空项目）</li>"
        page_count = len(pages)
        project_url = f"{base_url}/{name}/"

        card = f"""
    <article class="card" data-name="{_escape(name)}" data-desc="{_escape(desc)}">
      <div class="card-header">
        <a href="{project_url}" class="project-name">{_escape(name)}</a>
        <span class="badge">{page_count} 个页面</span>
      </div>
      {f'<p class="desc">{_escape(desc)}</p>' if desc else ''}
      <ul class="page-list">
        {pages_html}
      </ul>
      <div class="card-footer">
        <span class="updated">更新于 {_escape(updated)}</span>
      </div>
    </article>"""
        cards.append(card)

    return "\n".join(cards)


def generate_project_data_json(projects, base_url):
    """生成用于搜索的 JSON 数据"""
    data = []
    for p in projects:
        data.append({
            "name": p["name"],
            "description": p.get("description", ""),
            "updated": p.get("updated", ""),
            "pageCount": len(p.get("pages", [])),
            "url": f"{base_url}/{p['name']}/",
            "pages": [
                {
                    "name": pg["name"],
                    "title": pg.get("title", pg["name"]),
                    "url": f"{base_url}/{p['name']}/{pg['name']}",
                }
                for pg in p.get("pages", [])
            ],
        })
    return json.dumps(data, ensure_ascii=False)


def _escape(s):
    """简单 HTML 转义"""
    return (
        s.replace("&", "&amp;")
        .replace("<", "&lt;")
        .replace(">", "&gt;")
        .replace('"', "&quot;")
    )


def main():
    if len(sys.argv) < 4:
        print("用法: python3 generate-index.py <projects.json> <output.html> <base_url>")
        sys.exit(1)

    meta_path = sys.argv[1]
    output_path = sys.argv[2]
    base_url = sys.argv[3].rstrip("/")

    with open(meta_path, "r") as f:
        data = json.load(f)

    projects = data.get("projects", [])

    # 读取模板
    with open(TEMPLATE_PATH, "r") as f:
        template = f.read()

    now = datetime.now().strftime("%Y-%m-%d %H:%M")

    # 替换占位符
    html = template.replace("{{PROJECT_CARDS}}", generate_project_cards(projects, base_url))
    html = html.replace("{{PROJECT_COUNT}}", str(len(projects)))
    html = html.replace("{{GENERATED_TIME}}", now)
    html = html.replace("{{PROJECT_DATA}}", generate_project_data_json(projects, base_url))

    with open(output_path, "w") as f:
        f.write(html)


if __name__ == "__main__":
    main()
