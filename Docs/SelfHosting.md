# 自建拾贰相册

## 自建 Cloudflare Workers

适合希望自己管理相册和存储、手头已有 Cloudflare 账户和域名的朋友。

### 自建费用

Cloudflare 向部署者的账户结算费用。首次使用 R2 需要在控制台完成订阅开通。以下额度按 2026 年 12 月 11 日的公开定价整理；部署时以账户当前套餐为准。[R2 开通说明](https://developers.cloudflare.com/r2/get-started/)

- **照片和视频存储。** R2 Standard 每个账户每月含 10 GB·月存储、100 万次 A 类操作和 1,000 万次 B 类操作。分片上传和合并会消耗 A 类操作，读取缩略图和原件会消耗 B 类操作。R2 公网出站流量免费，超额存储和文件操作按量收费。例如，同一账户整月持续存放 50 GB 原件，即使无人下载，仅原件就约有 40 GB·月计入付费用量。[R2 定价](https://developers.cloudflare.com/r2/pricing/)
- **相册请求、数据库和实时通知。** Workers、D1 和本项目使用的 SQLite 型 Durable Objects 都有免费额度，WebSocket 通知本身无需开通付费套餐。免费套餐触及限额时，相应请求可能失败。升级 Workers Paid 后，每个账户每月最低 5 美元，超过套餐内含用量还可能产生额外费用。R2 独立计费。[Workers 定价](https://developers.cloudflare.com/workers/platform/pricing/) · [D1 定价](https://developers.cloudflare.com/d1/platform/pricing/) · [Durable Objects 定价](https://developers.cloudflare.com/durable-objects/platform/pricing/)
- **域名。** 当前部署模板需要一个由该账户管理的域名。若需新购或续费，请另计域名注册商收取的费用。

**一键部署到自己的 Cloudflare 账户**

[![部署拾贰到 Cloudflare](https://deploy.workers.cloudflare.com/button)](https://deploy.workers.cloudflare.com/?url=https://github.com/devinqiu888/Twelve)

1. 准备已启用 R2 的 Cloudflare 账户，以及该账户下已激活的域名。点击按钮，登录 Cloudflare 并连接 GitHub，在向导中为新实例创建独立的 D1 数据库和 R2 桶。
2. 在 `ALBUM_ZONE` 填写域名，例如 `yourdomain.net`。确认 `albums`、`files` 和 `admin` 三个子域名均空闲。为 `ADMIN_PASSWORD` 和 `CLOUDSTORAGE_TRANSFER_SECRET` 分别生成并保存一组 64 位小写十六进制随机字符，可分别运行一次 `openssl rand -hex 32`。
3. 确认部署命令为 `npm run deploy` 后点击部署。安装程序会初始化相册数据库、发布 Worker 并绑定三个子域名。完成后，在 `https://admin.yourdomain.net` 用管理员密码登录，在 `https://albums.yourdomain.net` 扫码连接手机。请将示例域名换成自己的域名。

**手动部署**

1. 解压自建 Workers 部署包，在自己的 Cloudflare 账户创建一个 D1 数据库和一个私有 R2 存储桶。
2. 在包内的 `wrangler.toml` 填入数据库和存储桶信息，配置相册、文件传输和管理后台各自的域名。按部署指南依次初始化 D1，并分别设置传输密钥和后台管理密码。
3. 运行 `npx wrangler@4 deploy`，打开管理域名登录，设置服务名称和建册权限。
4. 在手机上扫描相册域名首页的连接二维码，连接自己的服务。建好相册后，把该册的邀请发给朋友。[完整命令与配置示例](../Deploy/Cloud/SelfHosted/README.md)

## 自建 NAS 服务

适合希望把原件保存在自己硬盘上的朋友。NAS 需要支持 Docker Compose，并有一个可持久保存数据的本机目录。

1. 从源码部署时进入 `Deploy/NAS`，从独立包部署时进入解压后含 `compose.yaml` 的目录。复制 `.env.example` 为 `.env`，将 `PUBLIC_ORIGIN` 填为好友实际访问的 HTTPS 地址，创建数据目录并确保容器有读写权限。
2. 已有 HTTPS 反向代理时，将它指向 NAS 的本地 HTTP 8787 端口，运行 `docker compose up -d --build`。如果由拾贰直接提供 HTTPS，按指南配置证书并启用随包的 HTTPS Compose 文件。
3. 新实例启动后，按指南在 NAS 终端生成服务连接密码。打开服务首页，将连接二维码和密码分别发给朋友。仅在内网提供服务时，朋友需要连接同一局域网或相应的 VPN。
4. 在 App 中扫码并输入密码，创建相册，再分享相册邀请。第一次部署时，可以请一位朋友上传一张照片，再从另一台设备保存原件，确认整个流程都能走通。[NAS 部署命令与连接说明](NAS.md)
