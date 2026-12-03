#!/usr/bin/env bash
# 用法：
#   GITHUB_TOKEN=xxx ./push.sh <你的GitHub用户名>/<仓库名>        # 新建并推送（私有仓库）
#   GITHUB_TOKEN=xxx ./push.sh <用户名>/<仓库名> public           # 建成公开仓库
set -euo pipefail
cd "$(dirname "$0")"

REPO="${1:?用法: GITHUB_TOKEN=xxx ./push.sh 用户名/仓库名 [public]}"
VIS="${2:-private}"
[ -n "${GITHUB_TOKEN:-}" ] || { echo "先设置 GITHUB_TOKEN"; exit 1; }

# 1) 建仓库（已存在会返回 422，忽略继续）
curl -s -o /dev/null -w "create repo: %{http_code}\n" \
  -X POST -H "Authorization: Bearer $GITHUB_TOKEN" \
  -H "Accept: application/vnd.github+json" \
  https://api.github.com/user/repos \
  -d "{\"name\":\"${REPO#*/}\",\"private\":$([ "$VIS" = public ] && echo false || echo true),\"auto_init\":false}"

# 2) 推送
git remote remove origin 2>/dev/null || true
git remote add origin "https://${GITHUB_TOKEN}@github.com/${REPO}.git"
git push -u origin main

echo "完成：https://github.com/${REPO}/actions —— 点 build-ipa → Run workflow，跑完在 Artifacts 里下 HajiruiIOS-unsigned.ipa"
