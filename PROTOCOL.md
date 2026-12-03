# 哈基瑞 APK 协议还原（反编译记录）

包名 `com.inkedus.hajirui`，versionName 1.0.3 / versionCode 10003，minSdk 26，targetSdk 36。
权限只有 `INTERNET`、`ACCESS_NETWORK_STATE`、`USE_BIOMETRIC`、`REQUEST_INSTALL_PACKAGES`、`USE_FINGERPRINT`
——纯网络型应用，没有 BLE / USB / CAN，说明车控全部走云端 HTTP。

## 1. 代码结构（dex 里的包）

```
com.inkedus.hajirui/protocol/
  auth/AuthApi              UAA 登录、刷新、车辆列表、TSP 票、认证信息
  control/LionControlChannel 控制编排：wakeup → post → poll result → 校验回执
  control/VckControlChannel  备用通道（cloudrive，/cheryAppControl/*）
  crypto/CherySign           Lion 通道 HMAC-SHA256 签名
  crypto/PasswordCrypto      密码登录 AES/CBC/PKCS5Padding
  vck/VckSign                云端通道 SHA256 签名
  vck/VckClient              /cheryAppControl、/cheryAppData
  lion/LionClient            车控主通道（app-lioncloud）
  stsp/StspClient,StspCrypto STSP 签名（另一套 appId/公私钥，本工程未用）
  relay/RelayClient          作者中继：/key /latest /quiz /quiz/submit（卡密+问答+配额）
  http/Http                  OkHttp 封装，GET/POST JSON
```

## 2. 账号接口（AuthApi）

```
POST https://uaa2c.chery.cn/api/v1/common/mobile/sms
     {"mobile":"<手机号>","template":"login"}

POST https://uaa2c.chery.cn/api/v1/uaa/mobile/mobile-code-login
     {"mobile":"<手机号>","verificationCode":"<验证码>"}

POST https://uaa2c.chery.cn/api/v1/common/secret
     {"algorithm":"aes","username":"<手机号>"}          # 密码登录前取 AES 密钥

POST https://uaa2c.chery.cn/api/v1/uaa/mobile/token/secret/app
     {"username":"<手机号>","password":"<AES 密文>","client_id":"bigapp"}

POST https://uaa2c.chery.cn/api/v1/uaa/oauth/refresh-token

GET/POST https://mobile-consumer-sapp.chery.cn/web/chery/car-service/v2/car-manage/list
POST     .../web/chery/car-service/v2/car-appsdk/getTspSdkToken   {"vin":...}
POST     .../web/chery/car-service/owner/v2/certification/list
POST     .../web/chery/car-service/car-manage/getAllCoverImage
请求头：Content-Type: application/json; charset=utf-8 / User-Agent: okhttp/5.2.1 / Authorization
响应包装：{status|error, message, data:{access_token, refresh_token, ...}}
```

TSP 票字段：`userId / sdkToken / appSecret / stspUserId / dtspUserId / sdkTokenExpire`。

## 3. 车控通道（LionClient）

```
POST https://app-lioncloud.mychery.com{path}
Content-Type: application/json; charset=UTF8
User-Agent: okhttp/5.2.1
userId: <tsp.userId>
Authorization: <tsp.sdkToken>
x-sermant-group: ""
x-App-Id: chery
x-App-Sys: Android
x-App-Sys-Version: <机型系统版本>
x-Mobile-Model: <机型>
timestamp: <毫秒时间戳>
nonce: <16 位随机 alnum>
sign: <见下>
x-Rc-Pwd: <控制密码，可选>

body: 指令参数 JSON，必带 vin
```

签名（`CherySign.canonical` + `hmacBase64`）：

```
parts = 对 body 的每个 key 按字典序 → "key=flatten(value)"（值为 null 的跳过）
      + "secretKey=<S>"
      + "nonce=<N>"
      + "timestamp=<T>"
      + "x-App-Id=chery"
canonical = parts.joined("&")
sign = Base64(HMAC-SHA256(key: S, message: canonical)).uppercased()
```

`flatten`：对象递归按 key 排序用 `&` 连接，数组按顺序用 `&` 连接，标量取原文。

常用路径：

```
/asc/v1/vc/wakeup                      T-Box 唤醒
/asc/v1/vc/<控制名>                    车辆控制（见 control_catalog.json 的 path）
/sacs/v1/vc/send/command               code+value 型指令（电池均衡/补电/快速回家/迎宾…）
/asd/v1/vehicle/control/result         {vin, seq} 查执行结果
/asd/v1/rt/data                        车况快照
/asd/v1/baseData/vehicle/permissions   权限列表
/asd/v1/vehicle/location               位置
/asd/v1/password/getPublicKey|check|valid   控制密码
/asc/v1/vc/vehicleLocation             车机侧定位
```

回执解析：`{code, msg|message, body}`；`A00082/A00083/A00088/A00877/A08980` 等在
`LionControlChannel` 里被当作特殊码（未完成/被拒/需重试），对应 Swift 版 `Reply.ok` 的判定。

## 4. 云端 VCK 通道（VckClient / VckSign）

```
POST https://cloudrivechery.mychery.com{path}
path 例：/cheryAppControl/vehicleRemoteControl/vehicleCommand/theftRemindStatus
        /cheryAppData/vehicleRealtimeData/getVehicleConditionData
        /cheryAppData/baseData/vehicle/permissionList
        /cheryAppData/vehicleTripRecord/oneDay
信封：{appId:"356309228802482809", path, data, requestId, sign, session, version:"0100", timestamp, userId, vehicleId, vin}
sign = Base64(SHA256("appId=356309228802482809&data=<data>"
                     "&requestId=<rid>&version=0100&secretKey=<S>")).uppercased()
```

## 5. 作者中继（可选，iOS 版不需要）

```
GET  https://hajirui-api.dalao.me/latest
POST https://hajirui-api.dalao.me/key            {deviceId}
GET  https://hajirui-api.dalao.me/quiz?deviceId=
POST https://hajirui-api.dalao.me/quiz/submit    {quizId, deviceId, answers}
POST https://hajirui-api.dalao.me/key/refresh    {deviceId}
错误码：device_unknown / quota_exhausted / ticket_expired / no_release /
        device_mismatch / token_invalid / device_banned / rate_limited
```

## 6. 原包 29 条指令（label / path / 关键字段）

| label | path | 字段 |
|---|---|---|
| 充电启停 | /asc/v1/vc/chargeStartStopControl | controlType |
| 充电口盖 | /asc/v1/vc/chargingFlapControl | controlType |
| 充电枪锁 | /asc/v1/vc/chargingGunControl | lockType |
| 充电深度 | /asc/v1/vc/chargeDepthControl | depth |
| 电池包加热 | /asc/v1/vc/batteryPackHeat | switchState, startTime |
| 电池保温预约 | /asc/v3/vc/battery/keep | controlType, startTime |
| 电池均衡 | /sacs/v1/vc/send/command | code=batteryEqualization, value∈{1,2} |
| 补电 | /sacs/v1/vc/send/command | code=powerSupply, value=0 |
| 高压电源 | /asc/v3/vc/voltage | controlType |
| 后门锁 | /asc/v1/vc/backLockControl | — |
| 前备厢 | /asc/v1/vc/frontTrunkControl | — |
| 电动前备厢 | /asc/v1/vc/powered/frunk | controlType(int) |
| 冰箱门 | /asc/v1/vc/fridge/door | controlType(int) |
| 遮阳帘 | /asc/v1/vc/sunshade | controlType(int) |
| 后窗除霜 | /asc/v1/vc/rear/window/defrosting | controlType(int), times |
| 冰箱 | /asc/v3/vc/refrigerator | controlType, temperature, times, uvDisinfection |
| 宠物模式 | /asc/v3/vc/pet/mode | controlType(int), temperature |
| 保持温度 | /sacs/v1/vc/send/command | code=keepWarm, value∈{1,2} |
| 一键降温 | /asc/v1/vc/coolingControl | mainSwitch, duration, temperature, 四座通风 |
| 一键加热 | /asc/v1/vc/heatingControl | mainSwitch, duration, temperature, 四座加热, 方向盘/前挡/后除霜 |
| 立即备车 | /asc/v3/vc/easy/travel | type=3, prepareCarSwitch + 20 项 |
| 快速回家 | /sacs/v1/vc/send/command | code=quickGoHome, value=0 |
| 迎宾接待 | /sacs/v1/vc/send/command | code=receiveVisitors, value=0 |
| 近光灯 | /asc/v1/vc/low/beam | controlType(int) |
| 迎宾灯 | /asc/v1/vc/welcomeLightControl | controlType, mode |
| 鹰眼功能 | /asc/v1/vc/eagle/eye | controlType |
| 预约哨兵 | /asc/v1/vc/sentinel/book | controlType(int), executeTime |
| 车辆上电启动 | /asc/v1/vc/vehicleStartControl | — |
| 临时启动 | /asc/v3/vc/temp/start | — |

## 7. 密码登录（AES）— 已补齐

```
1) POST https://uaa2c.chery.cn/api/v1/common/secret
   {"algorithm":"aes","username":"<手机号>"}
   → data: { "random": "<AES key 明文，16/24/32 字节>", "iv": "<16 字节 IV>" }

2) 明文 = "<密码>" + "|" + random
   AES/CBC/PKCS5Padding，key=random.getBytes()，iv=iv.getBytes()，输出 Base64
   （对应 protocol/crypto/PasswordCrypto.encrypt；random/iv 长度不对会抛异常）

3) POST https://uaa2c.chery.cn/api/v1/uaa/mobile/token/secret/app
   {"username":"<手机号>","password":"<上一步的 Base64>","client_id":"bigapp"}
   → 与短信登录同样的 token 包装
```

## 8. 控制密码（RSA）— 已补齐

```
POST /asd/v1/password/getPublicKey   {vin, channelCode:"chery", platform:"chery", tid}
  → body.publicKey / publicKeyPem（PEM，可空则用包内内置公钥）
POST /asd/v1/password/check          {vin, channelCode:"chery", platform:"chery", tid}
  → 是否已设密码、剩余尝试次数
POST /asd/v1/password/valid          {vin, tid, channelCode:"chery", platform:1, type:1,
                                      encryptedPin, password}
  encryptedPin = Base64( RSA/ECB/PKCS1Padding( pem, "<6位数字>" ) )
  校验通过后，后续控制请求头带 x-Rc-Pwd: <该密文>
```

包内内置公钥（`ControlPassword` 里硬编码的 fallback，服务端不下发时用）已在
`LionClient.fallbackPublicKeyPEM`；6 位数字格式校验对应 `ControlPassword.isPinFormat`（正则 `\d{6}`）。

## 9. 车况快照字段（/asd/v1/rt/data）— 已补齐

`lion/ConditionMapper` 里映射的键：

```
electricitySurplus 电量%   mileageSurplus 续航   pureElectricRange 纯电续航
oilSurplus 油量%           odometer 总里程       batteryTemperature 电池温度
inCarTemperature 车内温度  lAreaTemp 空调设定     doorLock 车门锁
liftgateState 尾门         sunroofState 天窗      sunroofOperateState
frontLeftWindowState / frontRightWindowState / backLeftWindowState / backRightWindowState 四窗
leftFrontTyrekPa / rightFrontTyrekPa / leftRearTyrekPa / rightRearTyrekPa 四轮胎压
engineState 发动机         airState 空调         airPurification 空气净化
steeringWheelState         sentinelMode 哨兵      acquisitionTime 采集时间
lat / lon                  comprehensiveMileage(Wltc/Cltc)  mileageSurplus
```

`/asd/v1/vehicle/control/result` 的 `seq` 用于轮询指令回执，`A00082/A00083/A00088/A00877/A08980`
是车端“未完成/被拒/需重试”类码。

## 10. 执行回执轮询（seq）— 已补齐

```
1) POST /asc/v1/vc/wakeup                        {vin}           # 先唤醒 T-Box，失败不阻断
2) POST /asc/v1/vc/<指令>                         {vin, ...}      # 下发，回包 body.seq
3) 轮询 POST /asd/v1/vehicle/control/result       {vin, seq}
   间隔 2s（原包 const-wide 0x7d0），普通指令 30s，上报慢的（空调/备车/冰箱/加热）45s
```

终态（`protocol/control/TerminalKind`）与文案：

| 终态 | 原文案 |
|---|---|
| Ok | 已执行 |
| LegacyOk | 服务端说已执行，但车况没更新。请到车边确认。 |
| Ambiguous | 服务端没确认动作，也没有可回读的车况字段。请到车边确认。 |
| Timeout | 车辆没回报结果，指令可能已经执行。请到车边确认。 |
| Failed | 车辆执行失败 |
| Rejected | 车端拒绝了这条指令 |
| Unknown | 车辆回报了看不懂的结果。请到车边确认。 |

平台错误码（`LionControlChannel.rejected` 原文案）：

```
A00082 上一条指令还没结束      A00083 车辆不存在（VIN 或票不对）
A00088 这台车不在新通道上      A00877 签名被拒，密钥可能已轮换
A08980 本车没有这项权限        A00079 车辆执行失败
```

Swift 侧实现：`LionClient.execute(vin:path:fields:slow:timeout:)` 串起「唤醒 → 下发 → 轮询」，
回执判定在 `awaitResult` / `terminalFromBody`，`AppModel.send` 已经把终态写进运行日志与提示。
