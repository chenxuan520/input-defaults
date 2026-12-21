# Input Defaults

原生 macOS 菜单栏工具：按应用自动切换到可配置的默认输入法。

- 全局默认 + 每个应用覆盖；也可选择保持当前。
- 在应用切换时执行，输入法已经匹配就跳过。
- 当前应用内的手动切换保留，下次切回再应用默认。
- 菜单栏错位双键帽图标 → 设置；配置自动保存到 `~/Library/Application Support/Input Defaults/config.json`。
- 使用系统公开的 NSWorkspace / Text Input Source API，无第三方依赖。

## 下载

从 [Releases](https://github.com/chenxuan520/input-defaults/releases) 下载 `Input-Defaults-0.1.3-arm64.zip`，解压后将 `Input Defaults.app` 放入“应用程序”并打开。

当前编译包面向 Apple Silicon，使用本地 ad-hoc 签名，尚未进行 Apple 公证。系统若拦截打开，可在“系统设置 → 隐私与安全性”中允许此应用。自动切换本身无需辅助功能或屏幕录制权限。

## 构建与启动

需要 Apple Silicon Mac、macOS 13+ 和 Xcode Command Line Tools。应用图标由 `scripts/GenerateIcon.swift` 生成，菜单栏图标由 `scripts/GenerateMenuIcon.swift` 生成。

```bash
bash build.sh
open 'build/Input Defaults.app' --args --settings
```

使用时保持 Input Source Pro 已退出，避免两套规则同时切换。

## 验证

```bash
xcrun swiftc Sources/Rules.swift Tests/RulesTests.swift -o build/rules-tests
build/rules-tests
xcrun swiftc Sources/InputSources.swift Tests/InputProbe.swift -o build/input-probe
build/input-probe list
```

运行状态和切换错误显示在菜单/设置窗口。诊断日志的 subsystem 是 `local.input-defaults`。

本项目独立实现。macOS 光标服务的内存异常仍需持续运行验证；短时通过不代表系统泄漏已经修复。
