# Twelve 开发与验证

在 iOS 17 及以上的 iPhone 上创建相册，把链接发给好友。装好 App 的好友可以点开或粘贴链接加入，上传原图、实况照片和视频，并保存到系统照片。新相册保存在用户选定的服务中。首次启动可一键连接 FeedMeBro 服务或填写自己的服务地址。再次打开直接进入「我的相册」，以封面浏览当前服务中自己创建及好友分享的相册。首页右上角的加号用于创建和加入相册。

在相册内点「选择」，勾选项目或点「全选」，再点底部的「保存」。进度条会显示当前下载进度和已保存数量；停止或部分失败后，可以继续保存剩余选中项。打开单个项目后，右下角依次是分享原件、保存到系统照片和查看文件信息（ⓘ）。实况的原件分享包含静态照片和配对视频两个文件。

## 用 NAS 与好友共享

NAS 通过 HTTPS 提供相册和文件接口，原件写入本地磁盘，成员、邀请与上传状态使用 SQLite。管理员可以复用 FeedMeBro 手机号登录，也可以用 Docker Compose 或 Cloudflare Worker 自建认证服务，给每位好友发放个人登录码。好友从邀请网页点「在 拾贰 中打开」，核对 NAS 和认证服务后加入。通过外网访问需要双方都能到达该 NAS 域名，或已加入同一 VPN。[NAS 部署](NAS.md) · [独立认证部署](Auth.md)

## 自建服务与 iOS 客户端

公开仓库包含客户端、[自建 Workers](../Deploy/Cloud/SelfHosted/README.md)、[NAS](NAS.md) 和[独立认证服务](Auth.md)。官方服务的后台和生产配置由运营方维护。

用 Xcode 打开 `Client/iOS/Twelve.xcodeproj`，选择自己的开发团队并配置应用标识和签名。启动后选择「连接自己的服务」，扫描自建实例的二维码或输入地址。详见 [iOS 接入与文件协议](iOS.md)。

## 导出服务部署包

在仓库根目录执行：

```sh
python3 Deploy/NAS/export.py build/Twelve-NAS.zip
python3 Deploy/Auth/export.py build/Twelve-Auth-Docker.zip --target docker
python3 Deploy/Auth/export.py build/Twelve-Auth-Cloudflare.zip --target cloudflare
```

## 原生实况

从同一个 PHAsset 导出原始 `.photo` 和 `.pairedVideo`。经过编辑的实况也上传拍摄原件。两个文件保留原始格式、配对标识及 MOV 中的声音和时间信息。缩略图可独立生成。上传时按组件登记字节数与 SHA-256，所有组件完整且校验成功后才发布一条相册记录。下载后再次核验原件，网格浏览使用缩略图。iOS 在网格和详情中均先显示缩略图，长按后才读取配对原件并由 PHLivePhotoView 播放，松开停止。保存前调用 PHLivePhoto 重建，同一个 PHAssetCreationRequest 将静态照片及动态视频写入系统照片。

实现参考了 [LimitPoint 的资源提取和写回](https://github.com/LimitPoint/LivePhoto/blob/master/LivePhoto.swift)、[Media 的 PhotoKit 保存实现](https://github.com/chris-swift-dev/Media/blob/master/Sources/MediaCore/API/LivePhoto/LivePhoto.swift) 和 [Apple 的 Live Photos 示例](https://developer.apple.com/documentation/avfoundation/capturing-and-saving-live-photos)。

## 服务与发布

- `Backend/Cloud/Session/` 负责设备身份、成员、邀请、媒体清单和短期传输会话。设备身份保存在本机钥匙串。换机后可凭链接重新加入，创建者身份留在原设备。重置链接后，已有成员仍能使用相册。
- `Backend/Cloud/Transfer/` 复用传输鉴权、R2 分片及范围读取工具。每片 8 MiB，中断后在当前上传队列重试可跳过已上传分片。现有定时任务回收超过 24 小时的未完成上传。
- 自建实例的容量和上传限制由部署者管理。配置方法见 [NAS 部署](NAS.md) 和 [Workers 自建部署](../Deploy/Cloud/SelfHosted/README.md)。
- 云端文件使用私有桶中的 `friend-albums/` 对象前缀，元数据使用 `friend_album` 系列表。自有邀请域名的 Associated Domains 配置见 [iOS 接入](iOS.md)。
- Xcode 和 App Store Connect 使用 App ID `com.example.twelve`。签名时需要 Associated Domains  和 Sign in with Apple。新版邀请使用 `twelve.example.com/a/` 网页和 App 打开按钮。

## 验证

使用 Node.js 24.13 或更高版本，在仓库根目录执行 `npm ci`。以下命令验证自建管理后台、NAS 和独立认证服务。Workers 测试使用本机临时数据库和对象存储。

```sh
node --test Tests/selfhost-worker-console.test.mjs Tests/nas-auth.test.mjs Backend/NAS/tests/*.test.mjs Backend/Auth/tests/*.test.mjs
```

真机验收用一台 iPhone 拍摄并上传实况，另一台通过链接加入、保存，然后在系统照片中检查只有一个项目、显示「实况」、长按可以播放。再次从系统照片选择该项目上传，应仍被识别为实况。分别覆盖冷启动、热启动以及仅在 iCloud 中留存原件的照片。

站长可以直接使用带管理后台的纯 Workers 部署包。仓库根目录运行 `python3 Deploy/Cloud/SelfHosted/export.py build/Twelve-Workers.zip` 即可生成预打包 Worker、部署模板和初始化 SQL。[Workers 自建部署](../Deploy/Cloud/SelfHosted/README.md)
