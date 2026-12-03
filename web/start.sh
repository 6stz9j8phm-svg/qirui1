#!/usr/bin/env bash
# 启动哈基瑞网页版（本机 8080），iPhone 用 Safari 打开打印出来的地址
cd "$(dirname "$0")"
PORT="${1:-8080}"
IP=$(hostname -I 2>/dev/null | awk '{print $1}')
[ -n "$IP" ] && echo "iPhone 访问：http://$IP:$PORT/" || echo "打开 http://<本机IP>:$PORT/"
exec python3 server.py "$PORT"
