# Web Search

Open a bookmark, type a web address, or search Google directly from the Noctalia launcher.

<picture>
  <source media="(prefers-color-scheme: light)" srcset="screenshot-light.png">
  <img src="screenshot.png" width="560" alt="Favorite websites in the Noctalia launcher">
</picture>

[Dark theme](screenshot.png) · [Light theme](screenshot-light.png) · [Watch a bookmark search](demo.gif)

## Plugin

| Field | Value |
| --- | --- |
| ID | `notfinaldev/web-search` |
| Entries | Launcher provider: `search` |
| Launcher Prefix | `/web` |

## Requirements

Install `xdg-open` on `PATH` to open links in the default browser. ImageMagick (`magick` or `convert`) is optional and enables automatic favicon trimming and padding.

## Usage

| Type | First result |
| --- | --- |
| `/web` | Most recently opened bookmark, or the first configured site |
| `/web github` | GitHub |
| `/web git` | GitHub or GitLab, most recently opened first |
| `/web github actions tutorial` | Search Google for “github actions tutorial” |
| `/web example.com` | Open example.com over HTTPS |

Exact bookmark matches rank above prefixes. Both appear before Google; weaker fuzzy matches follow it. Ties use the most recent activation, then the order in **Websites**. Select a result to open it in your default browser.

Enter a domain with an optional path, or a full `http://` or `https://` URL. A matching bookmark replaces the separate open action. Other schemes, embedded credentials and addresses containing whitespace are not opened directly.

## Settings

| Setting | Type | Default | Description |
| --- | --- | --- | --- |
| `links` | `string_list` | GitHub, GitLab, Codeberg, Reddit, YouTube, Gmail | Websites displayed by `/web`. Use `Name\|https://example.com` with a non-empty name and a valid HTTP(S) URL. |

## Notes

- Matching bookmarks use cached icons from `cache/favicons/`. For GitHub, Codeberg, and Gmail the plugin first requests high-resolution artwork from `github.githubassets.com`, `codeberg.org`, and `www.gstatic.com`, respectively. Other domains, the Google action, and failed publisher requests use Google's favicon service. Only bookmark domains are sent, never typed addresses, paths, or search terms. With ImageMagick, each icon fits inside a 112px square centered on a transparent 128px canvas.
- Each activated configured website updates `cache/mru.txt`. It is a local last-use ledger containing one `used <sequence>|<url>` line for each opened configured URL; higher sequence numbers are more recent.
- Only bookmark activations update the ledger. Google searches use Noctalia's URL encoder and open `https://www.google.com/search?q=...` through `xdg-open`.
