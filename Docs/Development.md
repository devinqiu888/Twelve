# Twelve 开发与验证

在 iOS 17 及以上的 iPhone 上创建相册，把链接发给好友。装好 App 的好友可以点开或粘贴链接加入，上传原图、实况照片和视频，并保存到系统照片。新相册保存在用户选定的服务中。首次启动可一键连接 FeedMeBro 服务或填写自己的服务地址。再次打开直接进入「我的相册」，以封面浏览当前服务中自己创建及好友分享的相册。首页右上角的加号用于创建和加入相册。

在相册内点「选择」，勾选项目或点「全选」，再点底部的「保存」。进度条会显示当前下载进度和已保存数量；停止或部分失败后，可以继续保存剩余选中项。打开单个项目后，右下角依次是分享原件、保存到系统照片和查看文件信息（ⓘ）。实况的原件分享包含静态照片和配对视频两个文件。

## 用 NAS 与好友共享

NAS 通过 HTTPS 提供相册和文件接口，原件写入本地磁盘，成员、邀请与上传状态使用 SQLite。管理员可以复用 FeedMeBro 手机号登录，也可以用 Docker Compose 或 Cloudflare Worker 自建认证服务，给每位好友发放个人登录码。好友从邀请网页点「在 拾贰 中打开」，核对 NAS 和认证服务后加入。通过外网访问需要双方都能到达该 NAS 域名，或已加入同一 VPN。[NAS 部署](NAS.md) · [独立认证部署](Auth.md)

## 自建 iOS 前端

在仓库根目录运行以下命令，可以导出仅包含客户端、共享 PhotoKit 源码和协议说明的独立工程。导出工程使用自己的 Bundle ID，在 Xcode 选择个人或组织开发团队即可进行真机签名。

```sh
python3 Deploy/iOS/export.py /tmp/MyTwelve --bundle-id org.example.twelve
```

Cloudflare 存储部署模板在 `Deploy/Cloud/`。两个 Worker 绑定同一 D1 数据库，传输 Worker 另绑定私有 R2 桶。将两个模板复制为本地配置，填入自己的资源和域名，先用 `Backend/Cloud/schema.sql` 初始化 D1。为两个 Worker 设置相同的 `CLOUDSTORAGE_TRANSFER_SECRET`，再分别部署。自建 NAS 和独立认证可直接使用各自的 Docker 部署包。[客户端连接和 v1 协议](iOS.md) · [实例认领与服务管理](Administration.md)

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
- 官方设备准入实例限 50 台已获准设备，同一设备可建多本相册，每本默认及最高 50 GiB，不共用 50 GiB 整站额度。相册所有者可设置更低额度。未启用公益模式的实例仍默认每个身份最多创建 20 本，每本默认 5 GiB，整站默认 50 GiB。单张照片最多 100 MiB，单段视频最多 1 GiB；待完成上传也占用预留空间。
- 云端文件使用私有桶中的 `friend-albums/` 对象前缀，元数据使用 `friend_album` 系列表。自有邀请域名的 Associated Domains 配置见 [iOS 接入](iOS.md)。
- Xcode 和 App Store Connect 使用 App ID `com.example.twelve`。签名时需要 Associated Domains  和 Sign in with Apple。新版邀请使用 `twelve.example.com/a/` 网页和 App 打开按钮。

## 验证

使用 Node.js 24.13 或更高版本在仓库根目录执行 `npm ci`，运行 `npm test` 验证 NAS、认证和云存储。单独执行 `node --test Tests/cloud-storage.test.mjs`。测试在本地 Workers 运行时创建临时 D1 和 R2，覆盖独立成员加入、链接轮换、未完成实况不可见、分片续传、校验失败及下载字节一致性。

要复现原生样本验证，可从 [osxphotos 的公开样本目录](https://github.com/RhetTbull/osxphotos/tree/main/tests/test-images) 取同一组 `IMG_1853.HEIC` 和 `IMG_1853.mov` 放入临时目录。设置 `FRIEND_ALBUM_FIXTURE` 为该目录后运行相同测试，下载结果将位于其 `roundtrip/`。以下检查在 macOS 上使用与 App 共用的加载器，只读取这两个文件。

```sh
swiftc -parse-as-library Client/iOS/App/Media/LivePhoto/NativeLivePhoto.swift Client/iOS/Tests/VerifyNativeLivePhoto.swift -o /tmp/verify-friend-live
/tmp/verify-friend-live "$FRIEND_ALBUM_FIXTURE/roundtrip/IMG_1853.HEIC" "$FRIEND_ALBUM_FIXTURE/roundtrip/IMG_1853.mov"
```

真机验收用一台 iPhone 拍摄并上传实况，另一台通过链接加入、保存，然后在系统照片中检查只有一个项目、显示「实况」、长按可以播放。再次从系统照片选择该项目上传，应仍被识别为实况。分别覆盖冷启动、热启动以及仅在 iCloud 中留存原件的照片。

站长可以直接使用带管理后台的纯 Workers 部署包。仓库根目录运行 `python3 Deploy/Cloud/SelfHosted/export.py build/Twelve-Workers.zip` 即可生成预打包 Worker、部署模板和初始化 SQL。[Workers 自建部署](../Deploy/Cloud/SelfHosted/README.md)
