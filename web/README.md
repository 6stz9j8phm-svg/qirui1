# 哈基瑞 网页版（iPhone 直接用，不需要 IPA）

这台手机编不出 iOS 二进制（没有 clang / Xcode / iOS SDK，Mach-O 生成不了），
所以除了 IPA 之外，我把**能在 iPhone 上立刻用**的版本做出来了：
纯网页实现，Safari 打开 → 添加到主屏幕 → 全屏 App 图标，跟装上去一样用。

## 用法

```bash
./start.sh            # 默认 8080
# 终端会打印 http://<本机IP>:8080/
```

iPhone 与手机在同一个网络（当前是热点 172.20.10.x）：
1. Safari 打开上面的地址；
2. 点底部「分享」→「添加到主屏幕」；
3. 桌面出现「哈基瑞」图标，点开即用（全屏、无地址栏）。

## 登录方式（重要）

实测这台网关现在的情况：

| 接口 | 现在的结果 |
|---|---|
| `POST /api/v1/common/mobile/sms` | `400 slide.verify.failed` —— 加了滑动验证，验证码登录走不通 |
| `POST /api/v1/common/secret` | `200`，直接给出 `random` / `iv`（AES-128）—— **密码登录可用** |

所以网页版请用**密码登录**那一栏（APK 里也是这条路，它同样没有滑动验证的实现）。
密钥、伪装机型这些在登录页下方「通道参数」里填，存在 localStorage。

## 它是怎么做到的

浏览器直接请求车厂域名会被跨域挡住，所以 `server.py` 同时干两件事：
静态页托管 + `/proxy?u=<目标URL>` 反向转发（只放行车厂那四个域名）。
签名在浏览器里算，用的 `crypto.js` 是自带实现（http 页面没有 `crypto.subtle`）：

- SHA-256 / HMAC-SHA256 / AES-CBC(PKCS7) 全部纯 JS，已用 node 的 crypto 逐项对照通过；
- 车控签名与 Swift 版、APK 完全一致：参数按 key 排序 → 追加 secretKey/nonce/timestamp/x-App-Id → HMAC-SHA256 → Base64 → 大写；
- 下发后按 2 秒间隔轮询 `/asd/v1/vehicle/control/result` 拿 seq 回执，终态文案同原包。

## 文件

```
index.html          界面（移动优先，深色）
app.js              登录 / 车库 / 29 条指令动态表单 / 车况 / 回执轮询
crypto.js           纯 JS SHA-256、HMAC-SHA256、AES-CBC
control_catalog.json 原包车辆控制指令目录
server.py           静态托管 + 反向代理（绕跨域）
```

## 想要真正的 IPA

网页版是权益之计，原生 IPA 仍要 macOS/云 mac 编译（工程在同仓库 `HajiruiIOS/`，
`./build_ipa.sh` 一条命令出未签名 IPA）。那一步在这台手机上没有替代方案。
