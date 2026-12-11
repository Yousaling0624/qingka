# 轻卡 QingKa

本地优先的 Android 减脂记录 App。Flutter + Riverpod + Drift，深色液态玻璃界面，中文单语言。

## v1 已实现

- 首页大号「今日热量缺口」：基础代谢 + 活动消耗 − 摄入；显示数据来源/缓存状态。
- 每日热量、蛋白质、脂肪、碳水、钠目标；支持按 BMR + 活动量自动计算。
- 手动记录：158 条自建中式食物种子库、中文/拼音搜索、分类、克数/家常份量、自定义食物。
- 拍照记录：相册/相机 → OpenAI 兼容视觉模型（默认 Qwen3-VL-Plus）→ 可编辑识别结果 → 记入餐次；无 Key 时走演示结果。
- 下一餐推荐：规则引擎，1 个主推荐 + 2 个替换，支持「换一换」和一键记入。
- 轻断食：16:8 / 18:6 / 14:10 / 20:4，进食窗口倒计时与进度。
- 趋势：14 天热量缺口柱状图、体重折线图与目标线。
- 健康数据：Health Connect 优先；演示模式兜底；首页标明来源与滞后。
- 设置：资料、目标、AI、健康数据、轻断食、备份与恢复、降低透明效果、清空数据。
- 备份：导出普通 JSON（不含 API Key），可从 JSON 恢复。
- 日界线 00:00；跨零点自动切换「今天」。

## 构建（Windows 工具链）

项目在 Windows 的 `C:\dev-toolchain\projects\qingka`，WSL 软链为 `/home/yousa/project/qingka`。不要在 WSL 里跑 Flutter 编译。

```bat
cd /d C:\dev-toolchain\projects\qingka
set ANDROID_HOME=C:\dev-toolchain\sdk
set ANDROID_SDK_ROOT=C:\dev-toolchain\sdk
set JAVA_HOME=C:\dev-toolchain\jdk
C:\dev-toolchain\flutter\bin\flutter.bat build apk --debug
```

`android/gradle.properties` 里配置了本机 FlClash 的 Gradle 代理（`127.0.0.1:7890`），因为 Windows Gradle daemon 不继承 WSL 的代理环境变量。关闭代理后构建前请删除这几行 `systemProp.*.proxy*`，或把端口改成当前代理端口。

`android/app/build.gradle.kts` 固定使用 `compileSdk = 37`：`health`、`permission_handler_android`、`flutter_local_notifications` 的当前版本都要求 SDK 37（本机需已安装 `platforms;android-37.0`）。

安装到模拟器：

```bat
C:\dev-toolchain\sdk\platform-tools\adb.exe -s emulator-5554 install -r build\app\outputs\flutter-apk\app-debug.apk
C:\dev-toolchain\sdk\platform-tools\adb.exe -s emulator-5554 shell am start -n com.yousa.qingka/.MainActivity
```

## 开发

```bat
C:\dev-toolchain\flutter\bin\flutter.bat analyze
C:\dev-toolchain\flutter\bin\flutter.bat test
C:\dev-toolchain\flutter\bin\flutter.bat run -d emulator-5554
```

Drift 代码生成（改了 `tables.dart` 后）：

```bat
C:\dev-toolchain\flutter\bin\flutter.bat pub run build_runner build --delete-conflicting-outputs
```

## 已知边界（v1）

- 华为运动健康不直接写 Health Connect。可行路径是 GT4 → Gadgetbridge → Health Connect；root hook 未随 App 实现。`MainActivity` 已改为 `FlutterFragmentActivity`，Health Connect 授权弹窗可用。
- 食谱导入 UI、条码扫描、提醒、5:2 断食、云同步放到 v1.1。
- 拍照识别是估算，结果需人工确认；没有 API Key 时只返回演示数据。
- 备份是未加密 JSON；换机后照片路径可能失效，营养记录不受影响。

## 数据

所有记录默认只在本机 SQLite。AI API Key 存在 Android 安全存储，不写入备份。
