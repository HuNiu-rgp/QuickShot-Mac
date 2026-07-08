# 快截 QuickShot

快截是一个 macOS 菜单栏截图和标注工具，支持全局快捷键截图、区域截图、图片标注、马赛克打码、文字标注、复制到剪贴板和保存到本地。

## 功能

- `Control + Option + Command + S`：全屏截图
- `Control + Option + Command + A`：区域截图
- `Control + Option + Command + R`：全屏录屏
- `Control + Option + Command + E`：区域录屏
- `Control + Option + Command + X`：停止录屏
- 可以在菜单栏里打开“设置快捷键”自定义组合键
- 截图后自动打开编辑窗口
- 录屏会先打开控制条，支持开启、暂停/继续、结束
- 录屏文件默认保存到桌面，文件名格式为 `QuickShot_Record_yyyy-MM-dd_HH-mm-ss.mov`
- 标注工具：矩形、圆形、箭头、画笔、马赛克打码、文字、撤销、完成、保存、另存为
- 支持缩放查看：工具栏放大、缩小、100%，快捷键 `Command + +`、`Command + -`、`Command + 0`
- 已添加的文字可以点击拖拽移动，也可以选中后调整字号
- `Command + Z`：撤销最后一步标注
- 点击“完成”会把标注后的图片复制到剪贴板，并删除这次截图文件
- 关闭标注窗口快捷键：`Esc` 或 `Command + W`
- 没有点击“保存”或“另存为”就关闭窗口时，会自动删除这次截图文件
- 截图默认保存到桌面
- Bundle ID：`bob.quickshop.pro`

## 环境要求

- macOS 13 Ventura 或更高版本
- Xcode 或 Xcode Command Line Tools
- Swift 编译器、`xcrun`、`codesign`、`hdiutil`
- 如果要发给别人安装，需要 Apple Developer Program 账号
- 如果要通过 Gatekeeper，需要 `Developer ID Application` 证书和 Apple 公证

安装命令行工具：

```sh
xcode-select --install
```

检查构建工具：

```sh
swift --version
xcrun --version
codesign --version
```

检查本机可用签名证书：

```sh
security find-identity -v -p codesigning
```

默认使用 ad-hoc 签名，适合本机开发测试：

```text
CODE_SIGN_IDENTITY=-
```

## 构建

生成 `.app`：

```sh
make app
```

生成位置：

```text
build/QuickShot.app
```

本地运行：

```sh
make run
```

清理构建产物：

```sh
make clean
```

## 签名

使用默认 ad-hoc 签名：

```sh
make sign
```

发给别人安装时，临时指定自己的 Developer ID 证书：

```sh
make sign CODE_SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)"
```

验证签名：

```sh
codesign --verify --deep --strict --verbose=2 build/QuickShot.app
codesign -dv --verbose=4 build/QuickShot.app
```

## 本地安装测试

安装到固定路径 `/Applications/QuickShot.app` 并启动：

```sh
make install-local
```

建议测试时一直从 `/Applications/QuickShot.app` 启动。macOS 的录屏权限和 Bundle ID、应用路径、签名有关，固定路径会更稳定。

如果权限状态异常，可以重置后重新授权：

```sh
tccutil reset ScreenCapture bob.quickshop.pro
```

然后重新打开 `/Applications/QuickShot.app`，第一次截图时在系统设置里允许“录屏与系统录音”权限。

## 打包

生成 zip：

```sh
make package
```

输出文件：

```text
dist/QuickShot-mac-test.zip
```

生成 DMG 安装包：

```sh
make dmg
```

输出文件：

```text
dist/QuickShot.dmg
```

开发测试时可以直接运行：

```sh
make dmg
```

发给别人安装时，建议指定 Developer ID 证书：

```sh
make dmg CODE_SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)"
```

`make dmg` 会自动完成构建、签名、复制 `QuickShot.app`、添加 `/Applications` 快捷方式，并生成 `dist/QuickShot.dmg`。

## 公证

只签名但没有公证时，Gatekeeper 可能会显示：

```text
source=Unnotarized Developer ID
```

发给其他人安装前，建议对 DMG 做 Apple 公证。

保存公证账号：

```sh
xcrun notarytool store-credentials "quickshot-notary" \
  --apple-id "your-apple-id@example.com" \
  --team-id "TEAMID" \
  --password "app-specific-password"
```

提交公证：

```sh
xcrun notarytool submit dist/QuickShot.dmg \
  --keychain-profile "quickshot-notary" \
  --wait
```

把公证票据 stapler 到 DMG：

```sh
xcrun stapler staple dist/QuickShot.dmg
```

验证 Gatekeeper：

```sh
spctl --assess --type open --verbose=2 dist/QuickShot.dmg
```

## 常用发布流程

```sh
make clean
make dmg CODE_SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)"
xcrun notarytool submit dist/QuickShot.dmg --keychain-profile "quickshot-notary" --wait
xcrun stapler staple dist/QuickShot.dmg
spctl --assess --type open --verbose=2 dist/QuickShot.dmg
```

完成后，把下面这个文件发给别人安装：

```text
dist/QuickShot.dmg
```
