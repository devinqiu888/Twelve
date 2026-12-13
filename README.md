<p align="center">
  <img src="Client/iOS/App/Assets.xcassets/AppIcon.appiconset/Twelve.png" alt="拾贰" width="112" height="112">
</p>

<h1 align="center">拾贰 Twelve</h1>

<p align="center">
  <strong>聚会散场，照片集合。</strong><br>
  和朋友把各自拍的照片、视频和实况照片放进同一本相册，把喜欢的原件存回手机。
</p>

<p align="center">
  <a href="https://testflight.apple.com/join/gkqp128K"><img src="https://img.shields.io/badge/iOS-TestFlight-147EFB?logo=apple&amp;logoColor=white" alt="iOS · TestFlight"></a>
  <a href="https://twelve.feedmebro.com/downloads/Twelve-0.3.9-18.apk"><img src="https://img.shields.io/badge/Android-APK-247A52?logo=android&amp;logoColor=white" alt="Android · APK"></a>
  <a href="https://appgallery.huawei.com/link/invite-test-wap?taskId=1bd36a5d5a8b05d04f03141dba96db65"><img src="https://img.shields.io/badge/HarmonyOS-AppGallery-C92836?logo=huawei&amp;logoColor=white" alt="鸿蒙 · AppGallery 公测"></a>
</p>

<p align="center">
  <a href="https://twelve.feedmebro.com/">官网</a> ·
  <a href="#下载">下载</a> ·
  <a href="Docs/UserGuide.md">使用指南</a> ·
  <a href="Docs/FAQ.md">常见问题</a> ·
  <a href="#自建相册">自建相册</a>
</p>

## 功能

| 功能 | 你可以做什么 |
| --- | --- |
| 共享相册 | 建一本「周六聚餐」，把邀请链接发到群里。用 iPhone、安卓和鸿蒙手机的朋友都能往同一本相册里传照片。 |
| 成员管理 | 允许持链接的朋友直接加入，或逐个批准申请。管理员可以限制成员上传或保存原件。 |
| 原件保存 | 在相册里挑选照片和视频，把喜欢的原件保存到系统图库。 |
| 实况照片 | 同时保留原图和配对视频。在兼容的设备上，保存后仍能在系统图库里播放动态画面。 |
| 自建服务 | 用自己的 Cloudflare 账户托管相册，或把照片和视频放在家里的 NAS 上。 |

## 截图

<p align="center">
  <img src="Docs/Screenshots/album.png" alt="iPhone 上的周末山海示例相册" width="32%">
  &nbsp;&nbsp;
  <img src="Docs/Screenshots/photo.png" alt="iPhone 照片详情与查看原图按钮" width="32%">
</p>

## 下载

| 平台 | 安装入口 |
| --- | --- |
| iPhone | [加入 TestFlight 测试](https://testflight.apple.com/join/gkqp128K) |
| Android | [下载 APK · 0.3.9（构建 18）](https://twelve.feedmebro.com/downloads/Twelve-0.3.9-18.apk) |
| 鸿蒙 | [加入华为应用市场公测](https://appgallery.huawei.com/link/invite-test-wap?taskId=1bd36a5d5a8b05d04f03141dba96db65) |

**第一次使用官方服务**，先在欢迎页输入设备邀请码。公测邀请用于安装 App，设备邀请码用于连接官方服务。

- **想收齐大家的照片？** 在「我的相册」点「＋」新建相册，选好加入方式，再把相册邀请链接发给朋友。
- **收到了朋友的邀请？** 打开相册邀请链接，填写朋友能认出的称呼。如果相册需要审批，等管理员批准后就能查看。

## 自建相册

| 方式 | 原件存在哪里 | 准备工作 |
| --- | --- | --- |
| [Cloudflare Workers](Docs/SelfHosting.md#自建-cloudflare-workers) | 你的 R2 存储桶 | 准备域名并开通 R2 订阅。超出免费额度会产生费用，请先看[费用说明](Docs/SelfHosting.md#自建费用)。 |
| [NAS](Docs/NAS.md) | 你指定的磁盘目录 | 准备 Docker Compose 和数据目录，选择内网、VPN 或公网 HTTPS 入口。 |

[![部署拾贰到 Cloudflare](https://deploy.workers.cloudflare.com/button)](https://deploy.workers.cloudflare.com/?url=https://github.com/devinqiu888/Twelve)

<details>
<summary>用 AI 助手部署到 Cloudflare</summary>

```text
请帮我把 https://github.com/devinqiu888/Twelve 的自建相册部署到我自己的 Cloudflare 账户。先读 Docs/SelfHosting.md 和 Deploy/Cloud/SelfHosted/README.md，按仓库提供的一键部署流程执行。部署前说明当前套餐、R2 免费额度和可能的费用；开通计费订阅或升级套餐前由我确认。先确认目标账户已启用 R2、域名属于该账户，以及 albums、files、admin 三个子域名均空闲；遇到已有资源先问我。需要网页登录时让我接手，两组独立密钥通过密码管理器或本机终端生成，直接填入密钥字段，不贴到聊天里。完成部署后检查相册连接页、文件服务接口和管理后台能否访问，把相册连接地址、后台地址和验证结果发给我。
```

</details>

<details>
<summary>用 AI 助手部署到 NAS</summary>

```text
请帮我在自己的 NAS 上部署 https://github.com/devinqiu888/Twelve 的共享相册。先读 Docs/NAS.md，检查 Docker Compose、现有部署、数据目录和 HTTPS 入口。和我确认目标目录、访问域名，以及只在内网或 VPN 使用还是需要公网访问。如果已有实例，保留数据并先确认升级方案。按选定入口配置并启动服务，在 NAS 本地生成连接密码，让我在本机查看。验证连接页、相册 API 和文件接口后，给我手机扫码用的地址，并告诉我怎样邀请第一位好友。
```

</details>

## 开发

[开发指南](Docs/Development.md) · [三端实现对照](Docs/NativeClients.md) · [自建认证](Docs/Auth.md) · [相册加密](Docs/OfficialAlbumEncryption.md)

三个客户端分别使用 SwiftUI、Jetpack Compose 和 ArkUI。自行构建时，请替换示例域名并配置自己的签名。

<details>
<summary>一张实况照片怎样从你的手机传到朋友的图库？</summary>

以自建 Cloudflare 服务为例，D1 记录相册、成员和文件清单，R2 保存原件和缩略图。

1. **申请上传。** 手机把原图、配对视频和缩略图的清单发给[相册服务](Backend/Cloud/Session/)。服务核对成员身份、上传权限、文件大小和剩余配额后，发放短期上传凭证。
2. **传输与校验。** [传输服务](Backend/Cloud/Transfer/transfers.js)接收分片，合并后核对每个文件的长度和 SHA-256。所有文件校验通过、上传权限再次确认后，朋友才能看到这张照片。
3. **刷新相册。** [服务端](Backend/Cloud/albumEvents.js)通过 WebSocket 通知已订阅的设备。[iPhone 客户端](Client/iOS/App/Albums/AlbumLibrary.swift)按权限获取照片信息和缩略图，断线重连后再刷新相册。
4. **保存原件。** iPhone 将原图和配对视频写成实况照片，Android 在兼容时组合为 Motion Photo，鸿蒙写入 Moving Photo。播放效果取决于设备和系统图库。

普通相册通过 HTTPS 传输，服务端会处理原件。官方相册启用端到端加密后，客户端在上传前加密新原件，服务端校验密文，获授权且持有密钥的设备负责解密。已有原件不会自动补加密。

</details>

<details>
<summary>后续计划</summary>

我想为 Linux、macOS 和 Windows 开发桌面客户端，方便大家用大屏挑照片，把原件整理到硬盘里。桌面版还没有确定发布时间。我也计划研究相册内容审核的适用范围。

</details>

## 为什么叫拾贰？

拾贰是我朋友养的一只猫。我们聚会时，每个人的手机里都存着那天的一小段。我想把这些片段放在一起，让大家以后翻开同一本相册，就能想起那一天。于是，我借了这只猫的名字。

我用 GPT 6.2 Astra 做 Vibe Coding，写出了拾贰。公开客户端、自建服务和共享的加密与传输代码，是希望你既能和朋友一起用，也能看懂照片存在哪里，自己决定怎么保存。
