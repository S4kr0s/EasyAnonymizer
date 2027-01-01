<img src="docs/images/icon.png" width="128" alt="EasyAnonymizer icon">

# EasyAnonymizer

Takes everything out of a file that says who someone is, so you can upload it anywhere. All of it happens on your Mac.

Right-click a file in Finder and choose **Anonymize…**, or drop it on the window. EasyAnonymizer finds names, addresses,
numbers, faces, number plates and hidden details, shows them in a list with a checkbox each, and writes a copy without
them. The original is never changed.

![One letter before and after](docs/images/before-after.jpg)

In tables and other data it puts made-up values of the same kind instead, so you can still sort, count, join and analyse:

![A customer table before and after](docs/images/table-before-after.png)

## Download & install

1. Download `EasyAnonymizer-<version>.zip` from the [latest release](https://github.com/S4kr0s/EasyAnonymizer/releases/latest).
2. Unzip it, move **EasyAnonymizer.app** to your Applications folder and open it. It is signed with an Apple Developer ID
   and notarized, so macOS opens it without warnings.
3. **Turn on the right-click menu:** open Settings (⌘,) and choose **Turn on…**. System Settings opens; switch on
   **EasyAnonymizer** there. Without it you can still drop files on the window.

Updates install themselves with [Sparkle](https://sparkle-project.org). You can turn the automatic check off in Settings.
To uninstall, move the app to the Trash; that also removes the menu.

## What it does

- **Finds what identifies people**: names, addresses, phone numbers, emails, dates of birth, bank and ID numbers,
  companies, places, accounts, passwords and keys, IP addresses, devices, private links, coordinates.
- **Keeps your data usable**: "Jonas Falk" becomes the same made-up person everywhere, a number stays a number, and the
  file keeps its structure, formulas, columns and code. Labels such as "[Name 1]" or black bars are one click away.
- **Reads pictures**: letters, scans and screenshots are read, and only the private parts are covered. Faces get a solid
  bar over the eyes, or a cover over the whole face or person. Number plates and QR codes are covered too.
- **Follows moving things in films**: faces and number plates stay covered while the camera moves.
- **Removes hidden details**: author, camera, place, edit history, comments, tracked changes, preview pictures.
- **Listens to you**: write "keep company names, but remove the project Seeadler", and the checkboxes follow.
- **Checks itself**: before a copy lands next to your file, EasyAnonymizer opens it again and looks for everything that
  should be gone. What it still finds is covered as well. If something is left, it says so.
- **One click when you're in a hurry**: **Anonymize Now** in the right-click menu does it with your settings.

## Your data keeps its structure

Anonymize several files together, and the same person, number or address gets the same replacement in all of them. This
order and this log belong to the table above (red: before, green: after):

```diff
  {
-   "order": "ORD-2026-004417",
+   "order": "ORD-0000-000001",
-   "customer": { "id": "C-10482", "name": "Clara Whitfield", "phone": "+1 503 555 0114" },
+   "customer": { "id": "C-00002", "name": "Elia Barlow", "phone": "+1 555 000 0001" },
-   "card": "4111 1111 1111 1111",
+   "card": "4000 0000 0000 0010",
    "amount": 129.5,
-   "device": { "ip": "203.0.113.58", "location": [45.5152, -122.6784] },
+   "device": { "ip": "192.0.2.1", "location": [0.0002, 0.0001] },
-   "apiKey": "sk_live_9fK2mQ7xLr4TzW8bVn3P",
+   "apiKey": "sk_live_XXXXXXXXXXXXXXXXXXX1",
-   "note": "Clara asked Tom Okafor to call back before Friday."
+   "note": "Elia asked Sascha Milby to call back before Friday."
  }
```

```diff
- 2026-11-14 08:14:09 INFO  login user=clara.whitfield ip=203.0.113.58
+ 2026-11-14 08:14:09 INFO  login user=elia.barlow ip=192.0.2.1
- 2026-11-14 08:15:40 WARN  mail to clara.whitfield@brightfen.test bounced
+ 2026-11-14 08:15:40 WARN  mail to elia.barlow@company1.example bounced
- 2026-11-14 08:16:02 ERROR payment failed for C-10482 (Clara Whitfield)
+ 2026-11-14 08:16:02 ERROR payment failed for C-00002 (Elia Barlow)
```

- **Same value, same replacement**: repeated customers stay repeated, and tables still join on their IDs.
- **Same type and format**: numbers stay numbers, dates keep their notation, IBANs and card numbers pass their check
  digits, an IP address is still one, and a key still shows what kind it is.
- **Everything else is untouched**: columns, field names, order, amounts, plans, and times in logs.
- **What you can't analyse any more**: real places and distances, and exact ages. Dates of birth move by up to three
  years, postcodes and coordinates are made up. Amounts and other dates stay unless you turn them on in the list.

The example files are in [docs/examples](docs/examples).

## Files it understands

| Kind | Formats |
| --- | --- |
| Office | Word, Excel, PowerPoint (new and old), OneNote, OpenDocument, Pages, Numbers, Keynote, RTF |
| Documents | PDF, EPUB, HTML, Markdown, plain text |
| Data | CSV, TSV, JSON, XML, YAML, INI, TOML, `.env`, SQL, SQLite, property lists, logs |
| Mail and contacts | EML, MBOX, Outlook MSG, vCard, iCalendar, LDIF |
| Code | Swift, Python, JavaScript, TypeScript, Java, C, C++, C#, Go, Rust, PHP, Ruby, shell and more; notebooks |
| Pictures | JPEG, PNG, HEIC, TIFF, GIF, WebP, AVIF, SVG, camera RAW |
| Films and sound | MP4, MOV, M4V; details of MP3, M4A, WAV, AIFF and FLAC |
| Archives and folders | ZIP, TAR, GZ, 7Z, RAR and whole folders, with everything in them |

Other files are searched for readable text. If EasyAnonymizer can't look inside a file (encrypted, or a format such as DWG),
it says so and makes no copy.

## Good to know

- **No tool finds everything.** Look at the preview before you publish something that matters. Descriptions such as "the
  only dentist in the village" can identify someone without a name.
- **A bar over the eyes is a weak disguise.** People who know the person often recognise them. "Whole face" is safer.
- **Sound is not checked.** Spoken names stay audible. You can mute the film.
- **Look through a film before you share it.** Small, turned or half hidden faces and plates can be missed, and one at the
  very edge can stay open for a few frames. In our test with a film of a large crowd, 26 of 1,484 views of a face stayed
  open.
- **PDF pages** with something to hide become pictures with a searchable text layer, so nothing can hide under a black
  box. That makes the file larger.
- **Old Office files** (`.doc`, `.xls`, `.ppt`) get replacements of the same length. Save them as `.docx`, `.xlsx` or
  `.pptx` first for the most complete check.
- **Files attached to a document as an icon** (a PDF dragged into Word, for example) often can't be changed in place.
  They are listed by name and taken out. Turn the checkbox off to keep one. Attached texts, tables, pictures and `.docx`,
  `.xlsx` and `.pptx` files are anonymized like everything else.

## Requirements

- macOS 15 Sequoia or later, Apple Silicon
- English and German
- Apple Intelligence (macOS 26 or later) is optional. With it, EasyAnonymizer also finds names no rule knows and
  understands free wishes. It uses only the model that runs on your Mac.

## Privacy

EasyAnonymizer has no accounts, analytics or telemetry, and it can't send your files anywhere: the app runs in Apple's
sandbox without permission to use the network, so macOS itself blocks every connection.

Only updates use the internet. They are loaded by a separate helper of [Sparkle](https://sparkle-project.org) that never
sees your files:

| Server | When | Why |
| --- | --- | --- |
| `github.com` | Update check (can be turned off) | Reads `appcast.xml` from the latest release |
| `release-assets.githubusercontent.com` | When you install an update | Downloads the update |

Builds from source have no update feed and make no network connections.

## Build from source

You need Xcode 26 or later (Swift 6).

```sh
swift build                    # development build
swift test                     # unit tests
Tests/Leak/run.sh              # hides one made-up person in about 50 formats and looks for what is left
./build.sh                     # builds build/EasyAnonymizer.app with the Finder extension inside
./build.sh --install           # replaces /Applications/EasyAnonymizer.app and turns the extension on
./build.sh --release           # Developer ID build: notarized zip and appcast.xml
```

There is also a command line tool: `swift run -c release anonymize --help`.

## Contributing

Bug reports, ideas and pull requests are welcome; read [CONTRIBUTING.md](CONTRIBUTING.md) first. Never attach a private
file to an issue. For security issues see [SECURITY.md](SECURITY.md).

## Credits & license

Made by **Sakros** ([sakros.de](https://sakros.de)). Built with [EasyKit](https://github.com/S4kr0s/EasyKit),
[Sparkle](https://sparkle-project.org), the plate detector of
[open-image-models](https://github.com/ankandrew/open-image-models), the face detector
[YuNet](https://github.com/opencv/opencv_zoo/tree/main/models/face_detection_yunet) and the words of
[wordfreq](https://github.com/rspeer/wordfreq); see
[THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

Licensed under the [GNU General Public License v3.0](LICENSE).

---

Part of the **Easy apps** by Sakros:
[EasyMove](https://github.com/S4kr0s/EasyMove) · [EasyVolume](https://github.com/S4kr0s/EasyVolume) · [EasyDisplaySwitcher](https://github.com/S4kr0s/EasyDisplaySwitcher) · [EasyVirtualAudio](https://github.com/S4kr0s/EasyVirtualAudio) · [EasyMacDSP](https://github.com/S4kr0s/EasyMacDSP) · [EasyUnquarantine](https://github.com/S4kr0s/EasyUnquarantine) · [EasyNewFile](https://github.com/S4kr0s/EasyNewFile) · [EasyAnonymizer](https://github.com/S4kr0s/EasyAnonymizer) · [EasyLauncher](https://github.com/S4kr0s/EasyLauncher) · [EasyKit](https://github.com/S4kr0s/EasyKit)
