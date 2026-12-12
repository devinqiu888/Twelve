# NAS 认证服务 · Docker Compose + SQLite

进入含有 `compose.yaml` 的目录。独立包的目录名为 `Twelve-Auth-Docker`，合并包中为 `Docker/`，仓库中为 `Deploy/Auth/Docker`。

```sh
docker compose up -d --build
docker compose ps
docker compose exec auth node docker/accounts.mjs create
```

等待 `auth` 显示 `healthy`。最后一条命令会创建一位用户，在当前终端显示账号 ID 和个人登录码。为每位好友分别执行一次，私下发送各自的登录码。Docker 模式自动建表，不需要 Cloudflare 账号或手动执行 SQL。

1. 在宿主机的 HTTPS 反向代理中，把认证域名（例如 `https://accounts.example.com`）转发到 `http://127.0.0.1:8788`，保留请求的 Authorization 头。证书要受 iPhone 和 NAS 信任。端口冲突时，在与 Compose 文件同级的 `.env` 设置 `AUTH_PORT=8789` 并相应修改转发端口。
2. 如果反向代理运行在容器内，可以通过共享的 Docker 网络访问 `auth:8788`；也可以把 `BIND_ADDRESS` 配成代理可达的 NAS 内网地址，并限制该端口的访问来源。
3. 在**相册 NAS** 的配置中填写下面两项，把域名换成实际的认证域名，再在 NAS 部署目录执行 `docker compose up -d`。iPhone 上仍填写相册 NAS 地址，按 App 提示输入个人登录码。NAS 和 iPhone 都需要能访问认证域名。

```dotenv
AUTH_MODE=selfhosted
AUTH_ORIGIN=https://accounts.example.com
```

更换登录码或停用账号可在认证部署目录操作。更换登录码会保留账号原有的相册成员身份，同时撤销已签发的 NAS 登录会话。

```sh
docker compose exec auth node docker/accounts.mjs rotate <账号ID>
docker compose exec auth node docker/accounts.mjs disable <账号ID>
```

账号和会话保存在 Docker 命名卷 `auth-data` 的 `/data/auth.sqlite`。更新时在同一目录运行 `docker compose up -d --build`，复用原数据卷。备份时先停止认证服务，再复制整个卷，恢复后用原认证域名启动。`docker compose down -v` 会删除该卷。


已有部署升级时，沿用原先的认证域名、Compose 项目名和数据卷。如果之前设置了 `.env` 或自定义卷，请将配置带到新部署目录。已签发的文件传输凭证可用到自身到期。
