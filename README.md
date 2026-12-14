# Font store (KOReader plugin)

Browse fonts on your e-reader and download them with one tap:

- **Nico Verbruggen's e-reader fonts**: the [ebook-fonts](https://github.com/nicoverbruggen/ebook-fonts)
  collection by the author of Kobalt (Libron, Readerly, Cartisse, NV Garamond and 40 more),
  tuned for e-ink, in his **relaxed (R) builds** that he recommends for KOReader. Core (9)
  and Extra (35) collections from the latest release, plus **his own typefaces** at their
  newest versions: Amaron R, Libron R and Amaron Text (which has no R build).
- **About 1,900 Google Fonts**

- Browse by **Serif, Sans serif, Display, Handwriting, Monospace**, or **Search** by name
- Installed fonts get a ✓. Tap an installed font to delete it
- Shows the download size before downloading
- Fonts appear in KOReader's font menu after a restart (it offers to restart for you)
- Can be bound to a gesture: *Font store* under General actions

Open it from the top menu: **Tools → More tools → Font store**.

## Where fonts go

On Kobo: `/mnt/onboard/fonts/<Family>/` (Kobo's own font folder, which survives KOReader
reinstalls). Elsewhere: `koreader/fonts/<Family>/`.

## Where fonts come from

- Nico Verbruggen's fonts: the relaxed builds from the latest
  [ebook-fonts release](https://github.com/nicoverbruggen/ebook-fonts/releases) (35% line height,
  family names end in " R"). They ship as one zip per collection (Core 5 MB, Extra 20 MB): the
  first font from a collection downloads its zip once, and it is kept in
  `koreader/cache/fontstore` so the rest install instantly. List refreshed weekly. All OFL or similar;
  please star or [sponsor](https://nicoverbruggen.be/sponsor) his work if you use them.
- Font list: the [Fontsource API](https://fontsource.org/docs/api) (Google Fonts only), cached for 30 days.
- Font files: the official [google/fonts](https://github.com/google/fonts) repository, unmodified.
  Most fonts are open licenses (OFL / Apache / UFL), and the license is in that repo.

Many Google Fonts are *variable fonts* (one file, all weights). KOReader 2026.07+ uses
their real weights; older versions use the regular weight and fake bold.

GitHub allows 60 lookups per hour without an account (one per font you open), which is plenty
for normal use.

## Install

- **Plugin store (AppStore):** Plugins tab → gear → Install plugin from URL → owner `VeryRandomness`, repository `fontstore.koplugin`
- **By hand:** copy this folder to `.adds/koreader/plugins/fontstore.koplugin` and restart KOReader.

## Test

`luajit spec/selfcheck.lua`
