# gitnotes

A KOReader plugin for reading notes from a GitHub repository.

## How it works

1. Your notes live in a GitHub repository, public or private.
2. In the KOReader menu you tap **Sync**. The plugin asks the GitHub REST API for the branch's file list and downloads only new and changed files. Files deleted from the repository are removed from the device too.
3. Notes are saved as they are: the same `.md` files, folders and names as in the repository.
4. **Open notes** shows the folder with the notes. From there you read them in KOReader like any book and follow the links.

KOReader opens `.md` files itself, but its Markdown engine shows wikilinks, embeds, callouts and `%%` comments as plain text. When you open a note, the plugin gives the engine a corrected copy, so links, images and Obsidian markup work. The note file itself stays exactly as it is in the repository.

The plugin only reads the repository and never changes it. Notes can be read without a network connection.

## Which files are synced

- `.md` notes.
- Images (`png`, `jpg`, `jpeg`, `gif`, `webp`, `svg`) are shown inside notes.
- Documents (`pdf`, `epub`, `fb2`, `djvu`, `docx`) are downloaded as they are and open from links in notes.
- HTML files (`html`, `xhtml`) are downloaded as they are.

Other files are not downloaded. Also skipped:
- hidden files and folders, whose names start with a dot;
- files larger than 100 MB, the GitHub API limit.

## How notes are shown

Standard Markdown (CommonMark and GitHub Flavored Markdown) is supported, along with Obsidian's extensions: wikilinks, image embeds, callouts, highlights and comments.

**Links**
- `[[Note]]`, `[[Note|text]]`, `[[folder/Note]]`: the target is matched case-insensitively. When several files match, the one at exactly that path from the repository root wins. Otherwise files whose path starts with the folder of the linking note come first, and the shortest path wins.
- `[text](path.md)`, `[text](<path with spaces.md>)` and reference links `[text][label]`.
- `[[#Heading]]` and `[text](#heading)` lead to a heading in the same note.
- A link to a heading in **another** note opens that note on the page where the heading is.
- A link whose target is missing from the repository or was skipped is shown as plain text.

**Details**
- A single line break is kept as a line break.
- Callouts `> [!note]` are always shown expanded.
- Comments `%%…%%` and `<!-- -->` are hidden.
- An embedded note `![[Note]]` becomes a link; its content is not inlined.
- Math `$…$` and `$$…$$` and mermaid diagrams are shown as text, not rendered.
- HTML inside notes is shown as text, except `<br>`.
- Images from the internet become links: notes are read offline.
- Only `[ ]` and `[x]` are checkboxes; a line such as `- [1] source` stays text.

## Requirements

- KOReader v2026.07.1 or newer.
- A fine-grained GitHub token with access to that repository only and the Contents: Read-only permission.
- Wi-Fi is turned on by hand: the plugin does not turn it on.
- One repository and one branch, with at most 100,000 files, the GitHub API limit.

## Security

- The plugin talks only to `api.github.com` and checks its certificate itself: the HTTPS client built into KOReader v2026.07.1 does not.
- The token is stored on the device as plain text in `settings/gitnotes.token`, and the device storage is not encrypted. Anyone who connects the device over USB can read the token and the downloaded notes. Give the token read-only access to a single repository and an expiration date.

## License

AGPL-3.0, see [LICENSE](LICENSE).
