# GitHub Actions：自动构建、签名与发布 APK

本文对应工作流 [`.github/workflows/build-apk.yml`](../.github/workflows/build-apk.yml)，覆盖签名配置、Release 发布、手机安装和故障排查。

> 工作流本身只涉及 CI、Gradle 签名配置和文档，不改业务逻辑。

## 1. 工作流做了什么

| 触发 | 行为 |
|---|---|
| push 任意分支 | 格式检查 → `flutter analyze` → `flutter test --coverage` → 构建 3 个架构的 release APK → 上传 artifact（保留 14 天） |
| pull_request | 同上；正式构建通过后再额外构建一个 debug APK artifact（保留 7 天）；fork 拿不到 Secrets，release APK 自动回退 debug 签名 |
| push 到 `main` | 额外创建 / 更新名为 `latest` 的 pre-release，附最新 3 个架构 APK（仅 release 签名） |
| push `v*` tag（如 `v1.0.0`） | 额外创建正式 Release，附 3 个架构 APK（仅 release 签名） |
| 手动触发（workflow_dispatch） | 只构建并上传 artifact，不发 Release |

关键行为：

- **默认交付**：每次任务完成并通过质量门禁后，默认自动提交并 push 到 `main`
  触发本工作流，无需再次征求确认；若在独立分支开发，同时推送当前分支。推送后
  直接向用户汇报提交信息，不监听、等待或轮询构建与 Release 结果。
- **质量门禁**：`dart format --set-exit-if-changed .`、`analyze`、`test --coverage`
  任一失败，都不会开始构建。格式检查使用 Flutter 内置 Dart，与本地
  `dart format .` 一致。
- **发布签名门禁**：只有 `signed == release` 时才会创建 / 更新 Release。缺少
  Secrets 时构建仍会产出 debug 签名的 artifact 供排查，但不会把 debug 包发布给用户。
- **PR 调试包**：PR 在正式 build job 通过后，会额外构建 debug APK artifact，仅用于
  评审安装验证，不进入 Release，也不影响正式构建的签名与 versionCode。debug job
  依赖 build job，所以 analyze / test 失败时它也不会执行。
- **并发取消**：同一分支 / PR 有新推送时，自动取消仍在运行的旧构建。
- **按架构分包**：使用 `flutter build apk --release --split-per-abi`，一次产出
  `armeabi-v7a`（32 位 ARM）、`arm64-v8a`（现代手机）、`x86_64`（模拟器）三个 APK，
  不再生成 60MB+ 的胖包。artifacts 中同时包含 `SHA256SUMS.txt`。
- **APK 命名**：`qingka-<分支或tag>-<7位commit>-<run编号>-<abi>.apk`，例如
  `qingka-main-c197ca5-42-arm64-v8a.apk`。
- **版本号**：`versionName` 取自 `pubspec.yaml`（当前 `1.0.0`）；`versionCode` 以
  `GITHUB_RUN_NUMBER` 为基数，Flutter 会按 ABI 追加偏移（armeabi-v7a +1000、
  arm64-v8a +2000、x86_64 +4000），同架构的新构建仍可覆盖安装。
- **权限最小化**：workflow 顶层只有 `contents: read`；只有发布 Release 的 job
  声明 `contents: write`。
- **本机代理处理**：CI 会在构建前删除 `android/gradle.properties` 里的
  `systemProp.*.proxy*` 行（`127.0.0.1:7890` 在 GitHub runner 上不可用）。
- **Android SDK**：`compileSdk = 37`，runner 未预装时自动安装
  `platforms;android-37.0`。
- **Flutter 版本**：固定 stable `3.47.9`（与 `.metadata`、本地 Windows SDK、
  Dart 3.13.7 一致）。
- **JDK**：Temurin 25 LTS（与本地 `C:\dev-toolchain\jdk` 一致；Gradle daemon 运行在
  JDK 25，Android 字节码 target 保持 Java 17）。

> `artifact` 下载下来是 zip，且需要登录 GitHub；**手机安装优先用 Release 里的 APK
> 直链**。Release 中的文件不受 artifact 14 天期限影响。

## 2. 一次性设置清单

- [ ] 把仓库推送到 GitHub，确认默认分支名为 `main`；如果叫别的名字，修改
      workflow 中的 `github.ref == 'refs/heads/main'` 和构建摘要里的提示。
- [ ] 确认仓库 **Settings → Actions → General** 允许运行 Actions。默认的
      “Allow all actions and reusable workflows”即可；如果限制了 action，需要放行
      `actions/*`、`android-actions/setup-android`、`subosito/flutter-action`。
- [ ] 按第 3 节生成 keystore，并做好离线备份。
- [ ] 按第 4、5 节添加 4 个 Actions Secrets。
- [ ] 可选：按第 8 节配置 GitHub 原生邮件通知。
- [ ] 如果手机上装过旧的 **debug 签名**版本，首次安装正式版前需要卸载一次，见第 7 节。

如果本地还没有 remote（当前仓库就是这种情况）：

```bash
git remote add origin https://github.com/<owner>/<repo>.git
git push -u origin main
```

workflow 文件必须提交并推送到 GitHub 才会生效；只放在本地不会触发。

关于 Release 权限：

- 正常情况不需要改仓库默认权限；workflow 里的 `permissions: contents: write`
  只作用于 release job。
- 如果发布 Release 时报 `Resource not accessible by integration` / 403，到
  **Settings → Actions → General → Workflow permissions** 选择
  “Read and write permissions”，或让组织管理员放行。
- 公开仓库的 Actions 免费。fork 的 PR 不会获得 Secrets，因此自动回退 debug 签名。

## 3. 生成 release keystore（只需一次）

> **不要把 keystore 放进仓库。** 建议放在仓库外，例如
> `%USERPROFILE%\keys\qingka-upload.jks`。丢失 keystore 后无法覆盖更新已安装的
> release 版 App，详见第 10 节。

Windows PowerShell（使用项目自带 JDK 25）：

```powershell
New-Item -ItemType Directory -Force "$env:USERPROFILE\keys" | Out-Null
& "C:\dev-toolchain\jdk\bin\keytool.exe" -genkeypair -v `
  -keystore "$env:USERPROFILE\keys\qingka-upload.jks" `
  -keyalg RSA -keysize 2048 -validity 10000 `
  -alias qingka `
  -dname "CN=qingka, OU=dev, O=qingka, L=Beijing, ST=Beijing, C=CN"
```

执行时会提示：

1. **Enter keystore password / Re-enter new password**：设置 keystore 密码，建议
   16 位以上，存入密码管理器。
2. **Enter key password for <qingka>**：直接回车，表示与 keystore 密码相同。
   （Android 默认 PKCS12 keystore 要求两者一致，建议保持相同。）
3. 命令结束前输入 `y` 确认。

验证 keystore：

```powershell
& "C:\dev-toolchain\jdk\bin\keytool.exe" -list -v `
  -keystore "$env:USERPROFILE\keys\qingka-upload.jks" `
  -alias qingka
```

记住三个值：keystore 文件、密码、alias（示例为 `qingka`）。有效期 10000 天
（约 27 年）；侧载安装不受 Google Play 的密钥有效期规则限制。

## 4. 把 keystore 转成 base64

PowerShell（推荐，结果直接在剪贴板）：

```powershell
$path = "$env:USERPROFILE\keys\qingka-upload.jks"
$b64  = [Convert]::ToBase64String([IO.File]::ReadAllBytes($path))
$b64 | Set-Clipboard
$b64 | Set-Content -NoNewline "$env:USERPROFILE\keys\qingka-upload.jks.b64"
```

Git Bash / WSL / Linux：

```bash
base64 -w 0 qingka-upload.jks > qingka-upload.jks.b64
```

macOS：

```bash
base64 -i qingka-upload.jks | tr -d '\n' > qingka-upload.jks.b64
```

注意事项：

- 得到的是**一整行**长字符串；中间不要有换行（有换行也能解码，但没必要）。
- `.b64` 与 keystore 一样敏感，**不要提交到仓库**。根 `.gitignore` 已忽略
  `*.jks.b64` / `*.keystore.b64`，但仍建议放在仓库外。
- 粘贴到 GitHub Secrets 后，可以删除本地的临时 `.b64` 文件（保留 keystore 原件和
  密码备份即可）。

## 5. 添加 4 个 GitHub Secrets

路径：GitHub 仓库 → **Settings → Secrets and variables → Actions →
New repository secret**。

| Secret 名称 | 值 |
|---|---|
| `ANDROID_KEYSTORE_BASE64` | 第 4 节得到的整行 base64 |
| `ANDROID_KEYSTORE_PASSWORD` | keystore 密码 |
| `ANDROID_KEY_ALIAS` | 生成时的 alias，例如 `qingka` |
| `ANDROID_KEY_PASSWORD` | key 密码；如果生成时直接回车，则与 keystore 密码相同 |

说明：

- 名称必须完全一致（全大写、下划线）。
- 密码建议只用字母、数字和常见符号，避免反斜杠和换行（`key.properties` 是 Java
  Properties 格式，反斜杠需要转义）。
- 用 **repository secrets** 即可，workflow 没有使用 environment。
- 保存后 GitHub 不允许再次查看原值，只能更新；日志中会自动打码。
- base64、密码、alias 任一错误，workflow 会在 “Restore signing keystore from
  secrets” 步骤明确报错，不会静默产出错误签名的包。
- 只配置一部分 Secret 会直接失败；完全没配 `ANDROID_KEYSTORE_BASE64` 才会回退
  debug 签名。

## 6. 本地签名构建（可选）

本地没有 `android/key.properties` 时，release 构建继续使用 debug 签名，保证
`flutter run --release` / `flutter build apk --release` 可用。

要本地使用正式签名，在仓库外放好 keystore 后创建 `android/key.properties`
（已被 `.gitignore` 忽略）：

```properties
storeFile=C:/Users/<你的用户名>/keys/qingka-upload.jks
storePassword=你的keystore密码
keyAlias=qingka
keyPassword=你的key密码
```

- Windows 路径建议用正斜杠 `/`，避免 Properties 文件转义问题。
- `storeFile` 写相对路径时，相对于 `android/` 解析；例如
  `storeFile=upload-keystore.jks` 对应 `android/upload-keystore.jks`。
- 构建：`flutter build apk --release`。本地不加 `--build-number` 时，
  `versionCode` 仍取自 `pubspec.yaml` 的 `+1`。
- **永远不要提交** `key.properties`、`.jks`、`.keystore`、`.b64`。

## 7. 发布流程与手机安装

### 7.1 分支 / PR：artifact

1. 打开仓库 **Actions → Build APK → 对应运行**。
2. 页面底部 **Artifacts** 下载 `qingka-<ref>-<sha>-<run>`，解压后得到三个架构的 APK
   与 `SHA256SUMS.txt`。
3. PR 还会额外生成 `qingka-debug-pr<PR编号>-<run>`（debug 签名，保留 7 天），
   仅用于评审安装验证，不进入 Release。
4. release artifact 保留 14 天，且需要登录 GitHub；长期使用请走 Release。

### 7.2 main：latest 预发布

每次 push / 合并到 `main`，且已配置 release 签名 Secrets 时，workflow 会创建或更新：

```text
https://github.com/<owner>/<repo>/releases/tag/latest
```

- `latest` 是 **pre-release**，不会覆盖正式版本。
- 每次只保留最新三个架构的 APK，旧 APK 会被自动删除。
- `latest` 这个 Git tag 指向第一次创建 Release 时的 commit；之后 Release 的说明和
  APK 会更新，但 tag 本身不会移动。判断是否为最新构建，以 Release 说明中的
  commit / 构建时间 / run 链接为准。
- 如果发布过程中 `main` 又来了新推送，concurrency 会取消旧运行，`latest` Release
  可能短暂缺少最新 asset 或说明未更新；等新运行完成，或手动重跑旧运行即可恢复。
- 手机直接下载页面：上面的链接 → **Assets** → 按手机架构选择 APK。
- 直链格式：
  `https://github.com/<owner>/<repo>/releases/download/latest/<APK 文件名>`，
  文件名以 `-arm64-v8a.apk` / `-armeabi-v7a.apk` / `-x86_64.apk` 结尾。

### 7.3 v* tag：正式 Release

先更新并提交 `pubspec.yaml` 的版本（`versionName` 取自这里），再打 tag：

```bat
git tag v1.0.0
git push origin v1.0.0
```

推送 tag 后会自动构建；已配置 release 签名 Secrets 时会创建正式 Release：

```text
https://github.com/<owner>/<repo>/releases/tag/v1.0.0
```

建议 tag 与 `pubspec.yaml` 的版本保持一致（例如两者都是 `1.0.0`）。tag 只是
Release 名称；App 内显示的 `versionName` 始终来自 `pubspec.yaml`。

### 7.4 覆盖安装与 versionCode

- `versionCode` 以 `GITHUB_RUN_NUMBER` 为基数；`--split-per-abi` 下 Flutter 会按 ABI
  追加偏移（armeabi-v7a +1000、arm64-v8a +2000、x86_64 +4000）。run number 在同一
  workflow 内单调递增，因此同架构的新构建可以覆盖安装旧构建。
- 同一个 tag / 分支重复运行（re-run）会复用同一个 run number 和 versionCode，
  允许覆盖安装。
- **不要重命名或删除再新建 workflow 文件**：run number 会从 1 重新计数，可能出现
  versionCode 回退，Android 会拒绝降级安装。保持 `build-apk.yml` 文件名稳定。
- 不同分支共享同一个 workflow 的 run number 计数，但始终递增。

### 7.5 手机上在哪里下载、怎么装

**推荐：用 Release（无需登录、直接是 APK）**

1. 手机浏览器打开
   `https://github.com/<owner>/<repo>/releases/tag/latest`（或某个 `v*` Release）。
2. 展开 **Assets**，按手机架构点击下载：
   - `*-arm64-v8a.apk`：绝大多数现代手机；
   - `*-armeabi-v7a.apk`：较老的 32 位设备；
   - `*-x86_64.apk`：模拟器 / 少部分 x86 设备。
3. 下载完成后点通知或到“文件”里点击 APK。
4. 首次安装会提示“未知来源 / 安装未知应用”：
   - 原生 Android：设置 → 应用 → 特殊应用权限 → 安装未知应用 → 选择你用的浏览器 /
     文件管理器 → 允许。
   - 小米 / HyperOS：设置 → 应用设置 → 授权管理 → 安装未知应用。
   - 华为 / HarmonyOS：设置 → 安全 → 更多安全设置 → 外部来源应用下载。
   - OPPO / vivo：设置 → 安全 / 应用管理 → 安装未知应用，允许对应来源。
   - 若 Play Protect 提示风险：选择“仍要安装”。这是开源侧载 APK 的正常提示。
5. 如果系统提示“应用未安装”：
   - **签名不一致**（最常见）：之前装的是本地 debug 版，或未配置 Secrets 时不同 CI
     运行生成的 debug 版。先卸载旧 App 再安装。卸载会清空本地数据，请先在 App 内
     “设置 → 备份与恢复”导出 JSON。
   - 下载到的是 HTML / zip：确认文件名以 `.apk` 结尾；artifact 需要先解压。
   - versionCode 低于已安装版本：安装更新的构建，不要装旧 run。
   - 存储空间不足或安装包损坏：重新下载。

**备选：Actions artifact**

适合电脑下载 / 调试；手机上需要先下载 zip、解压、再安装，且必须登录 GitHub。

### 7.6 如何确认装的是最新一次构建

- 看文件名：`qingka-<ref>-<7位commit>-<run>-<abi>.apk`，中间 7 位是短 commit，
  倒数第二段是 run number。例如 `qingka-main-c197ca5-42-arm64-v8a.apk`。
- 对照 Release 说明：里面有 commit、构建时间（UTC+8 / UTC）、run 链接和 SHA-256。
- 对照 Actions：打开最近一次 `Build APK` 运行，run number 应与文件名一致。
- 命令行核对已安装的 versionCode：

  ```bat
  C:\dev-toolchain\sdk\platform-tools\adb.exe shell dumpsys package com.yousa.qingka | findstr versionCode
  ```

  `versionName` 在多次 CI 构建间可能都是 `1.0.0`，区分构建请看 `versionCode`
  （即 run number）或文件名 / Release 说明。
- Android “应用信息”页通常只显示 versionName，不能单独用来区分 CI 构建。

## 8. 邮件通知（GitHub 原生，不引入第三方）

GitHub 没有“每次成功构建都发邮件”的原生开关，但可以覆盖发布和失败提醒：

1. **Release 邮件**：仓库首页 → **Watch → Custom** → 勾选 **Releases**（可同时勾选
   **Actions**）。创建正式 Release 时会发邮件；`latest` 预发布是更新同一个 Release，
   不保证每次更新都发信。
2. **构建失败邮件**：个人 **Settings → Notifications → Actions**，选择
   “Send notifications for failed workflows only” 或全部。邮件地址使用账号主邮箱。
3. 如果使用 GitHub Mobile，也可以在 App 内收到 Actions / Release 通知。

不需要配置 SMTP、Webhook 或任何第三方服务。

## 9. 故障排查

| 现象 | 处理 |
|---|---|
| `dart format --set-exit-if-changed .` 失败 | 本地运行 `dart format .` 后提交格式化改动；CI 使用 Flutter 内置 Dart，版本与本地一致。 |
| `flutter analyze` / `flutter test --coverage` 失败 | 构建不会开始；按日志修复代码或测试。这一步是质量门禁。 |
| Gradle 下载依赖失败 | CI 已自动删除本机代理行；优先重跑。若持续失败，检查 runner 出网 / 依赖源。 |
| 找不到 `android-37.0` | workflow 已条件安装 `platforms;android-37.0`；若未来包名变化，更新 “Ensure Android SDK platform 37” 步骤。 |
| NDK 报错 | 当前项目没有需要编译的 native 代码，通常不需要 NDK。若未来插件要求，在 CI 中加 `sdkmanager "ndk;28.2.13676358"`（Flutter 3.47.9 的默认 NDK）。 |
| Gradle 内存不足 | `android/gradle.properties` 是 `-Xmx8G`；公开仓库 16 GB runner 通常够用。若 OOM，在 CI 的准备步骤里临时改为 `-Xmx4G`，不要改本地配置。 |
| keystore 校验失败 | 检查 base64 是否完整单行、密码、alias 是否匹配；重新生成 Secret。 |
| 发布 Release 403 | 检查第 2 节的 Workflow permissions；确认 release job 的 `contents: write` 未被组织策略覆盖。 |
| fork PR 是 debug 签名 | 预期行为：fork PR 拿不到 Secrets。main / 同仓库分支的构建会使用正式签名。 |
| main / tag 构建成功但没有 Release | 缺少或未通过签名 Secrets 校验；发布 job 只在 `signed == release` 时运行。配置 Secrets 后重跑。 |
| 找不到 artifact | release artifact 保留 14 天，PR debug artifact 保留 7 天；Release 中的 APK 不受此限制。 |
| 旧构建被取消 | concurrency 的预期行为：同一分支新推送会取消旧运行。 |
| 首次运行很慢 | Flutter SDK、pub、Gradle 缓存为空；后续运行会复用缓存。 |

## 10. 安全、备份与密钥丢失

### 10.1 已做的防护

- 根 `.gitignore` 已忽略：`*.jks`、`*.keystore`、`key.properties`、`*.pem`、
  `*.p12`、`.env*`，并额外忽略 `*.jks.b64` / `*.keystore.b64`。
- `android/.gitignore` 也忽略了 `key.properties`、`**/*.jks`、`**/*.keystore`。
- CI 只在格式检查、analyze / test 通过后读取 Secrets；构建结束（无论成败）都会删除
  `android/key.properties` 和 runner 临时 keystore。
- CI 不会把 `key.properties` / keystore 放进 artifact，也不会打印密钥内容。

可以随时自查：

```bash
git status --porcelain | grep -Ei '\.(jks|keystore|pem|p12|b64)$|key\.properties|(^|/)\.env'
git log --all --oneline -- '*.jks' '*.keystore' '*.pem' '*.p12' 'key.properties' '.env*' '*.b64'
git check-ignore -v android/key.properties android/upload-keystore.jks
```

本次配置时已检查：当前仓库没有已提交的 keystore / `key.properties` / 私钥。

### 10.2 如果密钥曾经被提交

- 只要推送到了公开仓库，就视为**已泄露**：不要只是删除文件或改写历史后继续用。
- 若还没有对外发布过 release 包：生成新 keystore，更新 Secrets 即可。
- 若已经发布过：换密钥后，已安装用户只能卸载重装（数据丢失）；请先在 App 内导出
  备份。不要擅自改写 Git 历史，先与团队确认。
- 轮换 Secrets：Settings → Secrets and variables → Actions → 对应 Secret → Update。

### 10.3 备份（非常重要）

请至少保留两份离线备份，并记录 alias 和两个密码：

- 密码管理器中的密码条目；
- 加密 U 盘 / 离线硬盘中的 `.jks` 文件；
- 不要只依赖 GitHub Secrets（它们不可导出、不可查看原值）。

**丢失 keystore 的后果**：Android 不允许签名不同的 APK 覆盖安装。你只能卸载旧版
再装新版，本地数据会被清空（除非已用 App 内备份导出）。如果未来上架 Google Play
并使用 Play App Signing，可以申请重置 upload key；但侧载更新仍受本地签名约束。

## 11. 验收清单

- [ ] Actions 中能看到 `Build APK` workflow，push / PR / 手动触发都能启动。
- [ ] 格式检查、analyze 或 test 失败时，Build 步骤不执行。
- [ ] PR 运行中，正式构建成功后会额外出现 `PR 调试 APK` job，并上传
      `qingka-debug-pr<编号>-<run>` artifact。
- [ ] 构建成功后，运行页面 Summary 显示三个架构 APK 的文件名、大小、SHA-256、commit、下载说明。
- [ ] artifact 名称形如 `qingka-<ref>-<sha>-<run>`，内含三个 APK 与 `SHA256SUMS.txt`，保留 14 天。
- [ ] 配置 Secrets 后，Summary 的“签名”显示 `release keystore`；未配置时显示 debug 警告。
- [ ] push 到 `main` 后，`latest` pre-release 出现/更新，Assets 中只有最新三个架构的 APK。
- [ ] push `v1.0.0` tag 后，出现正式 Release。
- [ ] 手机能从 Release 下载、允许未知来源并安装。
- [ ] 连续两次构建可以覆盖安装（versionCode 递增）。
- [ ] 同一分支连续 push 时，旧运行显示 Cancelled。

本地质量门禁（与 CI 相同）：

```bash
flutter pub get
dart format --set-exit-if-changed .
flutter analyze
flutter test --coverage
```
