# Documentation export

This capability first shipped in v1.3.0. One-document
GUI packages and manual alternative text are Free in Direct and Store builds.
General CLI rendering, sidecars, multi-size, and batch retain their existing PRO policy.

## In the editor

Write optional **Alternative text** under the code (or the image) in the editor's left
column; the inspector's **Output** header links to that field. It describes this image in
Markdown, HTML and saved image files; it does not draw another header or change the pixels. The limit is
1,024 Unicode characters. Blank input restores the existing fallback; excess input is
rejected with feedback, not silently truncated. **Draft** uses macOS's on-device system
language model when available — running entirely locally on already-redacted text (never raw
code, never content under blur boxes, and discarding any output flagged by `SecretScanner`) —
and falls back silently to describing the language, line count and header otherwise.
Hiding more of the capture afterwards (a redaction, blur box, crop, folded diff or removed
header) clears a description the model wrote, because it may mention what is now hidden.
**Redraft** replaces the text with a new draft as one undoable edit. It is not an automatic
secret filter.

Choose **Export for Documentation** from the copy-options menu, compact actions menu,
or command palette. Markdown is selected initially; HTML and plain text are optional.
Choose a parent directory and a new folder name. The resulting package contains:

- `image.png`: one render with the editor's scale, size, and raster color profile.
- `README.md`: a relative image link and fenced, copyable source when available.
- `index.html`: static, escaped markup with the same relative image and source.
- `source.txt`: safe plain text, only for code or terminal captures.

Imported images have no original source transcript: no empty code fence, residual
editor text, fabricated OCR, or text file accompanies them. The separate **Save Image**
action keeps its PNG/PDF/HEIC/AVIF choices unchanged.

A cancelled folder chooser writes nothing. A failed or cancelled write removes its
own staging directory and never publishes a partial package. The final rename refuses
to replace any existing destination, including an empty directory or symlink. The app
logs neither source content nor chosen filesystem paths.

## Inside the image file

Saved PNG, HEIC and AVIF files carry the alternative text as their description, written twice:
as XMP `dc:description` and as EXIF `ImageDescription` (a PNG keeps EXIF in its `eXIf`
chunk). ImageIO reports it as the PNG `Description` and the IPTC caption, and Finder and
Spotlight read it as `kMDItemDescription`. ImageIO writes no PNG `tEXt` chunk, so a tool
that reads only text chunks does not see it.
Save Image, quick capture's **Also save to a file**, multi-size exports and the package's
`image.png` write it; an embedded editable project shares the same XMP packet, and reopening
that project restores the description. Copy Image, and drags that carry the copied image,
include it only with **Alternative text in copied images** in **Settings ▸ Export**,
off by default. PDF, Copy as Data URI, carousel slides, step exports and comparison boards
do not carry it.
The check before saving or copying scans the description whenever the file carries it.

## Description lifecycle and privacy

Alternative text belongs to this document. Replacing content clears it; restoring a
shared text snapshot restores its own description. Existing links remain readable.
The field is not a style preset, workspace recipe, global preference, or Recents field.
Recents continues to restore its existing source/language/theme contract, not a full
saved editor document. A restored editor draft retains its own description; a new editor does not inherit it.

Copyable source uses the same sanitized representation as other exports, including
final terminal rows and explicit redactions. A visual blur is not a source sanitizer.
Manually authored descriptions may themselves contain sensitive information: review
them before exporting or sharing. Exporting does not write the clipboard or history.

## CLI

```sh
vitrine render example.swift --out image.png --no-overwrite --json \
  --alt-text 'A constant holding the answer.' --sidecars markdown,html,text
```

`--alt-text` uses the same bounded value and markup builders as GUI packages. Without
it, the previous label fallback remains. The flag never draws on the image; it is written
as the description of a PNG, HEIC or AVIF `--out` and of the `--copy` PNG. A PDF output
needs a Markdown or HTML sidecar (or, with `render`, `--copy`) to carry it, `batch` needs a
sidecar because one description cannot describe every file, and `--edit` rejects it: free
handoff carries source and language only.
CLI sidecars retain their neighboring filenames and existing per-file write contract;
the new all-or-nothing directory transaction belongs to the explicit GUI action.
