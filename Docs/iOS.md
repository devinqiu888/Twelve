# 自建 Twelve · iPhone 客户端

打开 `Twelve.xcodeproj`，在 Xcode 选择自己的开发团队和 iPhone。最低版本为 iOS 17。首次启动可以直接选择「加入 拾贰 官方服务」。官方服务用设备身份识别当前设备，用五位邀请码核对准入资格。使用自建实例时，点「扫码连接」，扫描管理员的连接码或从照片选择二维码截图。也可在 iPhone 上打开管理员发来的连接页，点「在此 iPhone 上连接」。App 会验证服务并进入相册或登录页。没有连接码时，可选择「自建 Cloudflare 服务」或「连接 NAS」，填写管理员提供的 HTTPS API 地址。输入域名时客户端会补上 `/friend-albums`；反向代理使用其他前缀时填完整路径。核对实例名称、文件传输与邀请地址后，点「使用此服务」。再次启动直接进入「我的相册」。点首页左上角的设置可切换服务，点右上角加号可新建相册或通过链接加入。

在相册内点「选择」，勾选项目或点「全选」，再点底部的「保存」。进度条会显示当前下载进度和已保存数量；停止或部分失败后，可以继续保存剩余选中项。打开单个项目后，右下角依次是分享原件、保存到系统照片和查看文件信息（ⓘ）。实况的原件分享包含静态照片和配对视频两个文件。

客户端使用同一套相册协议处理原图、配对的原生实况和视频。打开实况照片先显示缩略图。在网格或详情中按住照片才读取配对原件并播放，松开停止。部署者负责存储服务的账户及访问控制。iPhone 保存每个实例的设备身份，文件传输使用服务端按项目签发的短期凭证。

## 相册加入审批

创建相册时可选择「需我批准」或「持链接直接加入」，前者为默认值。打开邀请后，好友在提醒框内填写称呼，需要审批时还可以留言。首页显示个人申请状态，相册所有者可点相册下方的待审批数量，或从相册右上角进入「相册管理」。在这里可以批准、拒绝、移除成员和暂停邀请。重置链接在同一个管理菜单中。

部署升级时，先将仓库内可重复运行的 `Backend/Cloud/schema.sql` 应用到两个 Worker 共用的 D1，再同时更新 Session 和 Transfer。NAS 更新容器后会在启动时应用表结构。已有成员保留资格。移除成员会让后续文件请求失败，之前签发的传输凭证在该成员重新加入后也无法恢复使用。已经存入系统照片的原件仍由本地用户持有。

## 连接 NAS

管理员启动 NAS 包里的 Docker Compose，把受信任的 HTTPS 域名反向代理到相册服务。管理员在 NAS 的 HTTPS 首页即可找到连接码。Cloudflare 部署使用相册 Session Worker 的 `/friend-albums/connect` 页面。连接码只包含服务地址。若 NAS 设置了连接密码，先输入管理员提供的密码。启用自建账号时，再粘贴管理员创建账号时签发的 fac_ 登录码。邀请网页的「在 拾贰 中打开」也可用于管理员自己的域名。好友在外网时，需要 NAS 的公网 HTTPS 入口或双方都能访问的 VPN 内网地址。认证服务只验证身份，文件经 NAS 传输。

NAS 端设置 `AUTH_MODE=selfhosted` 与 `AUTH_ORIGIN` 使用自建账号。独立认证服务的源码包提供 Docker Compose + SQLite 和 Cloudflare Workers + D1 两种部署方式，附账号管理工具与部署说明。该模式无需安装 FeedMeBro 主后端。

## 服务发现

相册 API 在 `GET {apiBase}/server-info` 返回 HTTP 200 和下列 JSON。两个发现接口都允许匿名读取。示例域名需替换为部署者自己的地址。

```json
{
  "service": "friend-album",
  "version": 1,
  "name": "我们的相册",
  "storage": "Cloudflare R2",
  "transferBaseURL": "https://files.example.com/friend-albums",
  "invitationBaseURL": "https://albums.example.com/a"
}
```

文件服务的 `GET {transferBaseURL}/server-info` 返回 `{"service":"friend-album-transfer","version":1}`。实例换用 S3 时，可在其服务端适配器实现相同接口后，将 `storage` 填为实际存储名称。当前仓库附带 D1 + R2 和 SQLite + NAS 磁盘两种实现。单独填写 S3 桶地址无法提供相册成员、邀请和文件传输 API。

### 官方设备五位码试点

iPhone 仅在官方 Session 的发现请求中附带现有设备 bearer。文件服务和自建实例的发现仍然匿名，发现请求拒绝重定向。App 每次重新确认官方准入策略，保存连接时清除试点字段。同一个 bearer 用于 App Attest 挑战、注册确认和短码兑换。

若注册响应丢失或无法确认，App 使用原密钥领取一次性 `confirm` 挑战，对正文 `{}` 的原始 UTF-8 字节生成 assertion，再提交到 `POST /friend-albums/admission/v2/register/confirm`。服务端确认后，才保存本机的已注册状态。确认本身不占用席位或核销邀请码。

只有运维按官方后端 66d4479 的撤销流程确认清理旧绑定后，才在五位码页面选择「恢复设备验证密钥」，并确认换钥。App 保留现有设备 bearer、相册连接和待处理的派对邀请。试点的真实 App Attest 签名、服务器生产配置和渠道交付仍需单独验证。

## v1 调用约定

未声明 authentication 的实例使用设备身份。iOS 对自建账号使用 `authentication: "album-account-v1"` 和 HTTPS 的 authenticationBaseURL，登录凭证绑定当前 NAS 地址；文件 API 只从 `Authorization: Bearer <ticket>` 请求头接收短期传输凭证。自建客户端若曾通过 URL 查询参数发送 Worker 票据，升级前应改用该请求头。反向代理需保留 Authorization 和 Range 请求头，且应遵守私有响应的 no-store 缓存指令。iPhone 在验证内容摘要后缓存缩略图，缓存按实例和账号或设备身份隔离。详情可对照客户端 `App/CloudStorage/` 中的请求与解码类型。

| 操作 | 相对相册 API 的路径 | 结果 |
| --- | --- | --- |
| 新建或列出相册 | `POST /`、`GET /` | 新建提交 UUID 和标题；相册包含 id、title、shared 和毫秒时间戳 created |
| 邀请与加入 | `GET /{album}/invite`、`POST /{album}/invite`、`POST /join` | 获取或轮换邀请 URL；加入时提交 invitation |
| 浏览 | `GET /{album}/items?after=…` | items 和可空的分页游标 after |
| 上传 | `POST /{album}/uploads` | 提交媒体类型、项目 UUID、各组件文件名、大小及 SHA-256，返回 ready 和 token |
| 下载 | `POST /{album}/items/{item}/{component}` | 返回该组件的下载 token |

传输服务按 `/{album}/{item}` 提供 `GET /status`、`PUT /{component}/parts/{number}`、`POST /complete` 和 `GET /files/{component}`。实况项目同时包含 original 和 paired 两个原件，缩略图是独立可选组件。两份原件完整并通过校验后才发布。图片与动态视频原始字节必须保留，iOS 依靠原始配对信息还原为一个 PHLivePhoto。

## 邀请域名

邀请格式为 `{invitationBaseURL}/{UUID}`。在不同部署使用可区分的邀请前缀。用户能在 App 内粘贴自建域名的链接。如需点击网页链接直接唤起你的发行版，在自己的 Xcode 项目启用 Associated Domains，添加 `applinks:你的域名`，并在对应网站的 `/.well-known/apple-app-site-association` 配置自己的 Team ID、Bundle ID 和邀请路径。自建版可以仅使用相册服务和系统照片权限完成整个流程。

## 本地检查

在独立工程目录中，可以用以下命令在 macOS 验证服务发现、实例身份作用域和自定义邀请域名。测试通过内存中的响应检查兼容性。

```sh
swiftc -parse-as-library App/L10n.swift App/Servers/AlbumServer.swift App/CloudStorage/AlbumDeviceIdentity.swift Tests/VerifyServerDiscovery.swift -o /tmp/verify-album-server
/tmp/verify-album-server
```

如有同一张实况的相机原始 HEIC 和 MOV，可一并传给 `Tests/VerifyNativeLivePhoto.swift` 对应的检查程序。它使用与 App 相同的 PhotoKit 加载器。

```sh
swiftc -parse-as-library App/Media/LivePhoto/NativeLivePhoto.swift Tests/VerifyNativeLivePhoto.swift -o /tmp/verify-album-live
/tmp/verify-album-live /path/to/original.HEIC /path/to/paired.mov
```

## 相册管理

打开自己拥有的相册，点右上角「相册管理」。在「空间与上传」编辑容量和各类原件的单项上限，在「同时下载限制」控制整册和单个成员的下载数。账号模式支持在成员菜单委任协管员或发起所有权移交。协管员可从同一入口审批加入申请。仅浏览的成员可以查看静态预览。

管理页按当前相册角色显示身份、待审批申请和成员；所有者还可以调整资源限制和邀请。资源访问与协管身份分别生效，仅浏览的协管员也能审批申请。点首页左上角的服务名称进入服务设置，根据实例状态可选择「认领此服务」或「管理此服务」。

下载原件、实况组件和缩略图时，客户端通过所选服务的会话获取组件票据。若文件服务明确返回票据失效，客户端为同一账号和组件重新领票一次。账号会话被拒绝时返回登录流程；成员权限变更时刷新权限并停止不允许的批量操作。限流等待期间可取消。

导出工程可在 macOS 单独验证票据续签、失败处理、排队和取消行为。

```sh
swiftc -parse-as-library App/CloudStorage/AlbumDownloadQueue.swift Tests/VerifyDownloadQueue.swift -o /tmp/verify-album-queue
/tmp/verify-album-queue
```
