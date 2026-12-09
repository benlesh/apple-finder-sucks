# Saved searches

A saved search is a small JSON file named `Name.afsearch`. The app keeps them in
`~/Library/Application Support/Apple Finder Sucks/Searches/`, and the sidebar lists that folder.
Nothing is added to your own folders.

```json
{
  "afsearch" : 1,
  "name" : "Invoices",
  "query" : "invoice kind:pdf modified:<30d in:~/Documents"
}
```

Only `query` is required. It is the same line you would type in the bar, and it is the part that
stays stable: `jq -r .query Invoices.afsearch` prints it, and `echo '{"query":"todo in:~/Projects"}' > Todo.afsearch`
makes a working file. Folders are written with `~`, so a file still works on another Mac. `view` is
optional display state and may grow new keys.

Opening a saved search runs it again, so the results are always current.

## Opening one from anywhere

- Double-click an `.afsearch` file in Finder, or open it inside the app.
- `open Invoices.afsearch` in Terminal.
- A link: `open 'afs:search?q=invoice%20kind%3Apdf%20in%3A~/Documents'`. The query is
  percent-encoded, with `%20` for spaces. A `+` is a plus sign, not a space.

## Sharing and exporting

From the search's **Share** menu, or by right-clicking a saved search in the sidebar:

- **Copy Link** copies the `afs:search?q=` link.
- **Copy as fd Command** and **Copy as find Command** copy the search as a Terminal command
  (`fd` with `rg` for text inside files, or plain `find` and `grep`). They find nearly the same
  files; the app also skips some system folders and reads at most 2 MB of each file.
- **Export Search** writes an `.afsearch` file anywhere you choose.
- **Export Results as Text** writes one path per line, ready for `xargs`. **Export Results as CSV**
  writes name, path, size in bytes and date modified. Both are a frozen copy of what was found.

Saved searches from earlier versions lived in the app's settings. They move into files the first
time the new version starts.
