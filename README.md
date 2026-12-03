# 哈基瑞 iOS 版（com.inkedus.hajirui → iOS 重写工程）

## 先说结论

APK 和 IPA 是两种完全不同的产物：APK 是 Dalvik/ART 字节码 + Android 资源，
IPA 是 ARM64 Mach-O + iOS 应用包。**没有"把 APK 转成 IPA"这种操作**，
`apktool`/`dex2jar`/转换器都不会产生能在 iPhone 上跑的东西。

这个 APK 拆开看是纯 Kotlin + Jetpack Compose 的原生安卓应用（`classes*.dex` 只有
`libandroidx.graphics.path.so` 一个 native 库，没有 Flutter/RN/Cordova 那层可复用的壳），
所以"上苹果"只有一条路：**按它实际的网络协议重写一个 iOS 客户端**。
本工程就是照反编译结果重写的 SwiftUI 版本。

## 拆包结论（协议已核对，细节见 PROTOCOL.md）

| 层 | 地址 | 用途 |
|---|---|---|
| 账号 | `https://uaa2c.chery.cn` | 短信验证码登录、刷新令牌 |
| 车服务 | `https://mobile-consumer-sapp.chery.cn/web/chery/car-service` | 车辆列表、换 TSP 票 |
| 车控 | `https://app-lioncloud.mychery.com` | `/asc/v1/vc/*`、`/asd/v1/*` 控制与车况 |
| 云端 VCK | `https://cloudrivechery.mychery.com` | `/cheryAppControl/*`、`/cheryAppData/*`（本工程暂未用） |
| 作者中继 | `https://hajirui-api.dalao.me` | 卡密 / 密钥分发（`/key`、`/quiz`），**iOS 版不需要** |

签名算法（照 `protocol/crypto/CherySign` 与 `protocol/vck/VckSign` 逐条还原）：

```
Lion 通道（车控主力）
canonical = 参数按 key 排序 "k=v" 用 & 连接
          + "&secretKey=S&nonce=N&timestamp=T&x-App-Id=chery"
sign      = Base64( HMAC-SHA256(key=S, canonical) ).uppercased()
请求头    = userId / Authorization(sdkToken) / x-App-Id=chery / x-App-Sys=Android
            / x-App-Sys-Version / x-Mobile-Model / timestamp / nonce / sign / x-Rc-Pwd

云端 VCK 通道
sign = Base64( SHA256("appId=356309228802482809&data=<JSON>&requestId=<随机>"
                      "&version=0100&secretKey=S") ).uppercased()
```

车控指令目录直接用的原包资源 `assets/control_catalog.json`（29 条，原样搬进
`HajiruiIOS/Resources/`），界面按里面的 `fields / allowedValues / dangerous` 动态生成表单。

## 需要你自己填的一样东西

`secretKey`（也就是安卓端「设置 → 密钥」里那串）。原版 APK 的
`BuildConfig.VCK_SECRET_KEY` 是空的，密钥是用户自己粘进去的，所以 iOS 版同样
在「设置 → 通道参数」里填，两边填同一串即可。手机号账号也是车主本人那套，
不涉及任何新注册。

## 怎么出 IPA

工程里没有 `xcodeproj`，用 XcodeGen 生成（避免版本冲突）：

```bash
brew install xcodegen
./build_ipa.sh
# 产出 build/HajiruiIOS-unsigned.ipa
```

`build_ipa.sh` 走的是 `xcodebuild archive` + `Payload` 打包，产物是**未签名 IPA**：

- **TrollStore**（iOS ≤ 17.0 且装了 TrollStore）：直接装，不用证书；
- **Sideloadly / AltStore**：插电脑，用 Apple ID 免费签名（7 天有效期）或用付费开发者证书；
- **自己有证书**：`codesign -f -s "Apple Development: xxx" Payload/HajiruiIOS.app` 后重打包。

没 Mac 也行：工程里带了 `.github/workflows/build-ipa.yml`，推到 GitHub 仓库 →
Actions 里点 `build-ipa` → 在 `macos-14` 上编译 → 下载 `HajiruiIOS-unsigned.ipa` 制品。
手机浏览器就能下载，再拿 Sideloadly（Win/Mac）签。

## 目录

```
HajiruiIOS/
  App/      HajiruiApp.swift  RootView  AppModel（状态机、登录、下发）
  Core/     Sign.swift（两套签名）AESCrypt.swift（AES-CBC + RSA-PKCS1）
            HTTP.swift  KeyStore.swift（Keychain）
  API/      CheryAuth.swift（UAA + 车辆 + TSP 票）  LionClient.swift（车控通道）
  Model/    ControlCatalog.swift（读 control_catalog.json）
  UI/       LoginView（验证码/密码双模式） GarageView
            VehicleView（动态指令表单） SnapshotView（车况） SettingsView
  Resources/control_catalog.json  Assets.xcassets（占位图标，可换你自己的）
```

## 已验证 / 待验证

- 已验证：Lion 签名拼接与哈希方式、请求头全集、`/asc/v1/vc/*` 与 `/asd/v1/vehicle/control/result` 路径、
  29 条指令定义与字段、密码登录 AES 流程（`common/secret` → `token/secret/app`）、控制密码 RSA 流程
  （`getPublicKey` → `check` → `valid`）、车况字段映射。
- 待实车验证：`mobile-code-login` / `token/secret/app` / `car-manage/list` 的响应包装字段
  （代码用宽松取值兼容 `access_token/accessToken/token`、`data/list/records`）；
  `/asd/v1/password/valid` 的 `type`/`platform` 取值（原包是数字常量，这里按 1 传）；
  `x-Rc-Pwd` 只在设了控制密码的车型上需要，没设就留空。
