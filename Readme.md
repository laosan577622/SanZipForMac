<div align="center">

<img src="docs/icon.png" width="144" alt="SanZip 应用图标">

# SanZip

**原生、轻巧、安全的 macOS 压缩工具**

使用 SwiftUI 与 Liquid Glass 构建，内置 7-Zip 引擎，无需安装其他依赖。

![版本](https://img.shields.io/badge/版本-1.0.1-1798FF) ![平台](https://img.shields.io/badge/macOS-26%2B-0665EC?logo=apple&logoColor=white) ![Swift](https://img.shields.io/badge/Swift-6.2%2B-F05138?logo=swift&logoColor=white) ![架构](https://img.shields.io/badge/架构-arm64%20%7C%20x86__64-41BADF) ![引擎](https://img.shields.io/badge/7--Zip-26.07-1762AD) [![许可证](https://img.shields.io/badge/许可证-GPL--3.0-2EA44F)](LICENSE)

[功能特性](#功能特性) · [安装](#安装) · [使用指南](#使用指南) · [安全设计](#安全设计) · [从源码构建](#从源码构建) · [常见问题](#常见问题) · [参与贡献](#参与贡献)

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/home-dark.png">
  <img src="docs/home-light.png" width="780" alt="SanZip 首页，可拖放文件或打开压缩包">
</picture>

</div>

---

SanZip 可以创建 7z、ZIP、TAR、TAR.GZ、TAR.BZ2 和 TAR.XZ，也可以浏览、校验和解压常见的压缩格式。所有操作都在本机完成，应用自身不含联网代码。

## 功能特性

- **拖放即用**：拖入文件开始压缩，拖入压缩包直接浏览。文件和文件夹可以混合添加。
- **先看后解**：逐级浏览目录，搜索任意层级的文件，只解压选中的项目并保留相对路径。
- **预览与拖出**：按空格键快速查看文件，或拖到访达直接解压。
- **压缩包编辑**：在当前目录添加项目、重命名或批量删除，保存前校验副本。
- **自动展开压缩的 TAR**：打开 `.tar.gz` 等文件时直接浏览内层目录，解压时一步取出所需文件。
- **AES-256 加密**：支持 7z 与 ZIP 加密，7z 可同时隐藏文件名并使用中文密码。
- **完整性校验**：检查压缩包是否损坏，也可计算文件哈希并比对预期值。
- **访达集成**：提供右键服务、“打开方式”和按格式设置的默认应用，可一键恢复原来的关联。
- **批量解压**：在访达中多选压缩包，依次解压到各自的同名文件夹。
- **重名保护**：创建和解压时重名自动编号，取消或失败时清理临时输出。
- **原生体验**：适配深色模式、键盘操作和系统“减少动态效果”设置。首页的拉链文件夹里还藏着六种小动画。

## 界面预览

| 新建压缩包 | 浏览压缩包 |
| :---: | :---: |
| <img src="docs/compose.png" alt="新建压缩包界面，可选择格式、压缩级别和密码"> | <img src="docs/browse.png" alt="压缩包浏览界面，可搜索、校验和解压"> |

## 格式支持

| 格式 | 创建 | 浏览与解压 | 加密 |
| --- | :---: | :---: | --- |
| 7z | 支持 | 支持 | AES-256，内容与文件名 |
| ZIP | 支持 | 支持 | AES-256，仅内容 |
| TAR | 支持（仅打包） | 支持 | 不适用 |
| RAR | — | 支持 | 可打开加密文件 |
| GZ、BZ2、XZ、ZST、LZMA、LZ | — | 支持 | 不适用 |
| TAR.GZ、TAR.BZ2、TAR.XZ | 支持 | 自动展开外层 | 不适用 |
| TAR.ZST、TAR.LZMA、TAR.LZ | — | 自动展开外层 | 不适用 |
| TGZ、TBZ、TBZ2、TXZ、TZST | — | 自动展开外层 | 不适用 |
| CAB、CPIO、XAR、WIM | — | 支持 | 不适用 |

ISO、JAR、APK、DEB、RPM 及 `.001` 分卷等文件也可以尝试打开，实际支持情况取决于 7-Zip 引擎。

创建 7z 和 ZIP 时，可选择仅存储、快速、标准、高压缩率或极限压缩五个级别。

## 安装

**系统要求**：macOS 26 或更高版本，Apple 芯片或 Intel 处理器。

Apple 芯片用户可在 [Releases](https://github.com/laosan577622/SanZipForMac/releases) 中下载 `SanZip-1.0.1-arm64.dmg`。双击打开镜像，把 `SanZip.app` 拖到镜像中的“应用程序”快捷方式，再推出镜像。Intel 用户请从源码构建。

```bash
git clone https://github.com/laosan577622/SanZipForMac.git
```

```bash
cd SanZipForMac && swift Build.swift
```

构建完成后，打开 `dist/` 下对应架构的 DMG，按上述方式安装。从“应用程序”启动一次 SanZip，系统随后会注册访达服务和文件关联。工具链要求见[从源码构建](#从源码构建)。

## 使用指南

### 压缩

1. 将文件或文件夹拖入首页，或按 <kbd>⌘</kbd> <kbd>N</kbd> 选择。
2. 选择格式和压缩级别，按需设置密码。
3. 点击“压缩…”并选择保存位置。该位置应在待压缩的文件夹之外。

ZIP 密码仅支持英文字母、数字、空格和半角符号。如需使用中文密码或隐藏文件名，请选择 7z。

**分卷压缩**支持 ZIP 和 7z。点“分卷…”选择预设或输入自定义大小。每卷以 `.001`、`.002` 等结尾，重名时整组编号。解压时把所有分卷放在同一个文件夹中，打开首卷 `.001`。

**Windows 兼容**默认开启。压缩时忽略 `.DS_Store`、`__MACOSX` 和 `._` 开头的项目，ZIP 文件名采用 UTF-8。打开旧版 ZIP 时尝试还原 GBK 中文文件名。如需保留这些项目，可在“设置 → 通用”中关闭此选项。

### 浏览与解压

1. 拖入一个压缩包，或按 <kbd>⌘</kbd> <kbd>O</kbd> 打开。
2. 双击文件夹逐级浏览，或用搜索框查找。
3. 选中需要的项目后解压，或按 <kbd>⌘</kbd> <kbd>E</kbd> 全部解压。

选中单个文件按空格键可用系统“快速查看”预览。只会临时解出选中的文件，关闭预览后自动清理。也可以将文件或文件夹从列表直接拖到访达或桌面。加密包首次拖出时，按提示解锁后再拖动。

**智能解压**默认开启。全部解压时，若包内只有一个顶层文件夹，就直接使用它。其他情况按压缩包名新建文件夹，重名自动编号。按需解压仍保留所选项目的相对路径。压缩包内另行存放的 ZIP、7z 等文件会保持原样。

### 编辑压缩包

在浏览页点工具栏的“编辑”，或右键单击列表中的项目。

- **添加文件或文件夹**会把所选内容放进当前浏览目录，遇到同名项目会停止。
- **重命名**可用回车键打开。一次选择一个文件或文件夹。
- **删除所选**可用 Delete 键打开。确认后会连同所选文件夹的内容一起删除。

每次修改都会先在同一磁盘上处理临时副本，校验内容和目录后再替换原文件。请预留足够的磁盘空间。若原文件在编辑期间发生变化，请重新打开。

支持 ZIP、7z、TAR、TAR.GZ、TAR.BZ2 和 TAR.XZ。加密 ZIP 和 7z 需输入原密码，编辑后仍保留加密。分卷包、混合加密包、含重复路径或需要转换旧中文编码的压缩包只支持读取。

### 文件哈希校验

按 <kbd>⌘</kbd> <kbd>⇧</kbd> <kbd>K</kbd> 选择本机文件，或在压缩包内右键单个文件，选择“校验文件哈希”。浏览页工具栏上的井号按钮会计算整个压缩包文件的哈希。分卷文件按单卷计算。

可复制 SHA-256、SHA-512、SHA-1 和 MD5，粘贴预期值后会自动比对。要检查归档结构和压缩数据，请使用“校验压缩包”。

### 在访达中使用

选中文件后，在右键菜单的“服务”中选择：

| 菜单项 | 作用 |
| --- | --- |
| 用 SanZip 压缩… | 将所选项目加入新建压缩包 |
| 用 SanZip 查看压缩包 | 浏览单个压缩包的内容 |
| 用 SanZip 解压到同名文件夹 | 在原位置解压，支持多选和智能解压 |

如需双击压缩包时使用 SanZip，请按 <kbd>⌘</kbd> <kbd>,</kbd> 打开设置，在“默认打开方式”中勾选格式并完成关联。双击后的行为可设为预览内容或直接解压。

### 键盘快捷键

| 快捷键 | 操作 |
| --- | --- |
| <kbd>⌘</kbd> <kbd>N</kbd> | 新建压缩包 |
| <kbd>⌘</kbd> <kbd>O</kbd> | 打开压缩包 |
| <kbd>⇧</kbd> <kbd>⌘</kbd> <kbd>O</kbd> | 向当前列表添加文件 |
| <kbd>⌘</kbd> <kbd>E</kbd> | 全部解压 |
| <kbd>⌘</kbd> <kbd>T</kbd> | 校验压缩包 |
| 空格键 | 快速预览所选文件 |
| 回车键 | 重命名所选文件或文件夹 |
| Delete | 确认是否从压缩包删除所选项目 |
| <kbd>⌘</kbd> <kbd>⇧</kbd> <kbd>K</kbd> | 校验本地文件哈希 |
| <kbd>⌘</kbd> <kbd>F</kbd> | 搜索压缩包 |
| <kbd>⌘</kbd> <kbd>↑</kbd> | 返回上一级目录 |
| <kbd>⌘</kbd> <kbd>[</kbd> | 返回上一页 |
| <kbd>⇧</kbd> <kbd>⌘</kbd> <kbd>H</kbd> | 在首页打开最近任务 |
| <kbd>⌘</kbd> <kbd>,</kbd> | 打开设置 |
| <kbd>Esc</kbd> | 取消当前任务 |

## 安全设计

压缩包可能来自不可信的来源，SanZip 在处理过程中设置了多层防护：

| 防护 | 说明 |
| --- | --- |
| 进程隔离 | 7-Zip 在独立子进程中运行，由 macOS 沙盒配置禁止联网，写入范围限于本次任务的临时目录 |
| 路径检查 | 拒绝绝对路径、包含 `..` 的越界路径和层级过深的目录 |
| 链接检查 | 遇到指向目标文件夹之外的符号链接、硬链接或特殊文件时停止解压 |
| 原子写入 | 创建和解压时不覆盖已有文件，编辑时仅在副本校验通过后替换原包 |
| 隔离标记 | 将下载文件的隔离信息传递给解压出的文件，保留 Gatekeeper 检查 |
| 密码处理 | 密码通过标准输入传给引擎，不出现在命令行参数和任务记录中 |
| 供应链校验 | 构建时使用固定版本的官方 7-Zip，并核对 SHA-256 |

**隐私**：最近任务仅保存在本机，最多 30 条，可随时清空或关闭。

## 从源码构建

### 环境要求

- macOS 26 或更高版本
- 包含 Swift 6.2 和 macOS 26 SDK（或更高版本）的 Xcode 或 Command Line Tools
- 首次构建需要联网，以下载 7-Zip 引擎

### 构建命令

| 命令 | 用途 |
| --- | --- |
| `swift Build.swift` | 构建、签名并校验发布版，生成 `dist/SanZip-<版本>-<架构>.dmg` |
| `swift Build.swift --debug` | 构建调试版应用 `dist/SanZip.app` |
| `swift Build.swift --engine` | 仅准备 7-Zip 引擎 |
| `swift Build.swift --icon` | 准备引擎并生成应用图标 |

脚本按当前处理器架构构建，不生成通用二进制。引擎下载包缓存在 `.build/vendor`，每次构建都会重新校验。

> [!NOTE]
> 本地构建和 GitHub Releases 中的应用均使用 ad hoc 签名，未经 Developer ID 签名和 Apple 公证。

### 自动发布

向任意分支推送时，[GitHub Actions](.github/workflows/macos-release.yml) 会逐条检查本次推送的提交信息。例如 `v1.0.0 -build` 和 `v1.0.0-build` 都会以 `v1.0.0` 为标签，构建对应提交并发布 Release。自动发布仅上传 Apple 芯片版 DMG（`arm64`）。形如 `v1.0.1` 或 `1.0.1` 的标签会同步到镜像文件名与应用版本号，其他标签沿用 `Resources/Info.plist` 中的版本号。

标签取自完整提交信息，移除 `-build` 后去掉首尾空白。请使用未占用的合法 Git 标签。若剩余内容为空、含空格或换行等非法字符，工作流会警告并跳过该提交。

### 项目结构

```text
SanZipForMac
├── Build.swift            构建、打包与签名脚本
├── LICENSE                GPL-3.0 许可证
├── Package.swift          Swift Package 配置
├── Resources/             Info.plist、访达服务与文件类型声明
├── Sources
│   ├── SanZip/            SwiftUI 界面、任务状态与文件关联
│   ├── SanZipCore/        压缩引擎封装、目录索引与安全检查
│   └── SystemArchive/     系统 libarchive 的模块声明
├── Tools/                 应用图标生成工具
└── docs/                  文档图片
```

### 架构

```mermaid
flowchart LR
    Finder[访达服务与文件关联] --> App
    App[SanZip 界面与任务状态] --> Core[SanZipCore]
    Core -->|沙盒子进程| Engine[7-Zip 26.07]
    Core -->|LZIP 解码| Lib[系统 libarchive]
    Engine --> Stage[独立临时目录]
    Lib --> Stage
    Stage -->|检查后移动| Output[目标位置]
```

`SanZipCore` 不依赖界面层。7-Zip 无法识别 LZIP 封装，因此该格式由系统自带的 libarchive 解码。

## 常见问题

<details>
<summary><b>右键菜单中没有 SanZip</b></summary>

请确认 SanZip 已放入“应用程序”文件夹并至少启动过一次。如果仍未出现，请在“系统设置 → 键盘 → 键盘快捷键 → 服务”中检查对应项目是否启用。

</details>

<details>
<summary><b>系统提示无法验证开发者</b></summary>

本地构建的应用没有经过 Apple 公证，拷贝到其他 Mac 后可能会被拦截。确认来源可信后，可在“系统设置 → 隐私与安全性”中选择仍要打开。

</details>

<details>
<summary><b>打开 .tar.gz 需要多少临时空间？</b></summary>

浏览、校验或解压时，SanZip 会将外层展开到系统临时目录，需要容纳完整的 TAR 文件。操作完成、失败或取消后会自动清理。最终解压的文件还需占用目标磁盘空间。

</details>

<details>
<summary><b>为什么不能创建 RAR</b></summary>

RAR 压缩算法受专有许可限制，7-Zip 引擎只提供读取和解压功能。

</details>

<details>
<summary><b>如何恢复原来的默认应用</b></summary>

打开“设置 → 默认打开方式”，点击对应格式旁的“恢复”。原应用需要仍在关联时的位置。

</details>

## 已知限制

- 界面目前仅提供简体中文。
- 目录信息超过 64 MiB 的压缩包无法预览。
- 包含硬链接或特殊文件的压缩包会被拒绝解压。

## 参与贡献

欢迎通过 [Issues](https://github.com/laosan577622/SanZipForMac/issues) 反馈问题和提出建议，也欢迎提交 Pull Request。

**反馈问题时**，请附上 macOS 版本、处理器架构、压缩包格式、复现步骤和完整的错误提示。请勿上传包含隐私内容的压缩包或密码。

**提交代码时**：

1. 从 `main` 创建分支，每个提交只包含一项独立改动。
2. 运行 `swift Build.swift`，确认构建和签名校验通过。
3. 项目暂无自动化测试，请手动验证受影响的压缩、浏览、校验和解压流程。
4. 在 Pull Request 中说明改动原因和验证方式，界面改动请附上截图。

## 许可与致谢

Copyright © 2026 [老三](http://www.577622.xyz)

SanZip 的源代码采用 [GNU 通用公共许可证第 3 版（GPL-3.0）](LICENSE)。你可以自由使用、修改和分发；分发原版或修改版时，需以相同许可证提供对应的源代码。本软件不提供任何担保。

内置的 7-Zip 引擎是独立程序，不在此范围内，适用其自身的许可条款。

SanZip 通过独立进程调用 [7-Zip 26.07](https://github.com/ip7z/7zip/releases/tag/26.07)，版权归 Igor Pavlov 及相关贡献者所有。7-Zip 主要采用 GNU LGPL 2.1 或更高版本，部分代码适用 BSD 许可和 unRAR 限制。对应源代码见 [ip7z/7zip](https://github.com/ip7z/7zip/tree/26.07)。

两份许可的完整条款均随应用附带，可在“设置 → 通用 → 关于”中查看。

---

<div align="center">

由[老三](http://www.577622.xyz)开发与维护

</div>
