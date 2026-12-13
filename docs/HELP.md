# Vitrine Help

This is the source of truth for Vitrine's in-app Help content. The Help window
(`Vitrine/Help/HelpView.swift`) renders these topics from bundled copy, so help is
available **offline** with no web dependency. Keep this document and the in-app
copy in step: when you change one, change the other.

Open Help from the **Help ▸ Vitrine Help** menu (or press `⌘?`). Each topic has a
button that opens what it describes; none of them runs a capture.

## The global hotkey

The global hotkey is optional. New installations start without one; existing
choices and explicit deactivations are preserved. Set, change, or clear it from
the Help window or **Settings ▸ General**. It works across apps when enabled.
The menu-bar action remains available without a shortcut.

## Quick capture

Copy code anywhere, choose **New Capture from Clipboard** from Vitrine's
menu-bar panel, press `⇧⌘S` in Vitrine, or use your enabled hotkey, and Vitrine
renders it with your current style. With **Copy to clipboard automatically** on (the default), a
successful copy places the image on your clipboard; paste it into a document,
chat, or pull request. If copying fails, Vitrine reports the
failure instead of claiming success.

When macOS lets Vitrine read the clipboard without asking (**Always Allow** in
Privacy & Security ▸ Paste from Other Apps), the panel shows the next capture rendered
small above the button. Drag any row in **Recents** out of the panel to drop that image
into another app or a Finder folder.

## The editor

Open the editor (**File ▸ Open Editor**, or `⌘E`) to paste or type code, pick a
language and theme, and fine-tune padding, corner radius, window chrome, and line
numbers. Copy, save, or share the result from the toolbar or the **File** menu.

## Presets

- **Destination presets** size the image for where it is going — a README, a social
  card, or a slide.
- **Style presets** save a look you like so you can reapply it in one click.

Choose destination presets in **Settings ▸ Style** or **Settings ▸ Export**. Manage
saved style presets and custom themes in **Settings ▸ Library**.

Deleting a saved preset or custom theme asks for confirmation and names the item.
**Cancel** (also Return or Escape) leaves it unchanged. Preset deletion does not alter
your current style. Deleting your active default custom theme replaces only that theme
with One Dark, as the confirmation explains; other style settings and open editor
snapshots stay unchanged. Built-in presets and themes cannot be deleted.

## Privacy

Code rendering is local and requires no Vitrine account, Screen Recording, or
Accessibility-control permission. The direct-download build can use the network
for an explicitly requested webpage or remote image, updates, and license
activation; the App Store build has no network-client entitlement. A requested
webpage loads on this Mac, but the website still receives a request. See the
[capability reference](CAPABILITIES.md) and [permissions](PERMISSIONS.md) for
retention, consent, and channel details. Review web capture's network use in **Settings ▸ Input**.

**Embed editable project in PNG files** (**Settings ▸ Export**, off by default) puts the
source code, style, header, annotations and alt text inside saved PNGs. Anyone with the file
can extract that source code. Only the editor's Save Image and quick capture's **Also save to
a file** embed it; clipboard copies, multi-size and carousel exports, comparison boards,
Recents, Services, App Intents and the CLI never do. Redacted lines, blur boxes, terminal
captures and anything the secret check flags keep the project out of the file. Dropping such
a PNG on the editor asks whether to open it as a project or use it as an image.

**Alternative text** travels inside the image. Save Image, **Also save to a file**,
multi-size exports, documentation packages and `vitrine render --alt-text` write it as the
PNG, HEIC or AVIF description, beside an embedded project when that is on; Finder and
Spotlight show it as the file's description. Copy Image carries it only with **Alternative
text in copied images** (**Settings ▸ Export**, off by default). PDF, Copy as Data URI,
carousel slides, step exports and comparison boards leave it out.

## What's New

Vitrine shows version-aware release notes once per new version (**Help ▸ What's
New**). The notes are bundled in the app (`Vitrine/Help/ReleaseNotes.swift`), so
this surface is also fully offline. What's New never appears on a clean first run —
the first-run quick-start owns that — and is skippable. See
[`docs/RELEASING.md`](RELEASING.md) for how release notes are authored as part of
the release checklist.

### Version 2.2.0

The current source bundle's newest note is **Code steps as video, safer sharing, scene presenter**:

- code steps export as an MP4, a GIF, or one PNG per step, with a timeline that sets how long
  each step shows;
- the check before copy, save, share, and export also flags email addresses, IP addresses, and
  card numbers, and covers them with a bar, a blur, or the background's color;
- a presenter window steps through a comparison board's scenes with a clock, a scene count, and
  a countdown to the next one;
- mesh backgrounds blend nine colors on a grid, and Magic shows its five results as tiles;
- diff hunks can be picked on the preview, pinned comments sit as cards beside the code, and
  word marks land on the lines that really changed;
- the magnifier's lens sits beside the box it enlarges and can be dragged;
- Recents hangs each capture at its own proportions and shows how many it keeps and their size;
- the menu-bar panel can preview the next capture, and recent captures drag into other apps; and
- saved PNG, HEIC, and AVIF files carry the alternative text as their description.

The Releases page remains the authority for what is publicly downloadable; preparing these
bundled notes in source does not publish or deploy version 2.2.0.
