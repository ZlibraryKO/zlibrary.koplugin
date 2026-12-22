# [KOReader Z-library 插件](https://github.com/ZlibraryKO/zlibrary.koplugin)

简体中文 | [English](./README.md)

**免责声明：** 本插件是独立的开源客户端，与 Z-library 和 KOReader 均无关联。它不托管也不包含任何图书。你有责任确保自己有权下载所下载的内容。

**非官方 API：** 本插件使用 Z-library 的应用 API，Z-library 并未为其他应用提供该 API 的文档或支持。Z-library 可能随时更改或关闭其中的部分接口。届时用到这些接口的功能会无法使用，直到 Z-library 恢复为止，插件并不总能绕开这种情况。

适用于 KOReader 的 Z-library 客户端。使用时需要你自己的 Z-library 账户。

如果你觉得这个插件有用，请考虑支持其开发。你的捐赠将有助于项目的持续运作，并推动新功能和改进的实现。

<a href="https://ko-fi.com/zlibraryko" target="_blank"><img src="https://storage.ko-fi.com/cdn/kofi3.png?v=6" alt="Support me on Ko-fi" height="41"></a>
&nbsp;
<a href="https://buymeacoffee.com/zlibraryko" target="_blank"><img src="https://cdn.buymeacoffee.com/buttons/default-orange.png" alt="Buy Me A Coffee" height="41" width="174"></a>

## 演示

<div align="center">
  <img src="assets/search_and_download_zh.gif" width="400">
</div>

## 功能特色

*   在 Z-library 中搜索图书或学术文章。
*   按语言和文件扩展名过滤搜索结果。
*   浏览最受欢迎和推荐的图书。
*   将内容直接下载到设备上。
*   可选：按分类和作者文件夹整理下载的图书。

## 前提条件

*   你的设备上已安装 KOReader。
*   拥有一个 Z-library 账户。

## 安装方法

1.  下载最新版本的插件发布包。
2.  将 `plugins/zlibrary.koplugin` 目录复制到设备上的 `koreader/plugins` 文件夹中。
3.  重启 KOReader。

## 配置方法

有两种方式可以配置你的 Z-library 凭据：

**1. 通过 KOReader 用户界面 (UI)：**

1.  确保你处于 KOReader 的文件浏览器界面。
2.  打开 “搜索” 菜单。
3.  选择 “Z-library”（可能在该菜单的第二页）。
4.  选择 “设置”。
5.  输入你的 Z-library 邮箱、密码以及 Z-library 实例的基础 URL。
    *   **提示：** 如果你不知道应该使用哪个基础 URL，可以选择 "自动发现基础 URL"，插件将自动尝试已知的 Z-library 服务器列表以找到可用的服务器。
6.  如有需要，可调整其他设置。

**2. 通过凭据文件（高级方式）：**

若你希望进行更永久或自动化的设置，可在 `zlibrary.koplugin` 目录的根目录（例如 `koreader/plugins/zlibrary.koplugin/zlibrary_credentials.lua`）创建一个名为 `zlibrary_credentials.lua` 的文件。

该文件允许你覆盖 UI 中设置的凭据。如果此文件存在并格式正确，插件将使用此文件中的值。

创建 `zlibrary_credentials.lua` 文件，内容如下，取消注释并填写你想使用的具体信息：

```lua
-- 此文件允许你覆盖 Z-library 的登录凭据。
-- 取消注释并填写你想要使用的内容。
-- 此处设置的值优先于插件 UI 中的设置。

return {
    -- baseUrl = "https://your.zlibrary.domain",
    -- email = "your_email",
    -- password = "your_password",
    -- userId = "your_remix_userid",
    -- userKey = "your_remix_userkey",
}
```
**注意：** 如果存在 `zlibrary_credentials.lua` 文件，其中设置的凭据将始终优先于通过 UI 设置的凭据。插件在启动时加载这些设置。

**使用会话登录（无需密码）：** `userId` 与 `userKey` 是一组现成的会话凭据。两者需同时填写（或都不填写），插件会直接使用它们，因此无需访问登录接口——当 Z-library 的登录接口拒绝本来正确的账号密码时（这种情况已发生过不止一次），这种方式仍可登录。请在浏览器中登录 Z-library，将 `remix_userid` 和 `remix_userkey` 两个 Cookie 的值填入这两个字段。无需同时填写邮箱和密码，且此类会话不会过期。

## 设置手势（可选）

为了更方便地访问此插件，你可以设置一个手势来打开搜索菜单：

1.  打开顶部菜单并点击 **齿轮图标 (⚙️)**。
2.  导航至 **点击与手势** > **手势管理器**。
3.  在菜单内选择你想使用的手势。
4.  在 **一般** 分类中，找到最后一页的 **Z-library 搜索** 并勾选它。

## 无触摸按键操作说明

**右方向键 (Right) 或 Tab键**：在分类标签间循环切换  
**菜单键 (Menu)**：调用搜索选项框  
**Home键**：刷新分类书籍列表  
**返回键 (Back)**：关闭界面并退出

## 本地化支持（可选）

该插件提供基础的多语言支持，更多信息请参阅 [l10n/README.MD](l10n/README.md)。

## 使用方法

1.  确保你处于 KOReader 的文件浏览器中。
2.  打开 “搜索” 菜单。
3.  选择 “Z-library”。
4.  点击 “搜索”，并输入你的搜索关键词。
5.  或者选择 “推荐” 或 “最受欢迎” 来浏览这些书单。

## 搜索无法使用时

Z-library 有时会限制或关闭其应用 API 中的搜索，而网站上的搜索仍然可用（见上方 “非官方 API”）。这时 “收藏夹” 和 “书单” 标签页可能仍然可用：

1.  在 Z-library 网站上搜索，并登录与插件中相同的账号。
2.  将想要的书加入收藏，或加入你的某个书单。
3.  在 KOReader 中打开 Z-library → “我的书籍”。这些书会出现在 “收藏夹” 或 “书单” 标签页中，点击即可下载。如果刚添加的书还没有出现，请点击列表右上角的刷新按钮。

## 关键词

KOReader、Z-library、电子阅读器、插件、电子书、下载、KOReader 插件、Z-library 集成、数字图书馆、电子墨水、书虫、阅读、开源。
