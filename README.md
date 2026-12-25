# [KOReader Z-library Plugin](https://github.com/ZlibraryKO/zlibrary.koplugin)

English | [简体中文](./README.zh-CN.md)

**Disclaimer:** This is an independent, open-source client, not affiliated with Z-library or KOReader. It hosts no books and includes none. You are responsible for making sure you have the right to download what you download.

**Unofficial API:** The plugin uses Z-library's app API, which Z-library does not document or support for other apps. Z-library can change or switch off parts of it at any time. The features that use those parts then stop working until Z-library restores them, and the plugin cannot always work around that.

A Z-library client for KOReader. It requires your own Z-library account.

If you find this plugin helpful, please consider supporting its development. Your donations help keep the project alive and allow for new features and improvements.

<a href="https://ko-fi.com/zlibraryko" target="_blank"><img src="https://storage.ko-fi.com/cdn/kofi3.png?v=6" alt="Support me on Ko-fi" height="41"></a>
&nbsp;
<a href="https://buymeacoffee.com/zlibraryko" target="_blank"><img src="https://cdn.buymeacoffee.com/buttons/default-orange.png" alt="Buy Me A Coffee" height="41" width="174"></a>

## Demo

<div align="center">
  <img src="assets/search_and_download.gif" width="400">
</div>


## Features

*   Search Z-library for books, or for scientific articles.
*   Filter search results by language and file extension.
*   Browse most popular and recommended books.
*   Open your Z-library booklists and download the books in them, or add a book you found to a booklist.
*   Download content directly to your device.
*   Optionally sort downloads into category and author folders.


## Prerequisites

*   KOReader installed on your device.
*   A Z-library account.

## Installation

1.  Download the latest release.
2.  Copy the `plugins/zlibrary.koplugin` directory to the `koreader/plugins` folder on your device.
3.  Restart KOReader.

## Configuration

There are two ways to configure your Z-library credentials:

**1. Via the KOReader User Interface (UI):**

1.  Ensure you are in the KOReader file browser.
2.  Access the "Search" menu.
3.  Select "Z-library" (it's probably on the second page of this menu).
4.  Select "Settings".
5.  Enter your Z-library email, password, and the base URL for your Z-library instance.
    *   **Tip:** If you don't know which base URL to use, select "Auto-discover base URL" and the plugin will automatically try a list of known Z-library servers to find a working one.
6.  Adjust other settings if needed.

**2. Via a Credentials File (Advanced):**

For a more permanent or automated setup, you can create a file named `zlibrary_credentials.lua` in the root of the `zlibrary.koplugin` directory (e.g., `koreader/plugins/zlibrary.koplugin/zlibrary_credentials.lua`).

This file allows you to override the credentials set in the UI. If this file exists and is correctly formatted, the plugin will use the values from this file.

Create the `zlibrary_credentials.lua` file with the following content, uncommenting and filling in the details you wish to use:

```lua
-- This file allows you to override Z-library credentials.
-- Uncomment and fill in the details you want to override.
-- Values set here will take precedence over those set in the plugin's UI.

return {
    -- baseUrl = "https://your.zlibrary.domain",
    -- email = "your_email",
    -- password = "your_password",
    -- userId = "your_remix_userid",
    -- userKey = "your_remix_userkey",
}
```

**Note:** Credentials set in the `zlibrary_credentials.lua` file will always take precedence over those set via the UI. The plugin loads these settings at startup.

**Signing in with a session instead of a password:** `userId` and `userKey` are a ready-made session. Set both (or neither) and the plugin uses them as-is, so it never has to reach a login endpoint — useful when Z-library's sign-in is refusing valid credentials, as it has done more than once. Sign in to Z-library in a browser and copy the `remix_userid` and `remix_userkey` cookies into these two fields. No email or password is needed alongside them, and these sessions do not expire.

## Setup gesture (optional)

To easily access this plugin, you can set up a gesture to open the search menu:

1.  Open the top menu and tap the **Cog (⚙️)** icon.
2.  Navigate to **Taps and gestures** > **Gesture manager**.
3.  Select your desired gesture in two steps.
4.  Under **General**, find **Z-library search** on the last page and check the box.

## Keyboard Controls

**Right / Tab**: Cycle through category tabs  
**Menu**: Open search options  
**Home**: Refresh category book list  
**Back**: Close widget

## Localization Support

This plugin provides basic multilingual support for more information see  [l10n/README.MD](l10n/README.md).

## Usage

1.  Ensure you are in the KOReader file browser.
2.  Access the "Search" menu.
3.  Select "Z-library".
4.  Select "Search" and enter your search query.
5.  Or select "Recommended" or "Most popular" to browse those lists.

## If search stops working

Z-library sometimes limits or switches off search in its app API while its website keeps working (see "Unofficial API" above). The "Favorites" and "Booklists" tabs may still work then:

1.  Search on the Z-library website, signed in with the same account as in the plugin.
2.  Add the books you want to your favorites, or to one of your booklists.
3.  In KOReader, open Z-library → "My books". The books are on the "Favorites" or "Booklists" tab; tap one to download it. If a book you just added isn't there yet, tap the refresh button at the top right of the list.

## Keywords

KOReader, Z-library, e-reader, plugin, ebook, download, KOReader plugin, Z-library integration, digital library, e-ink, bookworm, reading, open source.
