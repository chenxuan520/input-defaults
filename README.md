# InputFlow · 语流

原生 macOS 菜单栏工具：按应用切换默认输入法，按快捷键语音输入。

- 全局默认 + 每个应用覆盖；也可选择保持当前。
- 在应用切换时执行，输入法已经匹配就跳过。
- 当前应用内的手动切换保留，下次切回再应用默认。
- 菜单栏错位双键帽图标 → 设置；配置自动保存到 `~/Library/Application Support/Input Defaults/config.json`。
- 使用系统公开的 NSWorkspace / Text Input Source API，无第三方依赖。
- 原生语音输入：全局快捷键按一次录音、再按一次停止，识别完成后粘贴文字，不自动发送。

## 语音输入

默认快捷键是 **⌥Space**，在“设置 → 语音输入”中点击快捷键按钮后可重新录入。普通按键需带 ⌘ / ⌥ / ⌃，也支持 F1–F20；F5 可能与系统听写冲突，需要先在系统设置里调整。转写期间再按快捷键会取消。

录音成功启动时响一声轻提示音；停止或取消录音使用 macOS 听写结束音 `dt-confirm.caf`，系统缺少该资源时使用 `Pop`。提示音跟随系统音量与静音设置。

在“语音输入”设置页选择服务并填写自己的凭证，点击“保存识别配置”：

- **火山语音 ASR**：App ID、Access Token、Resource ID（默认 `volc.seedasr.sauc.duration`）。边录边发送音频、分段填入稳定文字，停止时补齐最后一句，不重复已有文字。这不是方舟 Ark API Key。
- **小米 MiMo**：API Key、模型（默认 `mimo-v2.5-asr`），停止录音后上传 WAV 识别。

两种服务的配置分别保留，可切换后保存生效。凭证只保存在本机 `~/Library/Application Support/Input Defaults/voice-services.json`（仅当前用户可读写），不包含在源码或安装包中。不依赖 OpenCode、Node 或 SoX；“导入已有配置…”可一次性导入旧 voice2text JSON，保存后不再读取原文件。

语音功能默认关闭。先点击“授权权限…”，取得麦克风和辅助功能两项权限，并填写、保存识别配置，再打开“启用语音输入”。缺少任一权限或必要配置时开关和录音入口不可用；发现权限被撤销时会停止当前操作并关闭语音功能，补齐后可重新启用。火山实时发送音频且不保存录音文件；小米停止后上传，识别或取消后删除临时音频。空闲时不录音，默认最长录音180秒。

自动粘贴适用于支持 ⌘V 的普通输入框，文字会留在系统剪贴板。支持标准 macOS 文本控件（精确追踪原输入框焦点），并对微信 4.x、Electron / Web 富文本、自绘界面和 GPU 终端等不暴露标准辅助功能输入框的应用自动降级为前台应用级追踪（保持不切应用即可直接上屏）。录音和转写期间切换应用或输入目标时，结果保留在内存中，可从菜单“复制上次识别结果”手动粘贴；密码框不会自动填入。原输入法规则与语音输入可分别启停。

0.2.5移除了0.2.4的全文/光标相等校验及永久阻塞。连续粘贴和手动复制共用串行通道：发布剪贴板后等50毫秒，发送完整⌘V按下/松开序列，再保留剪贴板350毫秒给目标处理；取消也会让已发按键走完保留期。状态显示“已发送”，不把投递当成系统完成回执；原目标变化后不再发送。

流式输入取消时保留已经填入的文字。若最终识别修订了已填入的稳定前缀，不覆盖输入框中的内容，菜单中保留完整识别结果供复制。

## 下载与安装

从 [Releases](https://github.com/chenxuan520/input-defaults/releases) 下载最新版 `InputFlow-<version>-arm64.zip`（如 `InputFlow-0.2.7-arm64.zip`），解压得到 `InputFlow.app` 后拖入 `/Applications/`。

1. **首次放行**：当前编译包面向 Apple Silicon（macOS 13+），使用 ad-hoc 签名，尚未进行 Apple 公证。首次打开若被系统拦截，可在“系统设置 → 隐私与安全性”中点击“仍要打开”，或在终端执行：
   ```bash
   xattr -cr /Applications/InputFlow.app
   ```
2. **启用语音输入**：点击菜单栏错位双键帽图标 → **设置 → 语音输入**，先点“授权权限…”授予麦克风与辅助功能权限，再选择火山语音 ASR 或小米 MiMo 填入凭证并保存，最后开启“启用语音输入”。自动切换输入法本身无需辅助功能或屏幕录制权限。
3. **从旧版升级**：0.2.0 起应用名改为 InputFlow；Bundle ID 和 `Input Defaults/config.json` 配置路径保持兼容。升级时先退出旧版、移除旧应用包，再安装新的 `InputFlow.app`，避免重复入口。

0.2.6 在 0.2.5（移除 0.2.4 全文确认阻塞、通过真实麦克风→火山 ASR→TextEdit 三段逐段填入、停止补尾、无重复回车、提示音回录及取消重录验证）的基础上，将结束提示音对齐 macOS 听写。iTerm 脚本测试曾被启动确认框阻塞，未取得完整脚本通过证据。

## 构建与启动

需要 Apple Silicon Mac、macOS 13+ 和 Xcode Command Line Tools。应用图标由 `scripts/GenerateIcon.swift` 生成，菜单栏图标由 `scripts/GenerateMenuIcon.swift` 生成。

默认 `bash build.sh` 构建release，语音诊断日志关闭。`BUILD_CONFIGURATION=debug bash build.sh` 构建debug，显示名InputFlow Debug。产物 `Info.plist/InputFlowBuildFlavor` 和 `--diagnose-permissions` 的 `buildFlavor`、`voiceDebugLogging` 可核对；同一固定签名/Bundle ID，不增加第二个正式安装入口。

仅debug开启录音生命周期、PCM块计数/峰值、ASR结果字数、焦点及粘贴阶段日志；不记录语音正文或凭证。查询：

```bash
log show --last 10m --style compact --predicate 'subsystem == "local.input-defaults" AND category != "switch"'
```

```bash
bash build.sh
open 'build/artifacts.noindex/InputFlow.app' --args --settings
```

持续本机开发应使用固定代码签名身份：`SIGNING_IDENTITY='证书名称' bash build.sh`。未指定时优先使用钥匙串中的 `InputFlow Local` 身份，否则退回ad-hoc并打印警告。ad-hoc签名的身份随构建变化，不能保证旧的麦克风/辅助功能授权继续生效；从旧签名切换到固定签名后，需要为新身份重新授权一次。请勿在仍运行时覆盖应用包。

构建产物放在 `build/artifacts.noindex/`，避免被 Spotlight 收录为另一个应用。正式安装后注销并删除松散构建副本，只保留ZIP；升级回滚备份同样只存ZIP，不在源码目录留下另一份 `.app`。

语音设置页打开时会持续刷新权限状态；可使用实际应用的 `--diagnose-permissions` 参数读取系统返回值（不申请权限、不输出凭证）。如果系统开关已开启但诊断仍未授权，先核对是否刚升级了签名；在系统设置中移除旧条目后重新添加 `/Applications/InputFlow.app`，不能仅凭开关外观判定权限已生效。

若旧辅助功能记录仍拒绝固定签名版，可执行 `tccutil reset Accessibility local.input-defaults`，只移除此应用的旧辅助功能授权，再从语音设置中重新授权。首次启动可传 `--request-permissions` 直接进入同一授权流程。重置不会自动授予权限，也不会更改麦克风或其他应用的权限。

使用时保持 Input Source Pro 已退出，避免两套规则同时切换。

## 验证

```bash
xcrun swiftc Sources/VoiceSettings.swift Sources/Rules.swift Tests/RulesTests.swift -o build/rules-tests
build/rules-tests
xcrun swiftc Sources/VoiceDiagnostics.swift Sources/VoiceSettings.swift Sources/Rules.swift Sources/VolcengineASR.swift Sources/PasteboardDelivery.swift Sources/TextInsertion.swift Tests/VoiceTests.swift -o build/voice-tests
build/voice-tests
xcrun swiftc Sources/InputSources.swift Tests/InputProbe.swift -o build/input-probe
build/input-probe list
```

新增多段真实服务测试支持 `build/live-asr-probe --current <第一段.caf> <第二段.caf> <第三段.caf>`，从本机独立识别配置读取凭证，每段在停止前都必须推进。`INPUTFLOW_PROBE_PAUSE_SECONDS=35` 可测试段间长停顿。

无需窗口或麦克风的连续粘贴事务回归：

```bash
xcrun swiftc -swift-version 5 Sources/VoiceDiagnostics.swift Sources/PasteboardDelivery.swift Tests/PasteboardDeliveryTests.swift -o build/pasteboard-delivery-tests
build/pasteboard-delivery-tests
```

该测试用独立命名剪贴板和原生 `NSTextView` 检查延迟消费、突发串行、取消保留期、普通复制及后续录音恢复，不改系统通用剪贴板。跨进程目标兼容性仍由真实输入窗口回归覆盖。

`python3 Tests/run-voice-streaming.py paste|voice|sounds` 使用固定签名的临时 `.noindex` 应用调用生产类。`paste` 和 `voice` 会打开测试用TextEdit文档，需要独占前台测试时间；前台变化后测试停止，不再抢回或恢复焦点。`voice` 会用扬声器播放固定测试语音并开启麦克风；`sounds` 会声学回录两种提示音。所有模式沿用已有权限和凭证，临时应用结束后注销清理，不替换正式应用。

运行状态和切换错误显示在菜单/设置窗口。诊断日志的 subsystem 是 `local.input-defaults`。

从源码目录读取正式安装包的实际权限值（不重启主进程、不申请权限、不录音）：

```bash
open -n -W --stdout "$PWD/build/permission-current.json" --stderr "$PWD/build/permission-current.stderr" '/Applications/InputFlow.app' --args --diagnose-permissions
cat build/permission-current.json
```

`microphone`、`accessibility` 和 `configurationReady` 应全部为 `true`。排障与本机验证明细保存在仓库中的 `PLAN.md`。

本项目独立实现。macOS 光标服务的内存异常仍需持续运行验证；短时通过不代表系统泄漏已经修复。
