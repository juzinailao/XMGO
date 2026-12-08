# XMGO

XMGO ios 第三方喜马拉雅免费听书 app，跳过广告过程，直接听说

XMGO 是一个基于 Flutter 的独立 iOS 音频客户端，沿用 XMPlus 的音频业务。应用提供内容发现、搜索、书架、收听历史、离线下载、多账号与听时管理。首页头像可以打开侧栏。界面支持浅色、深色和跟随系统，iOS 26 上支持原生 Liquid Glass，较早系统使用兼容材质。

## 构建

需要 macOS、Xcode 26（含 iOS SDK）、Flutter 3.47.9、Dart 3.13.7 和 CocoaPods 1.16.2。App 的最低系统版本为 iOS 15.0。

```sh
flutter pub get --enforce-lockfile
flutter analyze
flutter test
bash tool/build_ipa.sh
tool/audit_ipa.sh
```

构建生成 `dist/XMGO.ipa` 和对应的 SHA-256 文件。该设备版 IPA 无开发者签名，需使用你自己的签名方式安装。覆盖安装及资料保留取决于安装工具使用的应用标识、签名和授权配置。

## 许可证与资源

XMGO 源码按 GNU Affero General Public License v3.0 或之后版本发布。第三方内容保留各自的许可证与版权声明。[许可证](LICENSE) · [原始声明](NOTICE) · [第三方说明](licenses/XMGO-NOTICES.md)

界面字体采用 HarmonyOS Sans SC。应用内可在侧栏的「关于 → 开源许可证」查看字体和其他许可证。首页灯塔图为 XMGO 项目通过图像生成工具制作的美术资源。

## 维护

检查命令、提交钩子和验证流程见 [维护说明](MAINTAINING.md)。
