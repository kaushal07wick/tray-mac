# Tray for Mac

Keep screenshots, AirDropped images, screen recordings and recent files handy. Copy or drag a whole batch at once.

[![Tray in the bottom-right corner of a Mac desktop, copying an AirDrop batch and dragging recent captures from the tray](docs/tray-tour.webp)](https://github.com/zachpogrob/tray-mac/raw/refs/heads/main/docs/tray-tour.mp4)

## Install Tray

Requires an Apple silicon Mac running macOS 26 or later.

1. Press **⌘ Space**, type **Terminal**, and press **Return**.
2. Copy the line below, paste it into Terminal, and press **Return**.

   ```sh
   git clone https://github.com/kaushal07wick/tray-mac.git && cd tray-mac && bash build.sh install
   ```

   If your Mac asks to install Apple's **Command Line Tools**, finish installing them, then run the same line again.

3. Tray opens automatically. Click **Set up folder access**, then **Allow** when macOS asks about your screenshot folder and Downloads. If both use Downloads, you'll see just one folder.

The command downloads the source, builds Tray on your Mac, and installs it in `~/Applications`.

<details>
<summary>Having trouble installing?</summary>

- **Missing developer tools?** Run `xcode-select --install` in Terminal. Tray needs Xcode or the Command Line Tools with the macOS 26 SDK or newer.
- **Already downloaded the source?** If Terminal says `tray-mac` already exists, open Terminal in the Tray source folder and run `bash build.sh install` there.
- **Tray already installed?** Follow [Update Tray](#update-tray) below.

</details>

## Update Tray

To keep this fork’s features, update an installed copy from this repository. The menu bar’s **Check for Updates…** checks the original project's releases, which may lack these features. For a development copy, see [Development](#development).

```sh
d=$(mktemp -d) && git clone --depth 1 https://github.com/kaushal07wick/tray-mac.git "$d" && bash "$d/build.sh" update
```

The command builds the new version, closes Tray, backs up the old app and reopens Tray with your settings. You can delete the original source folder. If macOS asks for folder access again, allow the folders you want Tray to watch.

## Using Tray

Drag a new preview directly into another app. It stays visible for 10 seconds by default. Hovering or dragging gives you more time. Click Tray to reopen the Inbox.

Open **Shape** in the menu bar to choose how Tray sits on your desktop. Tray remembers each shape’s position separately.

- **Pocket** is the default. Drag the photos at the top into another app to copy the latest image. Drag the bottom lip to move Tray.
- **Edge Tab** stays on the right edge of the usable screen area. Drag it up or down to move it.

After the preview closes, hover over Tray for a quarter second to see just the latest image or file. Drag it directly, or click the preview to open its tab in the Inbox.

**Screenshots** shows all captures and imported images. **Files** lists recent files, folders, ZIPs, images and screen recordings from Downloads and your screenshot folder. Click a row to reveal it in Finder, drag to copy, or use the copy button. The × removes the link from Files and leaves the original alone. **AirDrop** shows just the images received by AirDrop.

Drop images, files or folders onto Tray or the Inbox from Finder or another app. Tray can also receive image data, promised images and direct HTTPS image links from browsers. If a sign-in page or private email won’t share an attachment, use **Copy Image**, open Tray and press **⌘V**. You can also save the image and drag it from Finder.

Drag the six dots beside the screenshot count to take the whole row, or click them to select the row. The copy button copies that group. Each screenshot still drags individually. To choose a different set, use **Select** or click a thumbnail’s selection circle, then drag the selection or press ⌘C. AirDrop headers expand or collapse their batch when clicked.

- **Auto-Copy** is off by default. Turn it on in the menu bar to copy only the latest Mac screenshot or an entire AirDrop batch, even when Tray is hidden. Mac retakes stay separate. Shift-click to select a range for copying or dragging.
- **Chose Later?** Click the Pocket icon in the menu bar and choose **Set Up Tray…**.
- **Missing a folder?** Check System Settings → Privacy & Security → Files & Folders → Tray. Retry from setup or choose **Check Folders Again** from the menu bar. You can continue with one available folder.
- **Close Downloads After AirDrop** is optional and off by default. Turning it on requests permission to control Finder. You can decline and still collect, copy and drag images.
- **Two screenshot previews?** Press ⌘⇧5, open Options and turn off Show Floating Thumbnail. Tray watches saved files, so the system thumbnail may delay the preview. Use a folder as the capture destination. Clipboard-only captures can be pasted into the Inbox.

Setup, the automatic tour and update checks run inside Tray. macOS handles permission prompts. The tour uses sample images and leaves your clipboard alone. Click or press Escape to skip it. The menu bar shows the current shape, theme and preview timeout. **Theme** offers Default, Glacier, Midnight, Sunset, Sage and Espresso. **Hide Preview After** changes the timeout.

## Tools and shortcuts

Press **⌃⌥Space** to open the Inbox near the pointer. Press it again to return Tray to its saved position. The menu bar’s **Shortcuts & Feedback** lets you toggle the shortcut, drop haptics and arrival sound. The shortcut and haptics start on, sound starts off.

With the Inbox open, press **⌘K** or choose **… → Commands**. Type a tool name, use the arrow keys and press Return. Tray uses your selected items first and offers a picker if you need a different file. Pin up to five commands to the Inbox toolbar. Hover over a file and press **Space** for an inline preview. Press Space again or Escape to go back.

Drag onto the Pocket or Edge Tab handle to see **Smart Drop**. Release on the handle for a regular import, or slide onto **Save**, **Collect**, **Compress** or **Edit**. Right-click a local folder in Files and choose **Favorite Folder**, or drop folders into **Quick Destinations**. The first three appear in Smart Drop. Dropping on a destination creates a copy and gives it a new name if necessary.

Open **… → Customize Tray** to switch Smart Drop and edge snapping on or off, manage the toolbar or enable filename suggestions for new screenshots. Suggestions are local and optional. Saving a named copy leaves the original filename intact.

- **Search** or **⌘F** matches filenames, text in images, colors and object labels. Try “that screenshot with the red car”. Recognition runs on your Mac and can miss small text or misidentify objects.
- **Smart Folders** groups items such as recordings, invoices, archives and downloads. **Find Duplicates** groups exact matches and visually similar images for review.
- **Pinned** shows screenshots, files and folders you’ve right-clicked and pinned. Pins survive restarts and stay past the usual history limit.
- **Collection** stays open while you switch apps. Drop items into it, hold **Option** while dropping onto Tray, or right-click an item and choose **Add to Collection**. Drag **Drag all** into another app or click it to copy the group. **Quick** clears when you quit. Press **+** to create a named collection that survives restarts. Collections remember paths, so keep referenced files available. Images supplied as data are also saved to the Inbox.
- **Clipboard** lets you opt in to a history of copied text, links and images. Click an entry to copy it again or drag it directly.
- **Snippets** saves text, links and code in local preferences across restarts. Click a snippet to copy it. Avoid storing secrets here.
- **Undo Removal** or **⌘Z** in the Inbox restores up to ten recent removals. Quitting Tray clears undo history.

## Image, document and video tools

Click a screenshot or AirDrop to preview it inside Tray. Right-click or Control-click an image for **Quick Markup…** or **Compress or Convert…**. These menus follow your Tray theme. Use the arrow keys and Return to choose an action, or Escape to go back.

Switch between **Markup** and **Convert** without losing edits. Crop, draw arrows, highlight, remove the background or cover sensitive areas. Automatic redaction may miss faces or text. Review the result before sharing. Blur can leave details visible.

Convert to PNG, JPEG or WebP when available. Compare the result, adjust quality or choose a size limit of 500 KB, 1 MB, 5 MB or a custom value. Tray can reduce dimensions to meet a limit. **Save Copy** adds a new image to Tray and leaves the original intact. Animated image edits and conversions use the first frame.

Use **Extract Text** for an image or **Read Text** in a supported document preview. Summaries and translations use the first 8,000 characters. Summaries fall back to key sentences if the on-device model is unavailable. Translation requires installed macOS language packs.

Use **Select** in Files or Screenshots, then **⌘K → Batch, ZIP & Stitch**. Convert, resize, compress or rename copies, create a ZIP, or arrange images and stitch them horizontally or vertically. Batches support up to 200 items. ZIP includes hidden folder contents. **Resize, WebP & Copy** exports at up to 1,600 pixels and 80% quality and keeps any newer clipboard contents.

Open a recording with **Video Tools** to trim or compress an MP4, extract M4A audio or make a GIF up to 15 seconds long. Format support depends on AVFoundation. Batch and video exports appear in Files and in a fresh folder under `~/Downloads/Tray Exports`.

## Files and privacy

Turn on **Privacy Mode** in the menu bar before sharing your screen. It replaces Tray with a shield and hides previews. File intake, Auto-Copy and clipboard history keep their existing settings. Click the shield to return.

**Storage & Cleanup** shows local image storage and space held for undo. Age-based cleanup starts off. Choose 7, 30 or 90 days to remove older Tray copies at launch and on eligible arrivals. This skips pins, collected items and copies whose originals have moved, changed or disappeared. The normal history limit still applies.

Tray watches the top level of the screenshot folder and Downloads while running. Files starts with up to 30 recent items per folder and keeps up to 200 recent bookmarks plus older pins. Bookmarks can follow moves on the same disk. Deleting a file can invalidate its link, even if pinned. Folders, recordings and archives stay in their original locations.

The image Inbox keeps full-resolution copies of screenshots, AirDropped images and imported images in `~/Library/Application Support/local.zach.ScreenshotTray/History` so you can move or delete the originals. The target is 200 images. Tray keeps batches together, including the newest batch even if it exceeds 200. Pinned and collected images can stay longer. Copy and drag use the original when unchanged and the saved copy otherwise. Dismissing a floating preview keeps the image in the Inbox. Tray deletes its copy when an image ages out or a removal can no longer be undone.

Clipboard history starts off. When enabled it keeps up to 50 items and 48 MiB of copied data in memory. It skips images over 16 MiB, text and links over 256 KiB, and copies with common privacy markers. Unmarked sensitive text, including passwords, can still appear. Clear the list, disable history or quit to erase it.

Tray only fetches a remote image when you drop or paste it. Requests use a temporary session without browser cookies or saved login credentials.

AirDrop detection uses transfer metadata and common iPhone filenames in Downloads. Transfers close together may merge, and slow batches can split.

## Development

- `bash build.sh` builds a locally signed app in `.build/Tray.app` without installing or launching it.
- For WebP export, run `brew install webp` before building. The build links WebP statically when the archives and license are available under `/opt/homebrew/opt/webp`. PNG and JPEG use macOS image codecs.
- `bash build.sh test` checks intake, selection, Smart Drop, commands, Quick Look, search, library management, editing and export using temporary files and private pasteboards. The video test uses Homebrew FFmpeg to generate its fixture when available. The app uses macOS media frameworks.
- `bash Tests/upgrade.sh` tests the one-time upgrade and recovery using a disposable app.
- `bash Tests/updates.sh` checks update verification, rollback and relaunch with a temporary app and a disposable signing key.
- `bash Tests/welcome.sh` runs the welcome and permission scenarios in a separate test app. Use a test Mac with a logged-in desktop. The tests show windows, use temporary folders and simulate Finder permission responses.
- `bash build.sh capture` runs a separate screen capture test that may ask for Screen Recording permission. Normal use of Tray doesn't require it.
