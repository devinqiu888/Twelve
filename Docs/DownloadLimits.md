# 同时下载限制

相册所有者在「同时下载限制」中设置整本相册和每位成员可同时传输的原件项目数，并查看当前项目数、成员数。默认整本相册 4 项，每位成员 2 项。整册支持 1–128 项，每人上限不能超过整册上限。调低上限后，已有传输继续；新项目等待名额释放。

名额在 NAS 或传输 Worker 实际响应原件和范围下载时分配。每位成员下载的每个项目占一个名额，同一张实况照片的原图和配对视频共用名额，每个组件同时传输一次；独立缩略图不占名额。预先获取的下载凭证也遵守此规则。服务端按实际传输释放名额，收到客户端取消会结束流。传输进展每八秒续约一次；进程退出或失联且三十秒没有续约后，该名额可被新请求回收。界面用量按未过期项目计算。

达到限制时，文件服务返回 HTTP 429、`DOWNLOAD_BUSY` 与 `Retry-After`。iPhone 显示「正在等待下载名额」，按服务端间隔稍作错峰后重试。已经完成的实况组件保留在当前下载目录内。停止批量保存或退出详情会取消相应的等待或网络传输。

相册 API 的 `GET /{album}/download-settings` 返回 `albumLimit`、`memberLimit`、`activeItems`、`activeMembers`。所有者用 `PATCH` 向同一路径提交 `{"albumLimit":4,"memberLimit":2}`。NAS 启动时应用数据库结构。Cloudflare 应先在共享 D1 执行新版 `Backend/Cloud/schema.sql`，再同步部署会话 Worker 和传输 Worker。

本地验证可运行 `node --test Tests/download-limits.test.mjs`。iPhone 的等待逻辑也可以在 macOS 上单独检查：

```sh
swiftc -parse-as-library Client/iOS/App/CloudStorage/AlbumDownloadQueue.swift Client/iOS/Tests/VerifyDownloadQueue.swift -o /tmp/friendalbum-queue
/tmp/friendalbum-queue
```
