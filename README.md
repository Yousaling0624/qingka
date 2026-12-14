# 轻卡 QingKa

本地优先的 Android 减脂记录 App。Flutter + Riverpod + Drift，中性大圆角 Bento 界面、深浅双主题、中文单语言。

## 文档与工程准则

- [CONTRIBUTING.md](CONTRIBUTING.md)：分支、提交、质量门禁、测试、安全与 PR 准则
- [CLAUDE.md](CLAUDE.md)：目录结构、Riverpod/Drift 约定、常用命令、硬规则
- [GITHUB_ACTIONS.md](docs/GITHUB_ACTIONS.md)：APK 自动构建、签名 Secrets、Release 与手机安装
- [scope.md](scope.md)：v1 产品范围与已定决策

## v1 已实现

- 首页 Bento 仪表盘：四环能量/宏量进度、还可吃热量、断食与体重半卡、今日记录与 7 天缺口迷你柱、下一餐翻页卡。
- 每日热量、蛋白质、脂肪、碳水、钠目标；支持 AI 结合基础代谢、完整日活动均值、每周目标与近 14 天记录生成热量、宏量和每日缺口，或按资料和活动量本地计算；结果按天缓存，避免刷新时目标跳动。
- 手动记录：352 条内置食物种子库（基础食材来自《中国食物成分表（第6版）》，另有中式菜品与套餐估算）、中文/拼音搜索、分类、克数/家常单位、自定义食物；输入菜名可先查本地库或让 AI 估算营养。
- 拍照记录：相册/相机 → DeepSeek / OpenAI 兼容的视觉模型 → 可改菜名/份量/营养的识别结果 → 记入餐次；识别成功的菜品会加入本地食物库，并按菜品区域裁切缩略图；无 Key 或模型不支持图片时走演示结果并给出明确提示。
- 下一餐推荐：AI 从本地食物库选 3 组方案并按本地营养数据重算；无 Key、关闭 AI 或断网时自动回退规则引擎，支持「换一换」和一键记入。
- 每日文案：AI 生成首页问候与一条当日提示，每天最多请求一次；失败或未配置时使用确定性兜底文案。
- 轻断食：16:8 / 18:6 / 14:10 / 20:4，进食窗口倒计时与进度。
- 趋势：7 / 14 / 30 天热量缺口柱状图、体重折线图、长按十字线与目标线。
- 健康数据：Health Connect 优先（步数、活动热量、基础代谢）；Android 通知使用权可读取华为运动健康等健康 App 通知中的步数与活动热量；演示模式兜底；首页标明来源与滞后。
- 设置：资料、目标、AI、健康数据（Health Connect / 健康通知）、轻断食、备份与恢复、关闭底栏模糊、清空数据。
- 备份：导出普通 JSON（不含 API Key），可从 JSON 恢复。
- 日界线 00:00；跨零点自动切换「今天」。

## AI 功能配置

AI 功能使用 OpenAI 兼容的 `GET /models` 与 `POST /chat/completions`，覆盖拍照识别、下一餐推荐、首页每日文案和每日目标计划。Key 不需要、也不应该写进源码或配置文件：

1. 打开 App，进入「我的 → AI 功能」。
2. 选择预设：DeepSeek、OpenAI 或自定义。新安装默认 DeepSeek，Base URL `https://api.deepseek.com/v1`、模型 `deepseek-chat`。旧 Qwen/DashScope 配置会显示为「自定义」并继续可用。
3. 填写 Base URL 与 API Key。输入裸域名或带 `/v1` 均可，保存时统一规范为单个 `/v1`。支持 `https://` 与 `http://`；本机或局域网模型服务可直接使用 `http://127.0.0.1:端口/v1`，App 会提示 http 下 API Key 为明文传输。
4. 点「拉取模型」通过 `/models` 获取列表并搜索选择；也可以手动输入模型名兜底。
5. 点「测试连接」：先验证 `/models` 的地址与 Key，再用所选模型发一条极短对话验证模型可用，失败会标明发生在哪一步。
6. 保存后再使用。App 不设置本地调用次数上限，额度与限流以服务商返回为准；`/models` 和失败请求不影响任何计数。

没有 Key、关闭 AI 或断网时：拍照流程回退演示结果，下一餐回退本地规则引擎，首页文案使用确定性兜底，每日目标回退本地公式，均不阻塞记录。按菜名补充食物时会先查本地食物库，找不到再让 AI 估算；所选模型需要支持图片输入才能拍照识别，接口返回不支持图片时 App 会明确提示切换模型。

Key 通过 `flutter_secure_storage` 存进 Android 安全存储（key 名 `ai.apiKey`），不会写入 SQLite、源码或备份 JSON。本项目不使用 `.env` 注入 AI Key。

## 从通知读取活动热量（华为运动健康等）

华为运动健康不直接写 Health Connect，但会在通知里展示今日步数与活动热量。轻卡通过 Android `NotificationListenerService` 读取这些健康 App 的通知：

1. 在华为运动健康里打开今日活动 / 步数通知。入口随版本不同，通常在「我的 → 设置 → 消息通知」，或手表的活动通知卡片。
2. 打开「我的 → 健康数据 → 健康通知」，点「去开启通知使用权」，在系统「通知使用权」列表里允许「轻卡」。
3. 回到轻卡；通知里出现「今日活动热量 / 步数」后会自动读取。若首页仍是演示数据，点提示里的「使用」关闭演示。

- 只监听 `com.huawei.health` 等健康 App 的白名单包名，其他通知内容不保存；通知原文只存在应用私有 SharedPreferences，按天清理，不写入 SQLite、备份或日志。
- 通知里的数值按当日累计值处理：同一指标取最新一条通知覆盖，不做累加；没有步数时只更新活动热量。
- 数据优先级：Health Connect（有数据时）→ 健康通知 → 最近 7 天均值 / 活动量估算。
- 不同版本的通知文案可能不同；解析器支持常见中英文「活动热量 / 消耗 / 千卡 / 步数」写法，并会忽略目标值、单次运动与周/月汇总。

## 从 Health Connect 读取基础代谢

「我的 → 健康数据 → Health Connect」首次授权时会同时申请基础代谢读取权限（`READ_BASAL_METABOLIC_RATE`）。体脂秤或健康 App 写入 `BasalMetabolicRateRecord` 后，轻卡取最近 7 天最新一条有效记录（500–5000 kcal/天）用于每日目标；没有记录时回退 Mifflin-St Jeor 公式。基础代谢只用于计算 TDEE，不是摄入下限；摄入可以低于 BMR，缺口由饮食和活动共同构成，唯一硬下限是 1200（女）/1500（男）kcal。已授权但缺少基础代谢权限时，操作按钮会显示「补全授权」。

## 视觉与主题

- 颜色、字号、间距、圆角全部来自 `lib/core/theme/app_tokens.dart`，页面通过 `context.tokens` 读取；浅色背景 `#F0F1F3`、卡片 `#FFFFFF`，深色背景 `#0B0B0C`、卡片 `#1C1C1E`。
- 卡片 24dp 圆角、页面边距 16dp、卡间距 12dp、内边距 20dp；嵌套块 14dp。卡片无边框无阴影，数据用色仅出现在环、柱和图标上。
- 强调色默认雾蓝 `#5B8DEF`，提供珊瑚/琥珀/水青/紫藤/松绿与自定义；`accentStrong` 自动满足文字对比度，深色模式数据色提亮约 8%。
- 只有浮动底栏使用背景模糊（28dp），页面卡片与底部弹层均为实色；「我的 → 关闭底栏模糊」可切换为不透明底栏。
- 数字字体为随包分发的 Manrope 400–700（SIL OFL，许可页可查），启用 tabular figures 防止数字跳动；中文使用系统字体。
- 动效集中在 `lib/core/theme/app_motion.dart`：按压缩放 150ms、选中 200ms、环/数字 600ms，并尊重系统「移除动画」设置。
- 根页面使用 `AppPageScaffold` 的大标题滚动框架；二级页使用 `AppDetailScaffold` 的 52dp 紧凑标题栏与可选固定底部操作，长列表通过 sliver 懒加载。

## 目录结构

- `lib/core/db/`：Drift 表、`AppDatabase` 与生成代码
- `lib/core/models/`：领域模型、设置 Key、断食与 AI 结果模型
- `lib/core/services/`：AI 连接/识别/菜名估算、食物库导入、菜品缩略图裁切、AI 推荐、每日文案、备份、健康数据（Health Connect / 健康通知）、本地推荐引擎
- `lib/core/theme/`：颜色/主题 token、动效与底栏玻璃/弹层组件
- `lib/core/utils/`：营养计算、日期与格式化
- `lib/core/widgets/`：公共 UI 组件
- `lib/core/providers.dart`：Riverpod Provider 集中注册
- `lib/core/router.dart`：go_router 路由表
- `lib/features/`：`home`、`log`、`onboarding`、`settings`、`shell`、`trends`
- `test/`：与 `lib/` 对应的单元测试和关键页面 widget 测试

## 构建（Windows 工具链）

项目在 Windows 的 `C:\dev-toolchain\projects\qingka`，WSL 软链为 `/home/yousa/project/qingka`。不要在 WSL 里跑 Flutter 编译。

```bat
cd /d C:\dev-toolchain\projects\qingka
set ANDROID_HOME=C:\dev-toolchain\sdk
set ANDROID_SDK_ROOT=C:\dev-toolchain\sdk
set JAVA_HOME=C:\dev-toolchain\jdk
C:\dev-toolchain\flutter\bin\flutter.bat build apk --debug
```

`android/gradle.properties` 里配置了本机 FlClash 的 Gradle 代理（`127.0.0.1:7890`），因为 Windows Gradle daemon 不继承 WSL 的代理环境变量。关闭代理后构建前请删除这几行 `systemProp.*.proxy*`，或把端口改成当前代理端口。GitHub Actions 构建前会自动移除这些行。

`android/app/build.gradle.kts` 固定使用 `compileSdk = 37`：`health`、`permission_handler_android`、`flutter_local_notifications` 的当前版本都要求 SDK 37（本机需已安装 `platforms;android-37.0`）。

安装到模拟器：

```bat
C:\dev-toolchain\sdk\platform-tools\adb.exe -s emulator-5554 install -r build\app\outputs\flutter-apk\app-debug.apk
C:\dev-toolchain\sdk\platform-tools\adb.exe -s emulator-5554 shell am start -n com.yousa.qingka/.MainActivity
```

## GitHub Actions 自动构建与发布 APK

推送到 GitHub 后，`.github/workflows/build-apk.yml` 会自动执行：

- 任意分支 / PR：`dart format` 检查 + `flutter analyze` + `flutter test --coverage` 通过后构建按 ABI 分包的 release APK（armeabi-v7a / arm64-v8a / x86_64），上传 artifact（保留 14 天）；PR 在正式构建通过后还会额外上传一个 debug APK（保留 7 天）。
- `main`：配置 release 签名后自动创建 / 更新 `latest` pre-release，手机可直接下载最新三个架构的 APK。
- `v*` tag：配置 release 签名后创建正式 Release，例如 `v1.0.0`。

CI 固定 Flutter 3.47.9 + Temurin 25 LTS（JDK 25），并自动移除 `android/gradle.properties` 里的本机 Gradle 代理配置。Gradle daemon 运行在 JDK 25；Android 字节码 target 保持 Java 17，保持 Android 兼容性。`versionCode` 以 workflow run number 为基数（Flutter 按 ABI 追加偏移），`versionName` 取自 `pubspec.yaml`。

签名 Secrets、keystore 生成、手机安装和排查说明见 [docs/GITHUB_ACTIONS.md](docs/GITHUB_ACTIONS.md)。

```bat
git tag v1.0.0
git push origin v1.0.0
```

## 开发与测试

```bat
C:\dev-toolchain\flutter\bin\flutter.bat pub get
C:\dev-toolchain\flutter\bin\flutter.bat analyze
C:\dev-toolchain\flutter\bin\flutter.bat test
C:\dev-toolchain\flutter\bin\flutter.bat test --coverage
C:\dev-toolchain\flutter\bin\flutter.bat run -d emulator-5554
```

格式化（`dart.bat` 在 Windows 侧缺少 git 时可能报错，可直接调用 SDK）：

```bat
C:\dev-toolchain\flutter\bin\cache\dart-sdk\bin\dart.exe format .
```

提交前必须通过 `dart format --set-exit-if-changed .`、`flutter analyze` 和 `flutter test`。CI 会对每次 push / PR 执行同样的格式检查、静态分析与覆盖率测试，全部通过后才构建 APK。

Drift 代码生成（改了 `tables.dart` 后）：

```bat
C:\dev-toolchain\flutter\bin\cache\dart-sdk\bin\dart.exe run build_runner build --delete-conflicting-outputs
```

## 已知边界（v1）

- 华为运动健康不直接写 Health Connect。可行路径是 GT4 → Gadgetbridge → Health Connect，或读取华为运动健康通知里的今日步数/活动热量；root hook 未随 App 实现。`MainActivity` 已改为 `FlutterFragmentActivity`，Health Connect 授权弹窗可用。
- 通知读取依赖系统「通知使用权」和华为运动健康实际通知文案；不同版本/机型可能需要调整关键词规则。轻卡不会读取白名单之外的通知内容。
- 食谱导入 UI、条码扫描、提醒、5:2 断食、云同步放到 v1.1。
- 拍照识别是估算，结果需人工确认；没有 API Key 时只返回演示数据。菜品缩略图依赖模型返回的 bbox，缺失时回退整张照片或餐次图标。
- 备份是未加密 JSON；换机后照片路径可能失效，营养记录不受影响。

## 数据

所有记录默认只在本机 SQLite。AI API Key 存在 Android 安全存储，不写入备份。

内置食物库的基础营养数据部分来自《中国食物成分表（第6版）》，经 [Sanotsu/china-food-composition-data](https://github.com/Sanotsu/china-food-composition-data) 整理；仅用于个人学习与本地饮食记录，不构成医学或营养建议。菜品、套餐与部分家常份量为估算值，实际营养随食材、做法和份量变化。该数据源未声明开源许可证，若需商业分发请自行取得授权。
