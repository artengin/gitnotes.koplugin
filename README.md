<p align="right"><b>English</b> · <a href="README.ru.md">Русский</a></p>

<p align="center"><img src="docs/logo.svg" width="128" alt="Git Notes logo"></p>

<h1 align="center">Git Notes</h1>

<p align="center"><b>Your GitHub notes on your e-reader.</b></p>

<p align="center">
  <a href="https://github.com/artengin/gitnotes.koplugin/actions/workflows/ci.yml"><img src="https://github.com/artengin/gitnotes.koplugin/actions/workflows/ci.yml/badge.svg" alt="ci"></a>
  <a href="https://github.com/artengin/gitnotes.koplugin/releases"><img src="https://img.shields.io/github/v/release/artengin/gitnotes.koplugin?include_prereleases" alt="release"></a>
  <a href="LICENSE"><img src="https://img.shields.io/github/license/artengin/gitnotes.koplugin" alt="license"></a>
</p>

<p align="center">
  <a href="#features">Features</a> ·
  <a href="#install">Install</a> ·
  <a href="#setup">Setup</a> ·
  <a href="#usage">Usage</a>
</p>

A [KOReader](https://koreader.rocks) plugin that syncs notes from GitHub repositories to your e-reader. Links between notes work, images are in place, and the formatting looks the way you meant it.

<div align="center">
<table>
  <tr>
    <th width="50%"><p align="center">KOReader alone</p></th>
    <th width="50%"><p align="center">With Git Notes</p></th>
  </tr>
  <tr>
    <td align="center"><img src="docs/before.png" width="360" alt="A note without the plugin: the markup is shown as plain text"></td>
    <td align="center"><img src="docs/after.png" width="360" alt="The same note with Git Notes: an image, a callout, links and a task list"></td>
  </tr>
</table>
</div>

KOReader opens `.md` files on its own, but it shows wikilinks, embeds, callouts, `==highlights==` and comments as plain text. Git Notes fixes that when a note is opened and leaves the files themselves unchanged.

## Features

### Reading

- **Links work.** Wikilinks, Markdown links between files and links to headings open the right note at the right place.
- **Formatting.** CommonMark, GitHub Flavored Markdown and the Obsidian extensions are supported: tables, task lists, callouts, `==highlights==`, footnotes and properties. Hidden comments stay hidden.
- **Images and documents.** Images are shown right in the text, and PDF, EPUB, FB2, DjVu and DOCX files open from a link in a note.
- **A note is a book.** Bookmarks, highlights, reading progress and a table of contents built from the headings work as in any book.
- **Reading offline.** Notes are stored on the device, and the network is needed only while synchronizing.

### Synchronization

- **One tap.** Tap **Synchronize all**: new and changed files are downloaded, and files deleted from the repository disappear from the device.
- **A dropped connection does no harm.** A half-downloaded file never replaces a note, and an interrupted synchronization picks up what is left the next time.
- **Direct.** Notes go from GitHub straight to the device. No Git is needed on the device.
- **Any repository.** An Obsidian vault, project documentation, lecture notes or a book. A public repository works right away, a private one needs a read-only token.
- **Several repositories.** Each repository has its own folder, branch and token. Synchronize them all at once or one at a time. Links between files work within one repository.

### Your files

- **Plain files.** Notes are stored on the device as `.md` files with the same structure as in the repository, and the plugin does not change them. KOReader opens them without the plugin too.
- **Bookmarks move along.** Rename a note or move it to another folder without changing its text, and its bookmarks and reading progress are kept.

## How it differs from copying files

| What you get | Copying by hand | Git Notes |
|---|:---:|:---:|
| Updates over Wi-Fi, no cable | ✗ | ✓ |
| Only changed files are updated | ✗ | ✓ |
| Wikilinks and links to headings | ✗ | ✓ |
| Callouts, `==highlights==`, tasks, footnotes | ✗ | ✓ |
| Images embedded with `![[…]]` | ✗ | ✓ |

## Install

KOReader v2026.07.1 or newer is required. The plugin interface is in English and Russian: the language follows the KOReader settings.

1. Download `gitnotes.koplugin.zip` from the [releases page](https://github.com/artengin/gitnotes.koplugin/releases).
2. Unpack the archive into the `plugins` folder inside the KOReader folder on your device. You should get the folder `plugins/gitnotes.koplugin`. If there is no `plugins` folder, create it.
3. Restart KOReader.

Where the KOReader folder is:

| Device | KOReader folder |
|---|---|
| Kindle | `koreader` |
| Kobo | `.adds/koreader` |
| PocketBook | `applications/koreader` |
| Android | `koreader` in the internal storage |
| Linux | `~/.config/koreader` |

To update the plugin, replace the `gitnotes.koplugin` folder with the new version and restart KOReader. To remove the plugin, delete that folder: the notes stay on the device as plain files. If you added tokens, delete their files `settings/gitnotes.*.token` too: they are stored apart from the plugin.

## Setup

Tap the top of the screen to open the KOReader menu, go to the tools tab (the wrench and screwdriver icon) and choose **Git Notes**. It may be on the second page of the tab.

- **Add repository.** Enter the repository as `owner/name`. This is the end of its address: for `github.com/your-name/notes` enter `your-name/notes`. Then confirm or change the name of its folder.
- **Branch.** Every repository has its own menu in **Git Notes**. The branch there is already set to `main`. Change it only if the main branch of your repository has another name, such as `master`.

A public repository needs nothing else.

All notes are stored in one folder, and every repository gets its own subfolder in it. You can change that folder in the same menu, under **Notes folder**. The folder belongs to the plugin: it overwrites and deletes files there to match the repositories, so do not keep your own files in it.

To stop synchronizing a repository, choose **Remove** in its menu. The repository leaves the list, and its notes stay on the device as plain files.

### Token for a private repository

On GitHub, open **Settings → Developer settings → Personal access tokens → Fine-grained tokens**. Generate a token that has access to one specific repository only, with the permission **Contents: Read-only** and an expiration date. See the [GitHub guide](https://docs.github.com/en/authentication/keeping-your-account-and-data-secure/managing-your-personal-access-tokens#creating-a-fine-grained-personal-access-token) for details.

Every repository has its own token. There are two ways to give it to the plugin:

- **On the screen.** In the menu of the repository, open **Token**, type or paste the token and tap **Save**.
- **As a file.** Save the token in a text file named `gitnotes.<folder>.token`, where `<folder>` is the name of the repository folder, and copy it to the `settings` folder inside the KOReader folder on your device. **Status** in the menu of the repository shows the exact file name.

Without a token, GitHub limits the number of requests per hour, and the limit is shared by all devices on your network. With a token there is practically no limit. So if you synchronize often or have several repositories, add a token for a public repository too.

## Usage

1. Turn on Wi-Fi.
2. Tap **Synchronize all**. To synchronize one repository, tap **Synchronize** in its menu. At the end the plugin shows for every repository how many files were downloaded, moved, deleted and skipped.
3. Tap **Open notes folder** and open a note like any book.

<p align="center"><img src="docs/demo.gif" width="360" alt="Synchronizing two repositories, opening a note and following a link to another note"></p>

## What is synchronized

- Notes: `md`.
- Images: `png`, `jpg`, `jpeg`, `gif`, `webp`, `svg`.
- Documents: `pdf`, `epub`, `fb2`, `djvu`, `docx`.
- Pages: `html`, `xhtml`.

Other files are skipped. So are hidden files and folders, whose names start with a dot, and files larger than 100 MB.

## Limitations

- Notes are read-only on the device. Editing is planned for the next version.
- Math formulas and Mermaid diagrams are shown as their source text.

## Security

- The plugin talks only to GitHub and only reads: it cannot change the repository.
- The token is stored on the device as plain text, and the storage of an e-reader is not encrypted. Anyone who connects the device over USB can read the token and the notes. So create the token with the restrictions described above.

## Feedback

Found a bug or have a suggestion? [Open an issue](https://github.com/artengin/gitnotes.koplugin/issues).
