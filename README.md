# webpush

本地 HTML 一键发布到线上的 CLI 工具。基于腾讯云 COS 静态网站托管，适合将 AI 生成的 HTML 成果物（小工具、数据报告、原型、文章等）快速分享给团队。

## 特性

- 一条命令发布单个 HTML 文件或整个目录
- 自动生成项目索引首页（支持搜索）
- 自动提取 HTML `<title>` 作为页面标题
- 支持自定义域名（可选）
- Claude Code / Codex / 任何 AI 工具均可通过 shell 调用

## 安装

```bash
# 1. 安装依赖
pip install coscmd

# 2. 配置腾讯云 COS
coscmd config -a <SECRET_ID> -s <SECRET_KEY> -b <BUCKET_NAME> -r ap-hongkong

# 3. 安装 webpush（选择其一）
# 方式 A: 符号链接
ln -s /path/to/webpush/webpush.sh ~/bin/webpush

# 方式 B: 复制到 PATH
cp webpush.sh generate-index.py index-template.html /usr/local/bin/

# 4. 初始化配置
webpush --init
# 编辑 ~/.webpush/config 填入你的 COS Bucket 信息
```

## 腾讯云 COS 准备

1. 创建 Bucket（推荐香港区 `ap-hongkong`，无需 ICP 备案）
2. 权限设为**公有读私有写**
3. 开启**静态网站托管**（index 文档设为 `index.html`）

## 用法

```bash
# 发布单个 HTML 文件
webpush ./report.html --project my-project

# 发布整个目录
webpush ./dist/ --project my-project

# 指定页面名称和项目描述
webpush ./output.html -p demo -n monthly-report -d "月度报告"

# 列出所有已发布的项目
webpush --list

# 删除某个项目
webpush --delete project-name
```

## 配置文件

`~/.webpush/config`:

```bash
COS_BUCKET=webpush-pages-APPID
COS_REGION=ap-hongkong
# CUSTOM_DOMAIN=pages.yourdomain.com
PROTOCOL=https
```

## 文件说明

| 文件 | 说明 |
|------|------|
| `webpush.sh` | 主 CLI 脚本 |
| `generate-index.py` | 索引页生成器 |
| `index-template.html` | 索引页 HTML 模板 |

## License

MIT
