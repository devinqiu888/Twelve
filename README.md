# 拾贰 Twelve

<img src="Client/iOS/App/Assets.xcassets/AppIcon.appiconset/Twelve.png" alt="拾贰 Twelve App 图标" width="128" height="128">

## 项目目的

我做拾贰，是想让一群用着不同手机的朋友，也能通过互联网一起维护一本相册。聚会结束，每个人都可以把自己拍的照片和视频传进去，再把喜欢的原件下载到自己的设备上。

这个项目是我用 GPT 6.2 Astra 做 Vibe Coding 写出来的。我想把客户端和服务端的实现一起公开，让大家既能用拾贰和朋友分享照片，也能看懂照片存在哪里，按自己的需要搭一套服务。

## 项目灵感

拾贰是我朋友养的一只猫。我把项目取名为**拾贰 Twelve**，是想用这个我们都熟悉的名字，给朋友间一次次聚会留下纪念。大家各自拍下的片段放在一起，就成了我们共同记得的那一天。

我也希望，哪怕你从来没见过拾贰这只猫，这本相册也能成为你和朋友之间的纽带，让那些值得珍藏的回忆，在想起彼此的时候还能一起翻看回忆。

## 项目原理

拾贰目前覆盖 iOS、Android 和鸿蒙。iOS 客户端使用 Swift 和 SwiftUI，Android 使用 Kotlin 和 Jetpack Compose，鸿蒙使用 ArkTS 和 ArkUI。各端沿用自己的系统图库和交互习惯。拾贰会一并保存实况照片的静态原图和配对视频。下载到系统图库时，iOS 将两者写成一张实况照片，Android 将兼容的原件组合成一张动态照片（Motion Photo），鸿蒙则写入一张动态照片（Moving Photo）。具体播放方式取决于设备和图库。[原生客户端对照](Docs/NativeClients.md)

官方后端使用 Cloudflare Workers 处理相册请求和文件传输，D1 记录相册、成员和文件清单，R2 存放照片、视频和缩略图。自建 NAS 时，相册服务负责接收请求和检查权限，SQLite 保存记录，媒体文件写入你指定的本机磁盘目录。这些服务可以在同一台 NAS 上运行。[Cloudflare 后端](Backend/Cloud/) · [NAS 后端](Backend/NAS/)

### 一张新照片怎样出现在朋友的相册里

下面以官方 Cloudflare 服务为例。客户端通过 HTTPS 连接相册 API。采用 HTTP/1.1 或 HTTP/2 时，底层先建立 TCP 连接，再通过 TLS 建立加密通道。设备准入和相册权限由应用层单独核验。

1. **先申请上传。** 客户端把相册编号、媒体类型和文件清单交给相册服务（Session Worker）。服务端核对成员身份、投稿权限、文件大小和剩余配额，通过后才发放这次上传的短期凭证。这里检查的是访问权限和上传规则。[相册服务源码](Backend/Cloud/Session/)
2. **再传文件。** 客户端持凭证把原图、配对视频和缩略图等组件交给独立的传输服务（Transfer Worker）。每个组件按 8 MiB 分片上传，最后一片可以更小。传输服务记录已收到的分片，在 R2 合并后逐个核对组件长度和 SHA-256；所有组件校验通过并再次确认上传权限后，才把照片标记为可见。[分片与完整性校验](Backend/Cloud/Transfer/transfers.js)
3. **通知好友刷新。** 照片可见后，服务端通过 Durable Objects 向已订阅的成员发送 WebSocket 事件，消息里带有相册和照片编号。以 iPhone 为例，App 收到事件后会按当前权限读取这张照片的信息和缩略图，朋友打开相册就能尽快看到新图。长连接断开时，App 会退避重连，重新连上后再通过 HTTPS 刷新相册，补上断线期间的变化。[事件分发](Backend/Cloud/albumEvents.js) · [客户端刷新逻辑](Client/iOS/App/Albums/AlbumLibrary.swift)

**设备身份与隐私。** 官方设备邀请模式按设备授予访问权，无需注册个人账号。一人使用两台手机，就按两台设备计算。换机或刷机后，如果原设备凭据无法恢复，需要重新准入。自建者也可以选择设备身份，或接入自己的账号服务。[自建认证选项](Docs/Auth.md)

**加密与文件校验。** 仓库里的官方端到端加密实现由客户端在上传前加密新原件，获授权的持钥设备负责解密。已有原件不会自动补加密。服务端使用 SHA-256 核对文件内容与清单中记录的摘要。对于加密文件，服务端校验的是密文。[加密设计与实现范围](Docs/OfficialAlbumEncryption.md)

## 使用与部署

使用官方服务的朋友可以从[使用指南](Docs/UserGuide.md)开始。里面有设备准入、创建或加入相册、上传和保存原件的步骤。连接、权限或下载遇到问题时，可以查阅[常见问题](Docs/FAQ.md)。

### 自建 Cloudflare Workers

**自建可能产生费用，由部署者的 Cloudflare 账户承担。** 部署前需要开通按量计费的 R2 订阅。小相册用量落在各项免费额度内时，云服务账单可以为零；照片、视频长期占用的空间或文件操作次数超过 R2 免费额度后，Cloudflare 会按月收费。实时同步可以使用 Workers 免费套餐，主动升级 Workers Paid 后，每个账户每月最低 5 美元。[自建费用说明](Docs/SelfHosting.md#自建费用) · [R2 定价](https://developers.cloudflare.com/r2/pricing/) · [Workers 定价](https://developers.cloudflare.com/workers/platform/pricing/)

[![部署拾贰到 Cloudflare](https://deploy.workers.cloudflare.com/button)](https://deploy.workers.cloudflare.com/?url=https://github.com/devinqiu888/Twelve)

如果你使用能操作终端或浏览器的 AI 助手，可以直接复制下面这段给它。自己操作可参考[一键部署与手动部署步骤](Docs/SelfHosting.md#自建-cloudflare-workers)。

```text
请帮我把 https://github.com/devinqiu888/Twelve 的自建相册部署到我自己的 Cloudflare 账户。先读 Docs/SelfHosting.md 和 Deploy/Cloud/SelfHosted/README.md，按仓库提供的一键部署流程执行。部署前说明当前套餐、R2 免费额度和可能的费用；开通计费订阅或升级套餐前由我确认。先确认目标账户已启用 R2、域名属于该账户，以及 albums、files、admin 三个子域名均空闲；遇到已有资源先问我。需要网页登录时让我接手，两组独立密钥通过密码管理器或本机终端生成，直接填入密钥字段，不贴到聊天里。完成部署后检查相册连接页、文件服务接口和管理后台能否访问，把相册连接地址、后台地址和验证结果发给我。
```

### 自建 NAS 服务

NAS 将原件保存到自己的磁盘。你可以按 [NAS 安装步骤](Docs/SelfHosting.md#自建-nas-服务)操作，也可以把下面这段交给能访问目标 NAS 的 AI 助手。

```text
请帮我在自己的 NAS 上部署 https://github.com/devinqiu888/Twelve 的共享相册。先读 Docs/NAS.md，检查 Docker Compose、现有部署、数据目录和 HTTPS 入口。和我确认目标目录、访问域名，以及只在内网或 VPN 使用还是需要公网访问。如果已有实例，保留数据并先确认升级方案。按选定入口配置并启动服务，在 NAS 本地生成连接密码，让我在本机查看。验证连接页、相册 API 和文件接口后，给我手机扫码用的地址，并告诉我怎样邀请第一位好友。
```

## 后续发展方向

接下来，我想在现有移动端之外，逐步补上 Linux、macOS 和 Windows 客户端。手机适合在聚会现场随手上传，电脑则适合在回家后用大屏挑照片，把大家拍的原件整理到自己的硬盘里。桌面端是后续开发方向，具体发布顺序和时间待定。

后续我还会研究照片和视频的内容合法性审核。这项工作目前处于规划阶段。我打算先评估能否通过哈希比对识别已知违规样本，再明确这种方法在端到端加密相册中的适用范围。

公开版本包含客户端、自建服务及共享的加密与传输实现。示例域名需替换为自己的服务地址，签名团队需自行配置。
