# Twelve 原生客户端对照

安卓和鸿蒙欢迎页按官方服务、扫码、手动连接排列。手动连接使用同一份 HTTPS 表单核对 Cloudflare 或 NAS 服务。鸿蒙另有离线示例相册。相册首页可点服务名进入设置，在相册邀请菜单中可选择系统分享或当面出示二维码。以下版本记录描述对应版本的行为。

安卓 0.3.6：服务选择页重新设计为单一主操作和自建服务次入口。相纸图案由主题色绘制，不对应媒体文件或示例相册；窄窗纵排，宽度达到 720 dp 时分成左右两栏。普通枚举字段使用 Material exposed dropdown；成员权限与成员管理命令在同一上下文面板中分组，移除成员仍需确认。相册库直接展示封面，不再给封面和元信息叠加卡片。沿用项目的 Compose Material 3 1.5.0-alpha07、系统字体及动态配色。

可视验证：专用 Twelve AVD 跑 `node Tests/android-native-smoke.mjs`；只读 PartyPicMember AVD 先跑成员界面回归，再单独跑 `node Tests/android-material-layout.mjs`。后者检查紧凑、宽屏、深色大字号和返回路径，并恢复测试显示设置。

Android 上传失败后可以在弹窗内重试，也可以稍后从相册工具栏的「待上传项目」继续。运行 `node Tests/android-member-downloads.mjs --upload-retry` 可在 PartyPicMember 模拟器验证系统文件选择、上传失败和重试，并在临时 NAS 核对保存的原件。

安卓 0.3.5：服务入口和设置行使用 Material 3 Expressive 的按压变形按钮；Android 12 及以上使用系统动态配色，字体仍是系统默认。创建相册和成员权限的选项使用可滚动的单选面板。相册详情的“更多操作”按权限提供选择、分享、管理和接受所有权移交。添加相册支持链接、拍照或从图库识别邀请二维码；仅预览本服务的邀请，不自动申请。分享支持二维码、复制和系统分享。

所有者设置按身份、成员、资源和邀请分组；“空间与上传”“同时下载限制”读写服务端配置。设备模式不显示账号二次验证操作，官方普通成员可查看加密状态，不能修改加密或成员权限。安卓仍不是鸿蒙或 iPhone 全功能移植，扫码拍照也不是连续摄像头扫描。

安卓 0.3.4：首页只提供官方和自建服务，不再内置离线示例媒体。连接后以方形封面展示服务端返回的成员相册，申请记录单独列出；空列表提供加入入口，有权限时可新建。封面只读取缩略图，不下载原件，加密相册使用锁形占位。没有按相册名称过滤或删除服务端记录。服务选择页不显示装饰性相机图标；成员页的刷新和切换服务位于右上角菜单。

鸿蒙传输：详情标题栏显示系统进度环和实际已上传/已保存件数，上传粉色、下载绿色。准备、限流等待或等待系统图库时不显示虚构百分比；已知大小时按当前文件字节和本批队列位置更新。重试只在有剩余失败项时出现，停止上传在当前文件结束后生效。

0.3.7 鸿蒙模拟器验收：在本地相册服务中用此次生成的两张 JPEG 和一段 MP4 验证单项、批量、损坏拒绝、仅重试失败项及系统图库回读；通过系统选择器将该视频上传至另一测试相册，服务端独立核对文件名、长度和 SHA-256。上传中不显示重试，下载重试中不显示上一轮错误。设置的成员行左边缘、子页标题、原位选项及切换后的值均由 UI 驱动检查。此验收不涉及公网或鸿蒙真机，不代表后台或跨相册传输。

鸿蒙 0.3.5：官方只接受设备认证，不请求手机号、短信或个人登录码。复用系统 Asset Store 中原有的本机设备身份；另一个槽位只记录是否选中官方服务，不重复存放身份。冷启动向服务端读取有权访问的相册；未准入或准入已撤销才展示设备邀请码弹层。网络错误允许重试，不当作首次登录。自建账号认证独立于官方设备。首页采用两列方形封面，已加入与待审批分开。封面只请求缩略图，不下载原件。

新建、通过链接加入、设备准入、分享与相册设置均使用 ArkUI 原生 Sheet。分享相册支持二维码、复制、系统分享及失败重试，官方页面不显示明文域名。官方普通成员能读取加密状态，不请求成员管理接口；所有者可管理成员、邀请、资源限制；只有启用账号认证的自建服务才提供管理员二次认证。鸿蒙端不具备 iPhone 的加密密钥交换、设备授权和解密，不能在此版本开启加密。账号二次认证支持个人登录码或短信，未实现 iPhone 的联合登录按钮。

鸿蒙 0.3.4：成员列表将服务名和「我的相册」合并到同一标题区；相册内点「更多」选择照片、分享或管理，管理入口仅对相应角色可见。选择模式不再增加第二排工具，返回先退出选择。安卓布局保持 0.3.3。

0.3.3 对照远端 main `803747e` 的 iOS `Albums/BatchSave/AlbumRemoteSelectionGrid.swift`：成员相册以原生网格显示服务端缩略图。列数为可用宽度除以 100 后取整，最少两列；正方形、2 单位间距，单项不会拉伸成整行。点格子查看预览和文件信息，原件只在明确保存时下载；预览静态视频封面不代表视频已下载或能在此播放。

0.3.2 的相册工具栏与 iPhone 同位置：列表加号展开可用的新建/加入操作，详情右侧圆勾进入多选，分享、设置和添加原件以独立原生图标呈现。空相册显示照片占位图案；工具栏使用无障碍名称，不把说明文字画在图标旁。

0.3.1 起，两端首页的「加入 拾贰 官方服务」会在后台确认服务，按身份进入相册、准入或登录。不展示官方相册、传输或认证地址。只有「连接自己的服务」显示 HTTPS 输入、核对及确认按钮。相册详情的「添加原件」「分享邀请」「相册设置」按权限出现；官方邀请通过系统分享发送，不在页面上明文列出链接。

0.3.0 已增加普通相册的创建、上传、邀请及成员管理入口。哪些操作经过界面验收、哪些还没有移植，见[与 iPhone 的逐项对照](NativeParity.md)。下文的 0.2.0 记录保留为下载流程的历史验收。

双端样式、官方规范与技能来源见 [成员相册 UI 对照](NativeUIDesign.md)。

找同一个功能时，从各平台的 `App/` 进入；下面列出的路径只需更换平台和扩展名。iPhone 是目录和设计的基准，不是所有 iPhone 功能已经移植的声明。

| 在 App 下找 | 职责 |
| --- | --- |
| TwelveApp | 系统启动入口 |
| Servers/AlbumStartView | 首页、选择服务（iPhone、鸿蒙另有示例入口） |
| Albums/AlbumCoverView | 相册封面；安卓使用成员相册缩略图或状态图标 |
| Servers/AlbumServerSettingsView | 输入地址、检查进度和错误 |
| Servers/AlbumServer | HTTPS 服务发现和传输服务验证 |
| Samples/TwelveSample | iPhone 和鸿蒙的离线样例，不随安卓包分发 |
| Albums/BatchSave/AlbumRemoteSelectionGrid | 媒体网格；两端首版只支持单项打开 |
| Media/MediaDetailView | 图片详情、视频播放、保存入口 |
| Media/MediaFiles | 保存原件到平台图库 |

示例：`Client/iOS/App/Media/MediaDetailView.swift`、`Client/Android/App/Media/MediaDetailView.kt`、`Client/Harmony/App/Media/MediaDetailView.ets`。样片也在同名 `App/Samples/` 路径供查看。安卓直接编译 `App/`；鸿蒙的 `App/` 是指向实际 Stage 模块源码的目录链接，不是第二份源码。

**安卓 0.2.0：成员下载。** 选择官方或自建服务，核对相册、文件传输及认证地址，点「使用此服务」。依实例输入服务连接密码、个人登录码或手机号与短信验证码；设备模式使用本机按实例隔离的身份。服务要求准入时另填邀请码。认证不会自动加入相册，只显示服务返回给此身份的相册。个人登录码和短信验证码不落盘，账号会话只在当前进程中保存。

打开已加入的相册即可看媒体清单和经大小、SHA-256 核对的缩略图。点单项「保存原件」，或勾选多项后点「保存所选」。读取短期票据后从公布的文件服务流式取件；传输繁忙按 Retry-After 等待，过期票据重新申请一次。进度显示当前文件字节与完成项数。未通过大小或 SHA-256 校验的原件不会发布到图库。「重试失败项」只处理失败的项目，保留本次相册页面中已成功的结果。

安卓新增文件仍可从 iPhone 同名路径查找：`Servers/AlbumAccountLoginView`、`Servers/AlbumAccountService`、`Albums/AlbumHomeView`、`Albums/AlbumLibrary`、`Albums/AlbumView`、`Albums/BatchSave/AlbumBatchSaveBar`、`CloudStorage/TwelveAPI`、`CloudStorage/AlbumFileTransfer`、`Media/AlbumMediaCache`。

**0.2.0 的边界。** 这是普通照片和视频的前台下载，不含上传、从邀请链接加入、加密相册解密、实况照片配对保存或杀进程恢复。仅有浏览权限不会显示原件保存按钮。鸿蒙端的对应能力和平台差异见下文。系统清单和构建文件按各平台要求组织，不创建同名空壳。

**本机环境与验证。** 在项目根目录执行下面的命令。默认使用已挂载并配置好的 External 外置盘，否则使用本机工具。设置 `TWELVE_NATIVE_HOST=local` 可固定使用本机，设置为 `external` 可固定使用外置盘。原入口 `Scripts/native-on-external.sh` 继续只使用 External。变量仅需在当前终端设置。

安卓客户端继续使用 Jetpack Compose Material 3 Expressive（Material 3 1.5.0-alpha07）、VideoView 和 MediaStore。本机安卓使用 Android Studio 自带 JDK、Android SDK 36 和项目 Gradle Wrapper。鸿蒙使用 DevEco Studio 26.0.0 或同版 Command Line Tools 编译备用桌面图标，最低兼容版本仍为 5.0.0(12)。本机脚本自动识别 `~/Library/Huawei/command-line-tools`，也可用 `TWELVE_HARMONY_CLI` 指定其他解压目录。默认查找 `~/Library/Android/sdk` 和 `/Applications/DevEco-Studio.app/Contents`，自定义位置可分别设置 `ANDROID_HOME` 和 `TWELVE_DEVECO_HOME`。

```sh
export TWELVE_NATIVE_HOST=local
npm ci
sh Scripts/native-tools.sh android :app:assembleDebug
sh Scripts/native-tools.sh harmony --mode module -p product=default -p module=entry@default assembleHap
node --test Tests/native-layout.test.mjs Tests/native-design.test.mjs
```

**成员相册回归。** 安装 FFmpeg（含 libx264）和支持 `req -addext` 的 OpenSSL。先在 Android Studio 和 DevEco 设备管理器各创建一台名为 `PartyPicMember` 的手机。安卓测试机使用控制台端口 5580，可在单独终端运行 `sh Scripts/native-tools.sh emulator -avd PartyPicMember -port 5580`。在 DevEco 设备管理器启动鸿蒙测试机。首次使用新建的鸿蒙模拟器时，在任一文本框完成系统输入法的首次设置。本机验收使用小艺输入法的基本模式。运行鸿蒙回归时只启动这一台鸿蒙模拟器。

```sh
sh Scripts/native-tools.sh adb devices -l
sh Scripts/native-tools.sh hdc list targets
node Tests/android-member-downloads.mjs --home-only  # 只检查首页，不保存媒体
node Tests/android-member-downloads.mjs
node Tests/harmony-member-downloads.mjs
```

两端均由测试临时启动本地服务，创建独立所有者、成员与相册，生成新媒体。只有独立包名的 QA 构建信任当次 localhost 证书。安卓首次构建需要联网获取依赖，成员回归复用 Gradle 离线缓存。验收产物分别在 `Client/Android/build/member-proof/` 和 `Client/Harmony/build/member-proof/`。另有安卓服务入口回归 `node Tests/android-native-smoke.mjs`，使用独立 AVD `Twelve`（端口 5574），不向系统图库写入示例原件。

Mac mini 本机验收使用 Android API 37 和 HarmonyOS 6.0.2（API 22）模拟器。两端均从系统图库读回本轮生成的两张照片和一段视频（7770、2074、2751 字节），验证损坏拒绝、单项重试和系统选择器上传。后端重新读取上传原件，逐项核对文件名、长度和 SHA-256。鸿蒙另验证了本地设备准入、重启恢复和撤销。

2026-12-01 在 External 完成上述验收：成员单独保存一张 JPEG，批量保存另一张 JPEG 与一段 MP4；测试把服务端视频改坏一个字节，安卓未将它发布到系统图库。恢复视频后，界面在 1375 / 2750 B 显示传输进度，只重试失败项。最后从 MediaStore 逐项读回，两张照片和一段视频的大小、SHA-256 均与上传时一致，各仅一份。这里使用临时本机服务和模拟器，不是公网短信登录、实体 NAS 或安卓真机验收。

安卓要求 External 上的 Android Studio JDK 21、Android SDK 36 和 Gradle 8.14.5，APK 路径为 `Client/Android/Launcher/build/outputs/apk/debug/app-debug.apk`。鸿蒙工程使用 DevEco 内置 SDK 编译、以 6.0.2 / API 22 为目标、兼容 API 12，工具入口是 `/Volumes/External/Twelve-Toolchains/HarmonyOS/command-line-tools/`；显式选择 External 时，外置盘未就绪会直接退出。未签名 HAP 用于本地模拟器；真机调试需要与包名、设备匹配的调试签名。不要将签名凭据提交到仓库。

**鸿蒙 0.2.0：成员相册。** 在「检查自建服务」或「查看官方服务」核对相册、文件和认证地址，明确选择「使用此服务」后才提交连接密码或账号。账号会话仅留在内存；设备模式按服务地址使用 Asset Store 保存随机身份。进入成员相册后只取预览，不自动下载原件。代码入口与 iPhone 对齐，例如 `App/Servers/AlbumAccountService.ets`、`App/Albums/AlbumLibrary.ets` 和 `App/CloudStorage/AlbumFileTransfer.ets`。

ArkUI 的单项保存、多选和失败重试共用一个队列。原件用单独的短期票据流式下载，临时文件通过大小和 SHA-256 核对后才进入系统图库确认框；每批最多 20 项。进度显示已保存项数与当前文件字节。拒绝图库确认、不支持的格式和写入错误不会计作成功；离开相册后不保留队列。无权下载、加密或需配对的资源不开放原件保存。0.2.0 不含上传、后台断点续传或生产短信验收。

鸿蒙验收脚本：`node Tests/harmony-member-downloads.mjs`。使用 External 上的 `PartyPicMember` 手机模拟器与独立包名，和安卓复用同一套本地认证、相册服务和上传接口。脚本不会信任任意证书，也不访问已有相册。验收输出在 `Client/Harmony/build/member-proof/`。

2026-12-01 已在 External 的 DevEco Studio 26.0.1、SDK 26.0.1.130、HarmonyOS 7.0.0 模拟器完成上述验收。新相册上传两张 JPEG（7769、2073 字节）和一段 MP4（2750 字节）；单项与批量保存、同大小视频损坏拒绝、恢复后 1375 / 2750 B 进度、仅重试失败项均通过。用系统 `mediatool query/recv` 从图库 URI 独立读回，三份原件大小、SHA-256 一致，各仅一份。不等于真机签名或公网短信登录已验证。
