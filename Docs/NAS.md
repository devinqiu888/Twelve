# Twelve NAS 服务

这个服务在 NAS 上保存好友共享相册。SQLite 记录相册、邀请、成员和文件清单，媒体保存在本机卷。使用 Node.js 24.13 或更新版本。独立 ZIP 随附锁定的通行密钥运行库，不需要在 NAS 安装 npm 包；源代码检出后用 `npm ci --prefix Backend/NAS --ignore-scripts`。

## 选择对外入口

两种方式任选其一，提供相同的好友业务：连接二维码、服务密码、相册邀请、相册 API、上传和下载。无需分别为文件服务开放第二个端口。管理后台不在任何一个入口上。

| 用户已有的设施 | NAS 上怎么填 | Twelve 配置 |
| --- | --- | --- |
| NAS 自带 HTTPS 反向代理（推荐） | 来源填 HTTPS、好友使用的域名及端口；目标填 HTTP、`127.0.0.1`、`8787`。独立代理容器在同一专用网络时目标为 `albums:8787`。保留完整路径，不添加路径前缀。 | 用默认 `compose.yaml`；不必向路由器映射 8787。 |
| 只有端口映射，想让 Twelve 自己处理 HTTPS | 映射协议选 **TCP**；目标填 **NAS 局域网 IP**；内部端口填 **8443**；外部端口可选 443、9443 等。不要把映射目标填成 8787。 | 启用随包的 `compose.public-https.yaml`，提供证书即可，不另装反向代理。 |

**好友地址只填一次：** `PUBLIC_ORIGIN` 填好友实际打开的 HTTPS 地址，不加路径。比如外部 TCP 9443 映射到 NAS 的 8443，就填 `https://photos.example.com:9443`；外部 443 则不需要写端口。二维码、邀请链接和文件地址都使用这个外部地址，而非 NAS 内网 IP。

**直接 HTTPS 模式**在下方常规步骤准备好数据目录和 `.env` 后使用。将 `PUBLIC_CERT_DIR` 指向只含该域名证书链 `fullchain.pem` 与匹配私钥 `privkey.pem` 的目录；两者必须是容器能读取的文件（不要用指向挂载目录以外的软链）。证书须受 iPhone 信任，私钥仅授予服务 UID/GID 所需的读取权限，不随部署包分发。

```sh
docker compose -f compose.yaml -f compose.public-https.yaml up -d --build
```

默认发布 NAS 的 TCP 8443；也可设 `PUBLIC_HTTPS_PORT` 改 NAS 侧端口，或设 `PUBLIC_BIND_ADDRESS` 只绑定指定网卡。新实例还需按「登录方式」签发服务密码；旧实例须先在默认模式启用连接密码再开启直接 HTTPS。续期替换证书后用相同的两个 `-f` 参数执行 `restart albums` 才会加载新证书。仅启动默认 Compose 不会开启直接 HTTPS。

## 用 Docker Compose 启动

解压独立发行包后进入有 `compose.yaml` 的顶层目录。使用完整仓库时进入 `Deploy/NAS`。NAS 需要支持 Docker Compose 和本机可写的持久化目录。

从旧仓库目录升级时，沿用原来的 `.env`。如果原先使用相对的 `DATA_PATH=./data`，请改为已有数据目录的绝对路径，再从新部署目录启动。独立发行包沿用原目录时可继续使用原配置。

1. 首次部署执行 `cp .env.example .env`，将 `PUBLIC_ORIGIN` 改为 iPhone 和好友可访问的 HTTPS 源地址，例如 `https://albums.example.com`。它只包含协议、域名和可选端口。
2. 选择数据目录。默认目录可用 `mkdir -p data` 创建；群晖等 NAS 也可以设置 `DATA_PATH=/volume1/friend-albums` 并提前创建该目录。将 `NAS_UID` 和 `NAS_GID` 设为拥有此目录读写权限的数值用户和组。Compose 默认使用 1000:1000。SQLite WAL 和进程锁要求此卷所在的本机文件系统支持 POSIX 文件锁；将容器直接挂载到 NAS 本机磁盘。
3. 使用 NAS 反向代理时运行 `docker compose up -d --build`；直接 HTTPS 时改用上方双文件启动命令。
4. 仅供家人或团队使用时，可以只通过私网或 VPN 提供 HTTPS，无需路由器端口转发。确需让外部好友直连时，用受 iPhone 信任的 HTTPS 反向代理接到 `http://127.0.0.1:8787`；只放行业务路径（首页、`/a/`、`/friend-albums` 及其子路径、`/friend-album-files/`、按需启用的 Apple 关联文件），其他路径默认拒绝。保留 Authorization、Range、Content-Length、If-Match、Idempotency-Key 请求头及 ETag 响应头，单次请求上限至少 10 MiB。代理运行在容器内时可加入专用 Docker 网络，通过 `albums:8787` 访问，无需将宿主端口改成全网监听。不使用 host 网络，不向公网转发 8787、NAS 系统管理端口或数据卷。
5. 在浏览器打开 `PUBLIC_ORIGIN` 首页或 `/friend-albums/connect`，把页面上的二维码发给好友。好友在 iPhone App 点「扫码连接」，用相机扫描或从照片选择截图。同一台 iPhone 打开此页时，点「在此 iPhone 上连接」即可。连接后新建相册并将邀请链接发给好友；好友点开链接，在网页点「在 拾贰 中打开」，即可将该 NAS 的邀请交给已安装的 App，然后按提示登录、加入。邀请页也显示可复制的服务地址和完整邀请链接，支持在 App 内手动加入。

## 登录方式

**自建服务默认无需邀请码，沿用实例的连接方式。** 新数据卷首次启动即要求密码，未签发前拒绝业务请求。部署者在独立发行包目录运行：

```sh
docker compose exec albums node FriendAlbum/NAS/connection-password.mjs rotate
```

源码部署用 `Backend/NAS/connection-password.mjs`。命令仅在本机终端显示一次随机生成的 24 位密码。另行发给允许连接的人，不放入邀请链接、二维码、命令行参数、代理日志或公开页面。iPhone 选择服务后会先显示目标域名和「连接私人服务」，再进行原有账号登录/相册授权。手机钥匙串只存该实例签发的 90 天连接凭证，不存密码。改密运行相同命令，旧密码、所有旧连接凭证和此前签发的传输票据不再接受新请求，已有成员和本地已保存的照片不变。忘记密码也使用此命令，不提供找回明文。

升级已有相册库不自动锁住旧客户端；第一次执行 `rotate` 即启用且不能通过环境变量关闭。先升级需要访问的 iPhone 客户端。服务发现、连接二维码、邀请引导网页仍然公开，不包含相册清单、原件或密码。反代将 `X-Twelve-Connection` 仅透传到相册 API，并将其与 Authorization、密码请求体一并排除在日志外。错密按实际来源 5 次/10 分钟、实例合计 50 次/10 分钟限速，重启不会清空。知道连接密码不代表拥有任何相册成员权或后台权限。

| `AUTH_MODE` | 配置及用途 |
| --- | --- |
| `feedmebro` | 使用 FeedMeBro 官方认证服务。需要能访问官方认证接口且该接口已发布。 |
| `selfhosted` | 设置 `AUTH_ORIGIN=https://accounts.example.com`，使用自己部署的 Twelve 认证服务。它需要支持客户端登录以及 `POST /api/auth/friend-album/verify` 的 `album-account-v1` 契约。单独部署认证服务后再连接 NAS。 |
| `device` | 新部署配置示例使用设备身份，不连接外部认证服务。创建者身份随该设备的钥匙串保存，好友使用邀请加入。 |

使用账号登录时，认证服务核验面向当前 NAS 实例的凭证，NAS 再检查相册成员权限。认证失败或认证服务不可达时，相册 API 拒绝请求。文件下载凭证限单个项目和组件，有效期 30 分钟。认证模式或认证域名会影响成员身份，已有相册请保持原来的身份配置。

## 配置与持久化

| 配置 | 默认值 | 说明 |
| --- | --- | --- |
| `ALBUM_NAME` | 我的 NAS 相册 | iPhone 服务发现时显示的名称 |
| `TOTAL_GIB` | 50 | 整个实例的媒体逻辑配额，单位 GiB。新相册的默认配额为 5 GiB，服务管理员可调整以后新建相册的默认值。组装分片时磁盘还需临时空间。 |
| `NAS_PORT`、`BIND_ADDRESS` | 8787、127.0.0.1 | 宿主机监听端口和地址，由 HTTPS 反向代理对外提供服务。 |
| `APPLE_APP_ID` | 空 | 自行签发的 App 可填写 Team ID 和 bundle ID，例如 `ABCDEFGHIJ.org.example.album`。服务会提供 `/.well-known/apple-app-site-association`，App 需配置该域名的 Associated Domains。任意自建域名也能通过邀请页按钮打开已安装的原版 App，此按钮使用 friendalbum://join，无需为原版 App 修改 Associated Domains。 |

`DATA_PATH/media/<album>/<item>/` 下的 `original`、`paired`、`thumbnail` 分别是原件、实况配对视频和缩略图，原始文件名保存在清单里。只有所有组件的 SHA-256 均匹配，项目才出现在相册内。不完整上传保留 24 小时，服务在启动及每 30 分钟检查过期分片。备份时运行 `docker compose stop`、备份整个数据目录，再运行 `docker compose start`。迁移到新 NAS 时恢复整个目录并继续使用原来的公网域名和认证配置。

## 使用 Node.js 直接运行或验证发行包

在解压后的顶层目录可以直接运行下列命令。在完整仓库中运行时，将命令中的 `FriendAlbum/NAS/` 换为 `Backend/NAS/`。这里的 Node 启动示例显式提供运行环境；Compose 会自动读取其目录下的 `.env`。

直接启动 Node 时，未设置 `HOST` 默认只监听 IPv4 回环。镜像内为支持桥接网络显式监听容器网卡；Compose 的 `BIND_ADDRESS` 才控制宿主发布地址。这两处设置都不能代替对反向代理、IPv6、防火墙和路由器转发的检查。旧版 Docker Engine（28.0.0 以前）发布到回环仍有同二层网络可达的已知例外，见 [Docker 端口发布说明](https://docs.docker.com/engine/network/port-publishing/)。

```sh
PUBLIC_ORIGIN=https://albums.example.com DATA_DIR=./data HOST=127.0.0.1 PORT=8787 node FriendAlbum/NAS/server.mjs
```

```sh
curl -fsS http://127.0.0.1:8787/friend-albums/server-info
curl -fsS http://127.0.0.1:8787/friend-album-files/server-info
node --test FriendAlbum/NAS/tests/nas.test.mjs
```

若已有真实相机样本，可设置 `FRIEND_ALBUM_FIXTURE` 为包含同一实况的 `IMG_1853.HEIC` 和 `IMG_1853.mov` 的目录后再运行测试。测试在临时目录和回环端口验证相册权限、上传中断续传、原生配对字节、范围下载、并发完成、重启与过期清理。

在完整仓库根目录执行 `python3 Deploy/NAS/export.py build/Twelve-NAS.zip` 可重新生成独立发行包。导出器在隔离的暂存目录按 NAS 锁文件安装依赖，包含依赖及许可证，不收集仓库中的数据、环境变量或个人密钥。解压后可运行 `node --test FriendAlbum/NAS/tests/*.test.mjs`；如指定 `CHROME_BIN` 为本机 Chrome 可执行文件，且有 OpenSSL，可额外运行浏览器虚拟通行密钥验收。

## 在 iPhone 管理 NAS 实例

选择账号认证并启动服务后，可在部署者终端运行 `docker compose exec albums node Backend/NAS/pair.mjs`；独立部署 ZIP 内用 `docker compose exec albums node FriendAlbum/NAS/pair.mjs`。在 iPhone 的「扫码连接」中扫描终端的管理员二维码，登录并确认绑定账号。随后从「我的相册」顶部服务名进入「管理此服务」，设置服务名称、新相册创建权限及默认配额，查看用量和两个接口的可用性，向好友分享公开连接码。首次认领码在十分钟后过期。生成新码会取代此前未使用的码。

传输接口通过 Authorization 请求头校验短期票据。反向代理请透传 Authorization、Range 与 Cache-Control，并将认证请求头排除在访问日志之外。原件和缩略图均返回 `private, no-store`；iPhone 自己维护按身份隔离的缩略图缓存。

## 相册写入 API

`GET /friend-albums/server-info` 的 `capabilities` 独立公布 `dissolveAlbum`、`deletePhoto` 和 `leaveAlbum`。相册列表提供服务端计算的 `canDeletePhotos`、`membershipETag` 和 `revision`。也可通过 `GET /friend-albums/{albumID}/members/me` 取得当前成员 ID 和强 ETag，响应的 `ETag` 与 JSON 的 `membershipETag` 相同。

| 从 `/friend-albums/{albumID}` 发起的无请求体 DELETE | 实时权限 | HTTP 200 JSON |
| --- | --- | --- |
| 相册路径本身 | 当前所有者 | `albumID`、`revision`、`state: "dissolved"` |
| `/photos/{photoID}` | 当前所有者或已授权的协管员，包括删除他人上传的照片 | 上述公共字段及 `photoID`，状态为 `"deleted"` |
| `/members/me` | 当前非所有者成员，须发送 `If-Match: <当前成员强 ETag>` | 上述公共字段及 `memberID`，状态为 `"left"` |

所有写入须使用 UUIDv4 `Idempotency-Key`。服务端按认证主体隔离键，将方法、请求路径和条件与成功回执一并持久化七天。相同请求可重放原回执，包括成员退出或相册清理后。使用相同键提交其他请求会收到 `409 IDEMPOTENCY_KEY_REUSED`。自退缺少条件返回 `428 PRECONDITION_REQUIRED`，无效条件格式返回 `400 INVALID_REQUEST`，旧成员代次返回 `412 MEMBERSHIP_CHANGED`。所有者提供当前成员 ETag 请求自退时返回 `409 OWNER_CANNOT_LEAVE`，成员状态、清单 revision 和回执记录均不变。重新加入会签发新的成员 ETag 和传输授权代次。退出保留已发布的历史照片。

新媒体请求按票据、相册、成员、照片的顺序检查。无效或过期票据为 `401 TRANSFER_UNAUTHORIZED`，相册不可用为 `404 ALBUM_NOT_FOUND`，成员撤权或代次失效为 `403 MEMBERSHIP_CHANGED`，照片不可用为 `404 PHOTO_NOT_FOUND`。已放行的下载可读完，上传在发布前重查权限。App 解散立即停止新访问并永久关闭相册，后台自动重试清理数据。管理后台发起的解散沿用原有七天恢复规则。

客户端用相册列表和 `GET /friend-albums/{albumID}/items` 的 `revision` 对齐清单。收到写入回执后刷新列表及受影响清单，清除服务、身份和相册范围内对应的预览与上传队列。分页期间如果清单代次变化，从第一页重新读取。客户端自行保存到系统图库的文件由客户端及系统管理。

### 隔离 Docker 验收

在源码根目录执行。构建以当前提交标记，测试容器只使用容器内回环和临时目录。

```sh
revision=$(git rev-parse HEAD)
image="twelve-nas:album-writes-${revision}"
docker build -f Deploy/NAS/Dockerfile --label "org.opencontainers.image.revision=${revision}" -t "$image" .
docker image inspect "$image" --format '{{.Id}} {{.Architecture}}'
docker run --rm --network none --read-only --tmpfs /tmp:mode=1777 \
  --mount "type=bind,src=$(pwd)/Backend/NAS/tests,dst=/srv/Backend/NAS/tests,readonly" \
  "$image" node --test Backend/NAS/tests/album-writes.test.mjs Backend/NAS/tests/nas.test.mjs Backend/NAS/tests/console.test.mjs
```

自动化使用随机生成的一次性设备身份覆盖所有者、协管员、普通成员和外部人员。WebAuthn 管理角色由 `browser-console.test.mjs` 临时生成。共享账号模式联调时，在获准的非生产认证实例中由部署者为各角色单独执行 `docker compose exec auth node docker/accounts.mjs create`，再按私有渠道发放各自的临时测试账号登录码。通过相册所有者授权协管员并批准普通成员，外部人员保留登录资格但不加入相册。连接密码及登录凭据仅在获准终端和发放渠道内使用。

## NAS 私有管理室

默认 `ADMIN_ORIGIN` 为空，不创建任何管理监听器。公开端口 8787 没有管理 API。启用后也只创建 `DATA_PATH/ops-socket/admin.sock`（目录 0700、socket 0600）。管理员通行密钥与好友账号、设备凭据和 iPhone 实例认领码完全独立。普通相册反代不要挂载这个 socket 或数据目录。

1. 选择独立的**私有 HTTPS 域名**，例如 `https://albums-admin.home.arpa`，与公开业务域名使用不同主机名。仅在本机或 VPN 的私有 DNS 中解析。设置 `ADMIN_ORIGIN` 后重新创建 albums 容器。该设置本身不会发布管理端口。
2. 用与 NAS 服务相同的系统 UID 运行专用私有反代。以下为同机 Caddy 示例，仅绑定回环；VPN 部署将 bind 换为受 ACL 保护的 VPN 地址。证书必须由管理浏览器信任；保留原 Host 和 Origin。容器化代理只挂载 socket 子目录，不挂载数据卷或 Docker socket。不要把管理域名加入公网隧道或公网反代。

   ```caddyfile
   https://albums-admin.home.arpa {
       bind 127.0.0.1
       tls internal
       reverse_proxy unix//volume1/friend-albums/ops-socket/admin.sock {
           header_up Host {http.request.host}
       }
   }
   ```

3. 独立包在部署目录运行 `docker compose exec albums node FriendAlbum/NAS/console-pair.mjs pair`（源码版将 FriendAlbum 换为 Backend）。在私有页面「首次设置」输入十分钟有效的引导码，用支持 WebAuthn JSON 的新版浏览器登记通行密钥。已登记后不能再用引导码登录；遗失密钥需从本机终端显式运行同一脚本的 `revoke`，再重新配对。单实例一个运维身份；不支持多个具名管理员。引导码不放 URL、环境变量或代理日志。

登录管理室后，从「全部相册」进入「服务、身份与邀请码」。可以更改服务名称、新相册容量与创建权限，查看媒体占用和上传预留，暂停或恢复成员身份，并生成共享连接密码。设备模式按设备身份停权，账号模式按账号停权；后续相册请求和文件票据都会检查这个状态。

连接邀请码默认关闭。若站长选择启用，管理室可以签发、分页查看和撤销本实例的五位码。每个码可设置 1–1000 个连接名额和 1–365 天有效期，默认 1 个名额、7 天，在客户端的「服务连接密码」输入框填写。成功兑换后使用最长 90 天的连接凭据。撤销已兑换的码会中断对应连接，现有文件票据会重新签发。切换邀请模式会作废之前的连接凭据和该批邀请码。关闭后恢复实例原有的连接密码或旧实例原有的准入方式；新实例可在此页生成共享连接密码。相册成员权限、账号登录和管理员通行密钥始终独立。自建邀请码仅在本机数据库签发和验证。

4. 全部相册包括其他创建者的相册和回收站。点入查看成员、角色、设备别名、最近访问、媒体用量和操作记录。账号模式的旧安装显示「未登记」，不会拿账号或 IP 推算手机数；支持安装证明的新 iOS 客户端重新发现服务并访问相册后才会登记。最近访问不是在线状态。后台不提供媒体预览或下载。
5. 编辑名称、分配容量或邀请策略不会删原件。解散/恢复均须输入当前名称并重新验证通行密钥。从管理后台发起解散会停止服务端访问、作废旧链接及传输票据，保留成员和已有原件 7 天供恢复。App 所有者发起的解散始终禁止恢复。手机上已经保存的文件由手机管理。服务启动和每 30 分钟重试清理，保留期内原件仍计入容量。更换数据卷、回滚整个 SQLite 备份或使用旧版服务可能绕开新版生命周期，禁止降级直接打开生产数据卷；先做停机快照。

**安全边界。** 管理会话自登录起有效 7 天，退出或服务重启时失效。管理验证失败按操作在本实例共享 5 次/10 分钟预算，计数持久化；不存在被伪造转发头重置限额的情况。公开业务端按实际对端和全局设置不同的认证、认领、邀请、登记和创建预算，内存预算随重启清零。反代后的用户可能共享对端预算，宜在可信边缘再按真实来源限流；正常媒体分片不使用这些预算。仅凭设备认证不能审核陌生设备身份，面向开放互联网优先使用账号认证与受限创建策略。部署后仍须独立验收公网、IPv6、路由器和反代规则。
