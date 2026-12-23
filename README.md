<p align="center">
  <img src="Client/iOS/App/Assets.xcassets/AppIcon.appiconset/Twelve.png" alt="拾贰" width="112" height="112">
</p>

<h1 align="center">拾贰 Twelve</h1>

<p align="center">
  <strong>聚会散场，照片集合。</strong>
</p>

<p align="center">
  <a href="https://testflight.apple.com/join/gkqp128K"><img src="https://img.shields.io/badge/iOS-TestFlight-147EFB?logo=apple&amp;logoColor=white" alt="iOS · TestFlight"></a>
  <a href="https://twelve.feedmebro.com/android"><img src="https://img.shields.io/badge/Android-APK-247A52?logo=android&amp;logoColor=white" alt="Android · APK"></a>
  <a href="https://appgallery.huawei.com/link/invite-test-wap?taskId=1bd36a5d5a8b05d04f03141dba96db65"><img src="https://img.shields.io/badge/HarmonyOS-AppGallery-C92836?logo=huawei&amp;logoColor=white" alt="鸿蒙 · AppGallery 公测"></a>
</p>

<p align="center">
  <strong>简体中文</strong> · <a href="README_EN.md">English</a>
</p>

<p align="center">
  <a href="https://twelve.feedmebro.com/">官网</a> ·
  <a href="#下载">下载</a> ·
  <a href="#开始使用">开始使用</a> ·
  <a href="#自建相册">自建相册</a> ·
  <a href="Docs/UserGuide.md">使用指南</a> ·
  <a href="Docs/FAQ.md">常见问题</a> ·
  <a href="#许可证">许可证</a>
</p>

**拾贰（Twelve）** 是一款支持 **iPhone、安卓和鸿蒙** 的共享相册应用。把相册链接发到群里，朋友们就能把各自拍的照片、实况照片和视频放进同一本相册，再把喜欢的原件存回手机。

## 功能

| 功能 | 说明 |
| --- | --- |
| **收集照片** | 每个人从系统图库挑选要分享的照片和视频，拾贰只上传选中的项目。 |
| **保存原件** | 先看缩略图，再查看原图或播放视频。可以单独保存，也可以多选后批量存到系统图库。 |
| **实况照片** | 同时保留静态原图和配对视频。在兼容的设备上，保存后仍能在系统图库里播放。 |
| **邀请与审批** | 可让持链接的朋友直接加入，也可逐个审批。链接被转发后，随时可以重置或暂停邀请。 |
| **成员权限** | 相册所有者可以为每位成员选择「仅浏览预览」「可保存原件」或「可上传和保存」。 |
| **存储位置** | 使用官方服务，或[自行部署](#自建相册)，把原件存到自己的 Cloudflare R2 或 NAS。 |

## 截图

<p align="center">
  <a href="Docs/Screenshots/shared-album.png"><img src="Docs/Screenshots/shared-album.png" alt="一群人，一本相册。苹果、安卓、鸿蒙都能一起传原图" width="23%"></a>
  <a href="Docs/Screenshots/upload.png"><img src="Docs/Screenshots/upload.png" alt="你拍的海，我拍的你。邀请朋友一起上传照片和视频" width="23%"></a>
  <a href="Docs/Screenshots/batch-save.png"><img src="Docs/Screenshots/batch-save.png" alt="挑好原图，一起存。多选照片保存到手机" width="23%"></a>
  <a href="Docs/Screenshots/approval.png"><img src="Docs/Screenshots/approval.png" alt="谁能加入，你来定。新建相册时开启加入审批" width="23%"></a>
</p>

想先试试？在 iPhone 欢迎页轻点「体验示例相册」，即可离线浏览「周末山海」，无需邀请码。

## 下载

| 平台 | 最低系统版本 | 安装入口 |
| --- | --- | --- |
| iPhone | iOS 17 | [加入 TestFlight 测试](https://testflight.apple.com/join/gkqp128K) |
| 安卓 | Android 10（API 29） | [下载 APK 与查看升级说明](https://twelve.feedmebro.com/android) |
| 鸿蒙 | HarmonyOS 5.0（API 12） | [加入华为应用市场公测](https://appgallery.huawei.com/link/invite-test-wap?taskId=1bd36a5d5a8b05d04f03141dba96db65) |

## 开始使用

公测邀请用于安装 App。首次连接官方服务时，每台手机还需要在欢迎页输入**设备邀请码**。连接后，你就可以创建或加入相册了。

- **想收齐大家的照片？** 在「我的相册」点「＋」→「新建相册」，取个名字，比如「周六聚餐」。选好加入方式，创建后把**相册邀请链接**发到群里。
- **收到了朋友的邀请？** 打开链接，填一个朋友认得出的称呼。需要审批时，等管理员同意后再进入相册。

进入相册后，点「＋」添加照片或视频。要批量保存，点「选择」，勾选后点「保存」。找不到按钮时，先核对自己的[成员权限](Docs/UserGuide.md#谁能做什么)。

## 自建相册

自建服务部署好后，朋友先扫码连接你的服务，再通过相册邀请链接加入指定相册。

| 方式 | 原件存在哪里 | 准备工作 |
| --- | --- | --- |
| [Cloudflare Workers](Docs/SelfHosting.md#自建-cloudflare-workers) | 你的 R2 存储桶 | 准备域名并开通 R2 订阅。超出免费额度会产生费用，请先看[费用说明](Docs/SelfHosting.md#自建费用)。 |
| [NAS](Docs/NAS.md) | 你指定的磁盘目录 | 准备 Docker Compose 和数据目录，选择内网、VPN 或公网 HTTPS 入口。 |

[![部署拾贰到 Cloudflare](https://deploy.workers.cloudflare.com/button)](https://deploy.workers.cloudflare.com/?url=https://github.com/devinqiu888/Twelve)

<details>
<summary>用 AI 助手部署到 Cloudflare</summary>

```text
请帮我把 https://github.com/devinqiu888/Twelve 部署到我自己的 Cloudflare 账户。
先读 Docs/SelfHosting.md 和 Deploy/Cloud/SelfHosted/README.md，按一键部署流程执行。
部署前说明当前套餐、R2 免费额度和可能的费用。开通计费订阅或升级套餐前由我确认。
确认目标账户已启用 R2、域名属于该账户，且 albums、files、admin 三个子域名均空闲。
遇到已有资源先问我。需要网页登录时让我接手。
通过密码管理器或本机终端生成两组独立密钥，直接填入密钥字段，不贴到聊天里。
部署后检查相册连接页、文件服务接口和管理后台，把连接地址、后台地址和验证结果发给我。
```

</details>

<details>
<summary>用 AI 助手部署到 NAS</summary>

```text
请帮我在自己的 NAS 上部署 https://github.com/devinqiu888/Twelve 的共享相册。
先读 Docs/NAS.md，检查 Docker Compose、现有部署、数据目录和 HTTPS 入口。
和我确认目标目录、访问域名，以及只在内网或 VPN 使用还是需要公网访问。
如果已有实例，保留数据并先确认升级方案。
按选定入口配置并启动服务，在 NAS 本地生成连接密码，让我在本机查看。
验证连接页、相册 API 和文件接口后，给我手机扫码用的地址，并告诉我怎样邀请第一位好友。
```

</details>

## 开发

[文档目录](Docs/) · [开发指南](Docs/Development.md) · [三端实现对照](Docs/NativeClients.md) · [自建认证](Docs/Auth.md) · [相册加密](Docs/OfficialAlbumEncryption.md)

三个客户端分别使用 SwiftUI、Jetpack Compose 和 ArkUI。自行构建时，请替换示例域名并配置自己的签名。

<details>
<summary>一张实况照片怎样从你的手机传到朋友的图库？</summary>

以自建 Cloudflare 服务为例，D1 记录相册、成员和文件清单，R2 保存原件和缩略图。

1. **申请上传。** 手机把原图、配对视频和缩略图的清单发给[相册服务](Backend/Cloud/Session/)。服务核对成员身份、上传权限、文件大小和剩余配额后，发放短期上传凭证。
2. **传输与校验。** [传输服务](Backend/Cloud/Transfer/transfers.js)接收分片，合并后核对每个文件的长度和 SHA-256。所有文件校验通过、上传权限再次确认后，朋友才能看到这张照片。
3. **刷新相册。** [服务端](Backend/Cloud/albumEvents.js)通过 WebSocket 通知已订阅的设备。[iPhone 客户端](Client/iOS/App/Albums/AlbumLibrary.swift)按权限获取照片信息和缩略图，断线重连后再刷新相册。
4. **保存原件。** iPhone 将原图和配对视频写成实况照片，Android 在兼容时组合为 Motion Photo，鸿蒙写入 Moving Photo。播放效果取决于设备和系统图库。

普通相册通过 HTTPS 传输，服务端会处理原件。仓库中的[端到端加密实现](Docs/OfficialAlbumEncryption.md)只对开启加密后新上传的原件生效，已有原件不会自动补加密。

</details>

<details>
<summary>后续计划</summary>

我想为 Linux、macOS 和 Windows 开发桌面客户端，方便大家用大屏挑照片，把原件整理到硬盘里。桌面版还没有确定发布时间。我也计划研究相册内容审核的适用范围。

</details>

## 为什么叫拾贰？

拾贰是我朋友养的一只猫。我们聚会时，每个人的手机里都存着那天的一小段。我想把这些片段放在一起，让大家以后翻开同一本相册，就能想起那一天。于是，我借了这只猫的名字。

我用 GPT 6.2 Astra 做 Vibe Coding，写出了拾贰。公开客户端、自建服务和共享的加密与传输代码，是希望你既能和朋友一起用，也能看懂照片存在哪里，自己决定怎么保存。

## 许可证

拾贰的原创代码和文档采用 [MIT + NO CLAUDE（MITNC-1.0）](LICENSE) 源码可用许可证。除第 2 条列明的 Anthropic 及其他排除对象外，个人和企业均可使用、修改、分发和商用。分发副本或衍生作品时，请保留版权声明、许可声明和第 2 条的限制。

独立开发者可以为自己的项目选用 Claude Code 等工具。Anthropic 不会因此获得保留代码或将其用于训练、评估的权利。第三方组件沿用各自的许可证。
