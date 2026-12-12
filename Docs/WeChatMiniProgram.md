# Twelve 微信小程序首版

项目根目录为 `Client/WeChat`。在微信开发者工具导入此目录，以测试号或本地游客模式编译。`project.config.json` 使用本地 `touristappid`，通讯域名校验保持开启。业务文件位于 `App/`，职责、相对路径和文件主名对齐 iPhone。微信的启动清单和全局样式位于项目根目录。

只读参考为 `codex/ios` 的 `e67d765810d19ee796fc2888174dadadeb731897`。示例相册沿用该提交 `App/Samples` 的三张照片和一段 MP4。首页、列表、相册详情和媒体页均标注「离线示例」。首页进入列表，选「周末山海」进入详情，点任意照片或短片，从该项打开浏览页。左滑进入下一项，右滑返回上一项，首尾停在当前项。可在媒体区域或标题与页码区域滑动，也可使用上一项、下一项按钮。切换媒体或离开浏览页时停止原视频。短片复制到小程序自身文件沙箱后交给微信视频组件，读取失败时保留封面并显示错误。页面不请求账户身份、云相册或广告服务。

## 与 iPhone 的范围对照

| 能力 | iPhone 基准 | 小程序首版 | 接口待确认及微信限制 |
| --- | --- | --- | --- |
| 相册与媒体 | `AlbumHomeView`、`AlbumView`、`MediaDetailView` 从服务读取列表与媒体，可进入离线示例 | 已实现官方已加入相册列表，以及本地示例的详情、照片和短片浏览 | 官方媒体分页、预览与失效刷新待接入 |
| 官方设备码 | `DeviceAdmissionView` 提交设备凭证及短码至 `POST /admission/v2`，另有旧版 `POST /admission` | 使用 wx.login 兑换五位码，并按微信账号恢复已加入的相册列表 | 正式使用需配置小程序 AppID、合法域名和服务端微信准入 |
| 官方邀请 | `AlbumInvitationView`、`AlbumConnections` 验证来源、预览邀请、提交加入或审批；API 提供 `GET/POST /{album}/invite`、`POST /join` | 首页和示例相册列表均提供邀请加入说明及 App 下载指引 | 需确认微信分享卡片与邀请 URL 的映射、短码/加密密钥交接、邀请审批及过期处理。iOS Universal Link 的接收方式需另行适配微信入口 |
| 自建连接 | `AlbumStartView`、`AlbumServer` 支持扫码、输入地址及服务发现，随后按实例要求校验 NAS 密码、账号或设备 | 已提供 App 下载指引，未启用连接或扫码 | 确认已登记域名的 `server-info`、认证域名和传输域名是否可用。微信公网请求受合法域名和协议限制，无法直接承诺兼容任意自建地址。同局域网 IP 有例外，需真机验证 |
| 上传 | `AlbumUploads`、`AlbumFileTransfer` 选择系统媒体、上传媒资部件并提交 | 未实现 | 确认微信选取媒体的原件/配对部件、上传票据与分片协议、隐私声明和权限，以及微信生命周期下的队列续传 |
| 下载 | `AlbumDownloadQueue`、`AlbumBatchSave` 处理限流、续票、完整性和系统图库保存 | 未实现云下载或保存系统图库 | 确认下载票据、域名、Range、完整性校验、批量队列及写图库授权。实况照片配对写入与 iOS Photos 框架的等价能力待真机确认 |
| 权限及删图 | `AlbumMediaAccess`、`AlbumAuthorityView` 区分角色和媒体权限；`AlbumDestructiveAction` 按服务能力、媒体类型和 `canDeletePhotos` 展示删图 | 未实现成员权限或删图 | 确认能力字段、权限变化错误码及 `DELETE /{album}/photos/{photoId}` 的幂等键和回执。此处是服务端权限约束 |
| 解散 | 所有者在实例支持时确认解散；`DELETE /{album}` 校验幂等回执 | 未实现 | 确认能力字段、所有者校验、`dissolved` 回执及本地清理时机 |
| 退出 | 成员以 `If-Match` 绑定当前成员资格调用 `DELETE /{album}/members/me`；账号模式另有退出登录 | 未实现退出相册或退出登录 | 确认 ETag、幂等键、`left` 回执和撤权清缓存语义，以及未来账号会话如何退出 |

收到相册邀请的用户可以从首页或示例相册列表打开「相册邀请」，查看在 App 中扫码或粘贴邀请链接的路径。

对无法登记为合法域名的自建服务，首页「连接自建服务」区提供「下载 App 指引」。当前项目未登记公开下载链接，指引请用户联系相册组织者获取安装方式。参考 [微信支付官方文档中的小程序通讯域名规则](https://pay.wechatpay.cn/doc/v3/partner/4012089542) 和 [微信开放文档的打开 App 场景](https://developers.weixin.qq.com/miniprogram/dev/framework/open-ability/launchApp.html)。

## 验证

`node --test Tests/native-layout.test.mjs Tests/wechat-miniprogram.test.mjs` 检查跨端布局、微信配置、注册页面、离线路由、边界、样例文件和视频文件读写失败分支。Node 测试用本地替身验证页面方法，不覆盖微信运行时和真实媒体播放。

使用本机微信开发者工具 2.02.2610212 自带的 `wcc` 和 `wcsc` 离线编译了五个 WXML 页面及全局 WXSS。通过内置 wechatide-skill 0.3.14 的版本检查后，开发者工具报告微信登录已过期，发起扫码后的轮询仍为 `pending`。模拟器渲染、截图、视频解码和真机交互仍待验证。正式 AppID、真实登录和服务器接口均未参与验证。

## 五位码与微信身份接线

上表记录首版范围。本次新增独立的官方服务入口。请求固定发往 `https://twelve.example.com/friend-albums`。游客配置保留离线示例。正式联调需要小程序 AppID、合法请求域名以及服务端启用微信准入。

进入时先读取 `GET /server-info` 的 `wechatAdmissionCode: short-v2`，使用新取得的微信登录码调用 `GET /wechat/albums` 恢复准入。仅在收到 403 ADMISSION_REQUIRED 后显示五位码输入框。核销调用 `POST /admission/wechat`，正文只含 code，收到 admitted 为 true 后进入列表。每次受保护请求均使用新的 wx.login 凭据，授权头为 `Bearer wx1.<res.code>`。空数组显示「暂无相册」。客户端不会保存登录码或邀请码到本地存储。

官方相册邀请可粘贴或随启动页的 invitation 参数传入，准入后从列表继续。当前微信身份路由只提供核销和列册，用户可以复制保留的正式邀请链接，在 Twelve App 中完成加入或审批。小程序内直接加入需服务端另行提供支持微信身份的成员接口。当前验证使用本地替身和离线 WXML/WXSS 编译。

在安装好依赖的仓库根目录运行 `node Tests/integration/wechat-http.mjs` 可复跑 HTTP 联调。测试将当前客户端请求送到 127.0.0.1 随机端口，执行 Session Worker 路由、短码签发核销和临时 Miniflare D1 读写。wx.login、微信 code2Session 和边缘来源使用隔离替身。覆盖服务发现、首次未准入、核销、空列表、新客户端同账号恢复、另一账号不能复用邀请码，以及只列出本账号相册。真实设备登录及公众平台域名登记仍待核实。
