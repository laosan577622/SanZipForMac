# SanZip

使用 SwiftUI 和 AppKit 构建的 macOS 压缩工具。开发者为[老三](http://www.577622.xyz)。

## 构建环境

使用 macOS 26 或更新版本，安装包含 Swift 6.2 及 macOS 26 SDK 或更高版本的 Xcode 或 Command Line Tools。可在工程目录运行 `swift Build.swift --engine`，单独准备当前处理器架构的 7-Zip 引擎。首次准备需要联网，下载包缓存在 `.build/vendor`，后续构建会重新核对 SHA-256。

## 第三方组件

SanZip 通过独立进程调用 [7-Zip 26.07](https://github.com/ip7z/7zip/releases/tag/26.07) 的 macOS 版 `7zz`，版权归 Igor Pavlov 及相关贡献者所有。7-Zip 主要使用 GNU LGPL 2.1 或更高版本，部分代码适用 BSD 许可和 unRAR 限制。请参阅随附发行包的 License.txt 和[对应源代码](https://github.com/ip7z/7zip/tree/26.07)。RAR 只用于读取和解压。
