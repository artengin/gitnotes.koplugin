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

A [KOReader](https://koreader.rocks) plugin that syncs notes from GitHub repositories to your e-reader. Links between notes work, images are in place, and the formatting looks the way you meant it. You can also edit notes on the device, and the changes go back to GitHub.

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

### Editing

- **Edit on the device.** Fix a typo or add a paragraph in the built-in KOReader text editor. The change goes to GitHub with the next synchronization.
- **New notes and deletion.** Create a note in any folder of a repository or delete one you no longer need.
- **Editing offline.** Changes wait on the device until the next synchronization. **Unsent changes** shows what is waiting and lets you cancel a change.
- **Changes on both sides.** If a note was changed on the device and on GitHub in different places, both changes are kept. If they touch the same place, the plugin asks which version to keep.

### Synchronization

- **One tap.** Tap **Synchronize all**: your changes are sent, new and changed files are downloaded, and files deleted from the repository disappear from the device.
- **A dropped connection does no harm.** A half-downloaded file never replaces a note, and an interrupted synchronization picks up what is left the next time.
- **Direct.** Notes go straight between GitHub and the device. No Git is needed on the device.
- **Any repository.** An Obsidian vault, project documentation, lecture notes or a book. A public repository can be read right away. A private repository needs a token, and so does sending changes.
- **Several repositories.** Each repository has its own folder, branch and token. Synchronize them all at once or one at a time. Links between files work within one repository.

### Your files

- **Plain files.** Notes are stored on the device as `.md` files with the same structure as in the repository. KOReader opens them without the plugin too.
- **Bookmarks move along.** Rename a note or move it to another folder without changing its text, and its bookmarks and reading progress are kept.

## How it differs from copying files

| What you get | Copying by hand | Git Notes |
|---|:---:|:---:|
| Updates over Wi-Fi, no cable | ✗ | ✓ |
| Only changed files are updated | ✗ | ✓ |
| Wikilinks and links to headings | ✗ | ✓ |
| Callouts, `==highlights==`, tasks, footnotes | ✗ | ✓ |
| Images embedded with `![[…]]` | ✗ | ✓ |
| Edits made on the device go back to GitHub | ✗ | ✓ |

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

To read a public repository, nothing else is needed.

All notes are stored in one folder, and every repository gets its own subfolder in it. You can change that folder in the same menu, under **Notes folder**. The folder belongs to the plugin: it overwrites and deletes files there to match the repositories, so do not keep your own files in it.

To stop synchronizing a repository, choose **Remove** in its menu. The repository leaves the list, and its notes stay on the device as plain files.

### Token

A token is needed for a private repository and for sending changes from the device.

On GitHub, open **Settings → Developer settings → Personal access tokens → Fine-grained tokens**. Generate a token that has access to one specific repository only, with an expiration date and with the permission **Contents: Read-only** to read notes, or **Contents: Read and write** to send changes too. Without the write permission the plugin still downloads notes, and your changes wait on the device. See the [GitHub guide](https://docs.github.com/en/authentication/keeping-your-account-and-data-secure/managing-your-personal-access-tokens#creating-a-fine-grained-personal-access-token) for details.

Every repository has its own token. There are two ways to give it to the plugin:

- **On the screen.** In the menu of the repository, open **Token**, type or paste the token and tap **Save**.
- **As a file.** Save the token in a text file named `gitnotes.<folder>.token`, where `<folder>` is the name of the repository folder, and copy it to the `settings` folder inside the KOReader folder on your device. **Status** in the menu of the repository shows the exact file name.

A public repository usually needs no token for reading. Add one to send changes, or if the plugin says that the GitHub request limit is reached.

## Usage

1. Turn on Wi-Fi.
2. Tap **Synchronize all**. To synchronize one repository, tap **Synchronize** in its menu. At the end the plugin shows for every repository how many files were sent, downloaded, moved, deleted and skipped.
3. Tap **Open notes folder** and open a note like any book.

<p align="center"><img src="docs/demo.gif" width="360" alt="Synchronizing two repositories, opening a note and following a link to another note"></p>

### Editing notes

- **Edit.** Open a note and choose **Edit note** in the **Git Notes** menu, or long-press the note in the file manager.
- **Create.** Choose **New note** in the **Git Notes** menu, or long-press a folder of a repository.
- **Delete.** **Delete note** is in the same places as **Edit note**. The delete button that KOReader shows at the end of a note does the same.
- **Send.** Synchronize: your changes go to GitHub first, then new files are downloaded.
- **Cancel.** **Unsent changes** in the menu of a repository lists what was not sent yet. Tap a change to cancel it: the next synchronization brings back the version from GitHub. A cancelled new note is deleted from the device.

## What is synchronized

- Notes: `md`.
- Images: `png`, `jpg`, `jpeg`, `gif`, `webp`, `svg`.
- Documents: `pdf`, `epub`, `fb2`, `djvu`, `docx`.
- Pages: `html`, `xhtml`.

Other files are skipped. So are hidden files and folders, whose names start with a dot, and files larger than 100 MB.

## Limitations

- Only `.md` notes can be edited. Deleting, renaming or moving a file in the KOReader file manager is not sent to GitHub: to delete a note, use **Delete note**.
- Math formulas and Mermaid diagrams are shown as their source text.

## Security

- The plugin talks only to GitHub. It changes a repository only to send what you edited, created or deleted on the device, and only with a token that allows writing.
- The token is stored on the device as plain text, and the storage of an e-reader is not encrypted. Anyone who connects the device over USB can read the token and the notes. So create the token with the restrictions described above.

## Feedback

Found a bug or have a suggestion? [Open an issue](https://github.com/artengin/gitnotes.koplugin/issues).
