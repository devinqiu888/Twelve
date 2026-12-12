# 云端认证服务 · Cloudflare Workers + D1

认证服务部署到自己的 Cloudflare 账号，用户和 NAS 凭证保存在绑定的 D1 数据库。照片、实况配对文件和视频继续存放在相册 NAS。

## 部署

在含有 `wrangler.example.toml` 的目录操作。独立包目录名为 `Twelve-Auth-Cloudflare`，合并包中为 `Cloudflare/`，仓库中为 `Deploy/Auth/Cloudflare`。

1. 复制 `wrangler.example.toml` 为 `wrangler.toml`。首次部署运行 `npx wrangler login` 和 `npx wrangler d1 create friend-album-auth`，将返回的数据库 ID 写入配置的 `database_id`。
2. 在独立包或合并包运行下列命令。在仓库的部署目录运行时，将 `shared/schema.sql` 和 `cloudflare/create-account.mjs` 分别换为 `../../../Backend/Auth/shared/schema.sql` 和 `../../../Backend/Auth/cloudflare/create-account.mjs`。

```sh
npx wrangler d1 execute friend-album-auth --remote --file=shared/schema.sql
npx wrangler deploy
node cloudflare/create-account.mjs
```

3. 账号工具需要 Node.js 22 或更新版本。为每位好友单独运行一次，在绑定的 D1 控制台执行它输出的 INSERT 语句，再把个人登录码私下交给该好友。
4. 在相册 NAS 上设置 `AUTH_MODE=selfhosted` 和 `AUTH_ORIGIN=https://你的认证域名`，重新启动相册容器。好友在 iPhone 上连接 NAS，确认认证域名后登录，通过邀请加入相册。

已有部署升级时继续使用原来的 Worker 名称、域名和 D1 数据库 ID，并根据新模板更新配置中的 `main` 入口。要在本机验证，可用 `--local` 初始化本地 D1，再运行 `npx wrangler dev`。[Cloudflare D1 部署说明](https://developers.cloudflare.com/d1/get-started/)

## 账号管理

在 D1 中运行 `UPDATE album_accounts SET enabled=0 WHERE id='账号ID';` 可停用账号。NAS 下次向认证服务校验时即会拒绝该账号；已签发的单项文件传输凭证可用到自身到期。更换泄露的个人登录码时，生成新码，把新摘要更新到原账号的 key_hash，并删除该账号在 friend_album_grants 中的旧会话。保留账号 ID 可以继续使用原有成员身份。备份及恢复 D1 数据库可保留账号映射。
