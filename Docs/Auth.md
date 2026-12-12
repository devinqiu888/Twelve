# Twelve 认证服务

选择一种方式部署认证服务。两种方式使用同一套账号、凭证和 NAS 校验接口，各实例保存自己的账号与会话。

| 部署方式 | 账号与会话存放位置 | 部署入口 |
| --- | --- | --- |
| NAS 上运行 Docker Compose | NAS 的 SQLite 数据卷 | [Docker 部署说明](Auth/Docker.md) · [Compose 目录](../Deploy/Auth/Docker/) |
| 云端运行 Cloudflare Worker | 自己的 Cloudflare D1 数据库 | [Worker 部署说明](Auth/Cloudflare.md) · [Wrangler 目录](../Deploy/Auth/Cloudflare/) |

相册 NAS 配置 `AUTH_MODE=selfhosted`，将 `AUTH_ORIGIN` 指向所选认证服务的 HTTPS 域名。用户仍在 iPhone 上连接相册 NAS。原件、邀请和相册成员保存在相册 NAS。

## 共同接口

认证服务提供两个 POST 接口。请求体均为 `{"audience":"https://nas.example.com/friend-albums"}`。

| 路径 | Authorization 中的 Bearer 凭证 | 返回 |
| --- | --- | --- |
| /api/auth/friend-album/session | 此认证实例签发的个人登录码 | NAS 专用 token、member、expiresAt（Unix 秒） |
| /api/auth/friend-album/verify | 七天有效的 NAS 专用 token | 校验成功返回 member |

客户端将 NAS 凭证保存在本机钥匙串，到期后重新登录。NAS 在相册 API 请求时向配置的认证实例核验，再检查本相册成员资格；文件传输另用短期凭证。数据库保存登录码和 NAS 凭证的 SHA-256 摘要。管理员对数据库和 NAS 有管理权限。

## 使用 FeedMeBro 账号

NAS 默认的 `AUTH_MODE=feedmebro` 使用官方账号。客户端直接向 FeedMeBro 现有手机验证码接口登录，再向同一官方 API 换取仅限目标 NAS 的凭证。手机号、验证码及 FeedMeBro 主账号令牌只发给官方登录域名。


## 相册管理员重新验证

客户端通过当前认证服务重新输入个人登录码，或完成 FeedMeBro 短信登录，向 `POST /api/auth/friend-album/admin-proof` 提交 `audience` 和 `scope`。后者由相册 ID、操作、目标成员 ID 组成。FeedMeBro 接口只接受最近两分钟签发的账号登录令牌。

签发的操作凭证有效期为两分钟。相册服务使用 `POST /api/auth/friend-album/verify-admin` 按相同服务地址与操作消费一次，再核对返回身份和当前会话。设备身份实例不提供协管员授权和所有权移交。应同步升级认证服务与相册服务，以启用这两条接口。
