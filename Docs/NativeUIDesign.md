# 成员相册：双端 UI 对照

同一职责仍从 iPhone 对应的 App 路径查找。平台之间共享文件主名和业务状态，不共享按钮外观。本轮只调整呈现和操作入口，不改变网络、票据、权限、校验或保存策略。

| 场景 | Android | HarmonyOS |
| --- | --- | --- |
| 选择服务 | 官方为深色实心主按钮，点一次自动连接；自建为浅色按钮，进入地址核对。 | 入口使用票券、服务器和相片图标配合入口名称，尾部为系统箭头，域名只在自建配置页出现；已获准设备直接进入相册。 |
| 成员列表 | 返回和刷新使用 Material 图标按钮；右上角加号展开带图标的「新建相册」「通过链接加入」菜单。 | 已登录官方身份冷启动进入权限首页；两列等宽方形封面，下方标记我拥有的/好友分享。首页加号提供创建（按权限）、链接和扫码，左侧服务菜单提供刷新、切换和账号退出。 |
| 登录 | 官方只显示服务名称；仅自建服务展示连接详情，提交按钮占满内容宽度。Scaffold 内边距只消费一次，保留键盘避让。 | 敏感字段保留可见名称，已输入文字时不依赖占位符。提交和发送验证码使用不同按钮级别。 |
| 相册详情 | 顶部以 48dp 图标按钮呈现返回、选择、分享、设置、添加；保留读屏名称。 | 单行 56vp 标题栏，图标保留 48vp 热区。有贡献权限时显示加号；选择、分享、管理移入 ArkUI「更多」菜单。多选时原位显示关闭、数量、全选、保存，不新增一排工具。 |
| 成员相册媒体 | `LazyVerticalGrid` 依可用宽度计算列数，正方形、2dp 间距，图片裁剪铺满。常态点开预览，多选模式点整格。 | ArkUI `Grid + Repeat.virtualScroll`，相同列数规则与 2vp 间距。网格独立滚动，不嵌套在旧的页面滚动容器中。 |
| 下载与重试 | 文件名及保存按钮在预览中；网格读屏说明包含类型与文件名。等待用不定进度；已知总量时用按字节驱动的 Expressive 波形进度。 | 网格不显示文件数据或保存按钮，视频角标在右下。批量保存、全选使用标题栏系统符号；传输时才显示进度和停止，失败才出现重试。错误保留文字，并随浅色或深色使用匹配的色值。 |

设置子页共用标题插槽、单个返回入口和分组表单；图标使用固定列宽。加入方式、到期时间、成员权限在触发行下展开，不再让浮动菜单脱离当前值。

分享使用 ArkUI `SheetOptions.title`、系统关闭按钮和系统标题边距。内容列表的 4vp 外边距不再用于标题，避免标题贴住圆角；有编辑步骤的表单仍保留明确的取消与返回。

相册设置采用可独立滚动的 ArkUI `List`、`ListItemGroupStyle.CARD` 和分组行：安全、管理身份、成员、资源限制、加入方式按设备与成员角色呈现。只读值在右侧；可操作行展开菜单、下级设置或系统确认弹窗，成员名单默认折叠。

新建、链接邀请、设备准入、分享和设置在原页上使用 ArkUI `bindSheet`；敏感操作用系统确认弹窗，系统分享调用 ShareKit 面板。官方身份没有短信登录表单。

分享使用原生 QRCode、剪贴板和 ShareKit；官方设置对普通成员只显示安全状态，管理员和所有者的操作按角色与服务返回值解锁。

## 规范和技能来源

- [Google Android Skills](https://github.com/android/skills)：本机的 `adaptive` 用于列表按宽度排布，`edge-to-edge` 用于 Scaffold 和 IME 内边距。不为这次 UI 打磨升级导航框架。
- [Compose Material 3](https://developer.android.com/develop/ui/compose/designsystems/material3)、[Compose 按钮](https://developer.android.com/develop/ui/compose/components/button)、[触控目标与无障碍语义](https://developer.android.com/develop/ui/compose/accessibility/api-defaults)：使用现有版本提供的原生控件和尺寸，不自行绘制按钮或进度动画。
- [华为《标题栏》](https://developer.huawei.com/consumer/cn/doc/design-guides/titlebar-0000001929628982/)：以图片为主的页面选普通单行标题栏，非高频操作收进更多；本应用浏览态右侧最多两个入口。
- [华为 HarmonyOS Design](https://developer.huawei.com/consumer/cn/design/) 和 [ArkUI Button](https://developer.huawei.com/consumer/cn/doc/HarmonyOS-references/ts-basic-components-button/)：按操作重要性选按钮级别，字号、明暗面板与间距在当前应用内保持一致。
- [社区 harmonyos-design 技能](https://github.com/zz8127/Harmony-os-skills/blob/master/design/SKILL.md) 作为查找字体、配色、布局和控件的目录；具体接口以华为官方文档和 Devin 的 SDK 编译结果为准。未全局安装第三方技能。
