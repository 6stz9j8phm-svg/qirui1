#!/usr/bin/env bash
# 按当前网络地址重新生成 iOS 主屏安装文件（换网络后跑一次即可）
set -euo pipefail
cd "$(dirname "$0")"
PORT="${PORT:-8080}"
IP=$(hostname -I | tr ' ' '\n' | grep -E '^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$' | head -1)
[ -n "$IP" ] || { echo "没有拿到 IPv4 地址，先连上 WiFi 或开热点"; exit 1; }
URL="http://$IP:$PORT/"
python3 - "$URL" <<'PY'
import base64, plistlib, sys, uuid
url = sys.argv[1]
icon = open('icon-1024.png','rb').read()
u = lambda: str(uuid.uuid4()).upper()
prof = {
  "PayloadContent": [{
    "PayloadType": "com.apple.webClip.managed",
    "PayloadIdentifier": "com.inkedus.hajirui.webclip",
    "PayloadUUID": u(), "PayloadVersion": 1,
    "PayloadDisplayName": "哈基瑞", "Label": "哈基瑞",
    "URL": url, "IsRemovable": True, "FullScreen": True, "Icon": icon,
  }],
  "PayloadType": "Configuration", "PayloadIdentifier": "com.inkedus.hajirui",
  "PayloadUUID": u(), "PayloadVersion": 1,
  "PayloadDisplayName": "哈基瑞 主屏安装",
  "PayloadDescription": "把哈基瑞装成主屏图标（无需签名）",
  "PayloadOrganization": "hajirui",
}
plistlib.dump(prof, open('Hajirui.mobileconfig','wb'))
print("已生成 Hajirui.mobileconfig ->", url)
PY
cp -f Hajirui.mobileconfig /sdcard/Download/DSH-Go/ 2>/dev/null || true
chmod 666 /sdcard/Download/DSH-Go/Hajirui.mobileconfig 2>/dev/null || true
echo "装机地址：在 iPhone Safari 打开 $URL ，或用「文件」App 打开 Hajirui.mobileconfig"
