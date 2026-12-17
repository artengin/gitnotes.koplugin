# Git Notes

[![ci](https://github.com/artengin/gitnotes.koplugin/actions/workflows/ci.yml/badge.svg)](https://github.com/artengin/gitnotes.koplugin/actions/workflows/ci.yml)
[![release](https://img.shields.io/github/v/release/artengin/gitnotes.koplugin?include_prereleases)](https://github.com/artengin/gitnotes.koplugin/releases)

A [KOReader](https://koreader.rocks) plugin that puts the Markdown notes from your GitHub repository on your e-reader, with working links, images and formatting.

| KOReader alone | With Git Notes |
|:---:|:---:|
| ![A note opened without the plugin](docs/before.png) | ![The same note opened with the plugin](docs/after.png) |

KOReader opens `.md` files on its own, but shows wikilinks, embeds, callouts, highlights and comments as plain text. Git Notes fixes that when a note is opened. The files themselves are not changed.

## What you get

- **Your notes on the reader in one tap.** Tap **Synchronize**: new and changed files are downloaded, and files deleted from the repository are removed from the reader.
- **Reading without a network.** Notes are stored on the device. The network is needed only to synchronize.
- **Links that work.** `[[Wikilinks]]`, Markdown links between files and links to headings open the right note at the right place.
- **Images and documents.** Pictures are shown inside notes. PDF, EPUB, FB2, DjVu and DOCX files open from links.
- **The Markdown you already write.** CommonMark, GitHub Flavored Markdown and the Obsidian extensions: tables, task lists, callouts, highlights, footnotes, properties and comments.
- **Any Markdown repository.** An Obsidian vault, project documentation, a book. Public or private.
- **Plain `.md` files.** Notes are stored exactly as they are in the repository, in the same folders. Bookmarks, highlights and reading progress work as with any book.

## Install

1. Download `gitnotes.koplugin.zip` from the [releases page](https://github.com/artengin/gitnotes.koplugin/releases).
2. Unpack it into the `plugins` folder of KOReader on your device, so that the folder `plugins/gitnotes.koplugin` appears.
3. Restart KOReader.

KOReader v2026.07.1 or newer is required.

## Set up

Open **Git Notes** in the tools tab of the KOReader menu and set:

- **Repository**, as `owner/name`. For example, `artengin/notes`.
- **Branch**. It is `main` unless you change it.
- **Notes folder**, where the notes are stored on the device. This folder belongs to the plugin: it overwrites and deletes files there to match the repository, so do not keep your own files in it.

A public repository needs nothing else. A private repository needs a token:

1. On GitHub, open **Settings → Developer settings → Personal access tokens → Fine-grained tokens**. Generate a token that has access to this repository only, with the permission **Contents: Read-only** and an expiration date.
2. Save the token in a text file named `gitnotes.token`.
3. Copy the file to the `settings` folder of KOReader on your device. **Status** in the plugin menu shows the exact path and whether the file was found.

A token is useful for a public repository too. Without one, GitHub allows 60 requests an hour and shows your changes a minute or two after a push.

## Use

- **Synchronize** brings the notes folder up to date. Turn on Wi-Fi first: the plugin does not turn it on.
- **Open notes folder** shows the notes in the file browser. Open a note like any book and follow its links.

## What is synchronized

- Notes: `md`.
- Images: `png`, `jpg`, `jpeg`, `gif`, `webp`, `svg`.
- Documents: `pdf`, `epub`, `fb2`, `djvu`, `docx`.
- Pages: `html`, `xhtml`.

Other files are skipped. So are hidden files and folders, whose names start with a dot, and files larger than 100 MB. After every synchronization the plugin shows how many files were downloaded, deleted and skipped.

## Limitations

- Notes are read-only on the reader, and the plugin never changes the repository. Editing is planned for the next version.
- Math formulas and Mermaid diagrams are shown as their source text.
- One repository and one branch at a time.

## Security

The token is stored on the device as plain text, and the storage of an e-reader is not encrypted. Anyone who connects the device over USB can read the token and the notes. That is why the token should be read-only, limited to one repository and have an expiration date.

## Tested with

- KOReader v2026.07.1 on a Linux desktop.

## License

AGPL-3.0, see [LICENSE](LICENSE).
