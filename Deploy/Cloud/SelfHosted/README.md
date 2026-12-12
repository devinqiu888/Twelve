# Twelve 自建 Workers 服务与网页后台

一个 Worker 按域名分别提供相册 API、文件传输和管理后台。元数据写入站长自己的 D1，文件写入自己的 R2。新实例默认使用设备身份，无需第三方认证或连接邀请码。

## 部署

1. 解压部署包，进入含有 `wrangler.toml` 的目录。用有权管理目标 Cloudflare 账户的 Wrangler 4 登录。创建 D1 和私有 R2 桶，将数据库 ID、库名、桶名填入配置。把三处路由和对应的 HTTPS 地址替换成自己的域名。
2. 新库依次运行下列三条 D1 初始化命令。升级已有服务时先备份元数据，保留原 D1、R2、对象前缀、认证方式和传输密钥。旧库若有 `friend_album_roles` 表，先用下方 D1 命令执行一次 `merge-album-settings.sql`。若已启用过旧后台，且 `site_invites` 表尚无 `max_uses` 列，再执行一次 `invite-uses.sql`。然后运行三条初始化命令，并将业务流量切换到更新后的 Worker。
3. 为该 Worker 设置两个不同的 Secret。新实例可以分别执行 `openssl rand -hex 32` 生成，通过 Wrangler 的交互提示录入。管理员密钥保存在站长的密码管理器中。
4. 运行 `npx wrangler@4 deploy`。在管理域名首页输入管理员密钥。运行中的管理员会话最长 7 天。更换管理密钥会使旧会话失效。

```sh
npx wrangler@4 d1 execute twelve-selfhost --remote --file albums.sql
npx wrangler@4 d1 execute twelve-selfhost --remote --file statistics.sql
npx wrangler@4 d1 execute twelve-selfhost --remote --file console.sql
npx wrangler@4 secret put CLOUDSTORAGE_TRANSFER_SECRET
npx wrangler@4 secret put ADMIN_PASSWORD
npx wrangler@4 deploy
```

## 使用

后台提供服务名称、新相册默认容量和创建策略、相册成员审批、访问权限、相册容量与下载并发、身份暂停和恢复、活跃度与存储统计。存储扫描由半小时定时任务推进，管理页可以提前排队。管理身份与相册用户独立。设备模式按设备凭据停权；自建账号模式按账号停权。

「连接邀请码」默认关闭。开启后，站长可在网页签发五位码并设置连接名额（1–1000）和有效天数（1–365），默认 1 个名额、7 天；受邀者在客户端的连接密码框输入，成功后得到最长 90 天的连接凭据。切换模式会作废先前的连接凭据和邀请码。撤销已兑换邀请码会阻止对应连接，并使现有文件票据在下一次请求时重新签发。相册成员资格仍单独校验。

把相册域名首页的连接二维码或「在此 iPhone 上连接」链接发给用户。iPhone Build 12 在手动选择 Cloudflare 类型时会把要求连接码的服务误判成 NAS；使用连接二维码或首页连接按钮即可进入正确流程。
