<div align="center">

<img src="docs/images/icon.png" width="112" alt="DavDrop 图标">

# DavDrop

**给前端用的 macOS WebDAV 发布工具**

把构建产物拖进窗口就能上传；开启安全替换，全部传完才更新线上文件。

[![下载](https://img.shields.io/github/v/release/ilog3352/DavDrop?label=%E4%B8%8B%E8%BD%BD&color=0a7aff)](https://github.com/ilog3352/DavDrop/releases/latest)
![macOS 14+](https://img.shields.io/badge/macOS-14%2B-555)
![Apple Silicon](https://img.shields.io/badge/Apple%20Silicon-arm64-555)
[![MIT](https://img.shields.io/badge/license-MIT-555)](./LICENSE)

简体中文 · [English](./README.en.md)

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/main-dark.png">
  <img src="docs/images/main-light.png" width="800" alt="DavDrop 正在把 dist 上传到正式环境">
</picture>

</div>

## 为什么用它

- **不怕传一半**：开启「安全替换」后，文件先传到服务器的临时目录，全部成功才替换正式文件；替换出错会自动恢复原文件。
- **不怕传错环境**：每个连接可以标记测试、预发或正式，正式环境在标题旁显示醒目的红色标签，删除确认框里也会写明。
- **页面不会先于资源更新**：`index.html` 总是排在最后上传。
- **轻**：用 Swift、SwiftUI 和 AppKit 编写，没有第三方依赖，安装包约 2 MB。

## 拖进来，就上传

<img src="docs/images/upload.gif" width="720" alt="把 dist 文件夹拖入窗口并完成上传">

- 从访达拖入文件或文件夹，也可以 `⌘V` 粘贴；拖动时会提示将上传到哪个目录。
- 默认 8 个文件同时上传，可调为 2、4、8 或 12 个；网络出错会自动重试。
- 实时显示进度和网速，可以随时取消；失败的文件能看到原因，并一键重试。
- 自动跳过 `.DS_Store`、`.git` 等文件，忽略规则可以自己改。

## 书签

<img src="docs/images/bookmarks.png" width="720" alt="带环境标签的书签列表">

- 粘贴一个网址，按回车就能连接；也可以存为书签，拖动排序。
- 按住 `⌘` 或 `⇧` 可以多选，批量复制地址或删除，删除后可以按 `⌘Z` 撤销。
- 密码保存在 macOS 钥匙串里。
- `⌘N` 打开多个窗口，同时连接不同的服务器。

## 像访达一样管理远程文件

- 文件夹在列表里直接展开，拖文件悬停片刻也会自动展开。
- 在列表里拖动即可移动文件，按住 `⌥` 则是复制；按 `Return` 直接改名。
- 支持新建文件夹、下载、删除、筛选，以及按名称、大小、日期排序。
- 跟随系统切换浅色和深色外观。

## 安装

1. 在 [Releases](https://github.com/ilog3352/DavDrop/releases/latest) 下载最新的 zip，解压后把 `DavDrop.app` 拖进「应用程序」。
2. 第一次打开时，macOS 可能会提示无法验证开发者，因为应用还没有经过 Apple 公证。打开「系统设置 › 隐私与安全性」，在页面下方点「仍要打开」；或者在终端运行：

   ```bash
   xattr -dr com.apple.quarantine /Applications/DavDrop.app
   ```

需要 macOS 14 或更高版本，以及 Apple 芯片的 Mac。

## 快捷键

| 快捷键 | 功能 |
| --- | --- |
| `⌘O` | 打开连接 |
| `⌘N` | 新建窗口 |
| `⌘B` | 在书签和远程目录之间切换 |
| `⇧⌘B` | 把当前连接存为书签 |
| `⌘U` | 选择文件或文件夹上传 |
| `⌘V` / `⇧⌘V` | 上传在访达中复制的文件 |
| `⇧⌘D` | 下载选中项 |
| `⇧⌘N` | 新建文件夹 |
| `⌘R` | 刷新 |
| `⌘↑` / `⌘↓` | 返回上一级 / 进入选中的文件夹 |
| `→` / `←` | 展开 / 折叠文件夹 |
| `⌥⌘E` | 折叠全部文件夹 |
| `Return` | 书签页：连接；文件列表：改名 |
| `⌘⌫` | 删除选中项 |
| `⌘F` | 搜索书签 / 筛选文件 |
| `⌘,` | 设置 |

## 从源码构建

需要安装 Xcode（Swift 6）。

```bash
git clone https://github.com/ilog3352/DavDrop.git
cd DavDrop
bash scripts/build-app.sh
```

构建完成后，应用在 `dist/DavDrop.app`。

没有现成的服务器也可以试用。下面的命令会启动一个只有本机能访问的测试服务，然后在 DavDrop 里连接 `http://127.0.0.1:8090/`：

```bash
python3 scripts/test-webdav.py
```

## 反馈

遇到问题或有想法，欢迎[提 Issue](https://github.com/ilog3352/DavDrop/issues)。如果它帮到了你，点个 Star 能让更多人看到它。

## 许可

[MIT](./LICENSE)
