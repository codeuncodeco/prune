# Prune

Make images smaller on your Mac. Drop them in, get small ones back, and watch a meadow grow.

Everything happens on your computer. Prune has no accounts, no analytics and no network code.

![Eight images are dragged onto Prune's meadow, then "Prune 8 images" is clicked. Each row fills in with its new size, ending at 77% smaller: 26.7 MB to 6.3 MB, saved to ~/Pictures/Prune.](docs/demo/prune.gif)

## Download

Get **Prune.zip** from the [latest release](https://github.com/codeuncodeco/prune/releases/latest). It needs an Apple Silicon Mac on macOS 14 or later. Prune isn't notarised yet, so the first time you open it, macOS asks: click **Done**, then **Open Anyway** in System Settings → Privacy & Security.

## Use it

Drop images or folders on the window or the Dock icon, press ⌘O, or paste with ⌘V. Then click **Prune**. If you'd rather skip that click, turn on "Start pruning right away" under **More**.

Out of the box, Prune:

- keeps each image's format
- saves to `~/Pictures/Prune`, with dropped folders keeping their structure
- removes location and camera details
- never touches your originals

Change the format, quality or save location at the bottom of the window. **More** (⌥⌘I) has size, file names, private info and recipes. If you change your mind after a run, **Prune again** (⌘R) starts over from the originals.

![The More panel opens, Quality is dragged from 78 to 55, the file name pattern walk-{n:03} is typed, and ⌘R prunes again: 86% smaller.](docs/demo/tweak.gif)

Click an image to compare before and after. Right-click one to give it its own format or quality.

![dawn-pool.jpg opens in the compare view. The before-and-after divider is dragged left and right, then the view zooms in.](docs/demo/compare.gif)

### File names

| Token | Becomes |
|---|---|
| `{name}` | Original name |
| `{n}`, `{n:03}` | 1, or 001 |
| `{date}` | Date taken, or date created |
| `{w}`, `{h}` | Width and height |
| `{format}`, `{folder}` | File format, containing folder |

### Good to know

- A result is never bigger than the original unless you asked for a different format.
- JPEGs already at or below your chosen quality are repacked without changing a pixel.
- Animations and multi-page files are copied, not flattened.
- TIFF, BMP, PSD and RAW files become PNG (flat art, transparency) or JPEG (photos).
- HDR photos come out in standard range, with a badge to tell you.
- With "Replace the original", originals go to the Trash. RAW files are the exception: they always stay, and the result is saved next to them. Prune can't redo replaced images, because macOS doesn't let apps read the Trash.

## Build it

You need an Apple Silicon Mac on macOS 14 or later, [Rust](https://rustup.rs) 1.88+, and Apple's Command Line Tools (`xcode-select --install`). Full Xcode isn't needed.

```sh
scripts/build.sh      # makes dist/Prune.app
```

The app is signed for local use only. macOS may ask again for folder access after a rebuild, and will warn other people who download it.

## Work on it

```
engine/    Rust: JPEG, PNG, WebP and AVIF encoding, metadata removal
app/       Swift: PruneKit (the pipeline), Prune (the app), prune-cli, PruneChecks
scripts/   Build, icon and scripted UI runs
```

```sh
scripts/kit.sh                              # build everything
(cd engine && cargo test --release)         # engine tests
app/.build/release/PruneChecks              # pipeline checks
PRUNE_RAW=photo.arw app/.build/release/PruneChecks   # also check a RAW file of yours
app/.build/release/prune-cli --help         # same pipeline, no window
scripts/rehearse.sh "open /some/folder; idle; shot /tmp/after"   # scripted UI
scripts/demo.sh                             # re-record the demo GIFs and site videos (needs ffmpeg)
```

## Release it

Push a version tag and GitHub Actions builds Prune on Apple Silicon, runs the engine tests and PruneChecks, and publishes a release with `Prune.zip` and its SHA-256.

```sh
git tag v0.2.0 && git push origin v0.2.0
```

The tag sets the version inside the app. The website names the version in three places in `site/index.html` (search for `0.1.0`); update those by hand.

## Website

`site/` is the static site for [prune.codeuncode.com](https://prune.codeuncode.com): plain HTML, Tailwind and Vue from pinned CDN URLs, and the meadow ported from the app (`site/js/meadow.js` draws the same pixels as `MeadowRenderer.swift`). It works without JavaScript.

```sh
node scripts/site/build.mjs     # meadow poster, share images (needs Chrome), sitemaps, _headers
```

Run it after changing a page. It writes `sitemap.xml`, the list on `/sitemap/`, the share images in `site/og/` and the script hashes in `site/_headers`. To deploy on Cloudflare Pages, use `site` as the output folder with no build command.

## Licence

GPL-3.0-or-later, because lossy PNG uses [libimagequant](https://pngquant.org/lib/). Also built on [mozjpeg](https://github.com/mozilla/mozjpeg), [oxipng](https://github.com/oxipng/oxipng), [libwebp](https://chromium.googlesource.com/webm/libwebp) and [ravif](https://github.com/kornelski/cavif-rs).

This software is based in part on the work of the Independent JPEG Group.
