<div align="center">

<img src="docs/logo.png" alt="LocalLens" width="120">

# LocalLens

**Find anything. Understand everything. Stay local.**

Search the files on your Mac by what's in them: documents, PDFs, screenshots, recordings, videos and code.
Keyword and meaning, in one query. On-device, powered by [MLX-One](https://github.com/SSusantAchary/mlx-one).

[**Download for Mac**](../../releases/latest) · **100% Local** · **100% Free**

[![Platform](https://img.shields.io/badge/macOS%2015%2B-Apple%20Silicon-1f2328?logo=apple&logoColor=white)](#install)
[![Swift](https://img.shields.io/badge/Swift-6.0-F05138?logo=swift&logoColor=white)](Package.swift)
[![Runtime](https://img.shields.io/badge/runtime-MLX--One%20%C2%B7%20Metal-6f7fd6)](https://github.com/SSusantAchary/mlx-one)
[![License](https://img.shields.io/badge/license-Apache--2.0-4b5563)](LICENSE)
[![On-device](https://img.shields.io/badge/inference-100%25%20on--device-191b20)](#private)

<img src="docs/demo.gif" alt="LocalLens demo: search by meaning, open a cited PDF page, and extract a table" width="100%">

<sub><a href="docs/demo.mp4">Watch the 28-second demo</a></sub>

</div>

LocalLens indexes the folders you choose and answers with the file, the page, or the moment. Type `invoice march` and get the PDF page. Type `where they explain attention` and get the lecture minute. Type `retry with backoff` and get the function. Exact strings still match exactly, so error codes, invoice numbers and identifiers never get lost in the embedding.

It is a real Mac app: SwiftUI and AppKit, Apple's own readers, a private helper process for inference, and a single SQLite file for the index. The model is 134 MB and downloads once. Everything after that runs offline.

## What you can find

- `invoice march` opens the PDF at the matching page
- `where they explain attention` jumps to that minute of the lecture
- `retry with backoff` finds the function, whatever it is called
- `payment declined` finds the screenshot by the text inside it
- `quarterly revenue` finds the table and copies it as tab-separated rows
- `type:pdf after:2026-01-01` narrows by kind and date
- Exact words count too: invoice numbers, error codes and names are matched as written

## Private

- Indexing and inference run on your Mac. The helper process talks to the app over a private pipe.
- The only outbound request is the model download, and every file is checked against a pinned SHA-256 before use.
- No account, no telemetry, no sync, no crash reporting.
- The index lives in Application Support and can be cleared from Settings.
- Release verification includes a network-denied search run against the mounted image.

## Install

> **Note**
>
> LocalLens is published only here, on this repository's Releases page. Other sites offering LocalLens aren't the project's; don't download from them.

**1. Download the DMG.** Get `LocalLens-0.3.1-macOS-arm64.dmg` from [Releases](../../releases/latest).

**2. Drag LocalLens to Applications.** Open the image and drag the app onto the Applications folder.

<img src="docs/install/1-dmg.png" alt="LocalLens DMG window with LocalLens and Applications" width="720">

**3. Open LocalLens.** Launch it from Applications. On first launch, choose **Try Sample Files** to search the bundled demo, or **Choose Folder** to index your own.

<img src="docs/install/2-welcome.png" alt="LocalLens Welcome dashboard" width="720">

**4. Search.** Keyword results appear immediately. Semantic search turns on after the 134 MB English model downloads and verifies.

<img src="docs/install/3-samples.png" alt="LocalLens search results with a PDF preview" width="720">

Requirements: Apple Silicon Mac, macOS 15 or later.

## Using it

| Action | Shortcut |
| --- | --- |
| Open the floating search panel | `⌃⌥Space` (configurable) |
| Open the full workspace | `⌘K` |
| Move through results | `↑` `↓` |
| Open the selected result | `↩` |
| Close the panel | `esc` |

Search syntax:

| Query | Meaning |
| --- | --- |
| `attention mechanism` | Hybrid keyword + meaning |
| `"payment declined"` | Exact phrase |
| `type:pdf budget` | PDFs only |
| `type:code retry backoff` | Source files only |
| `folder:notes roadmap` | One indexed source |
| `after:2026-01-01 before:2026-03-31` | Modified in a date window |

## What it reads

| Kind | Formats | How |
| --- | --- | --- |
| Documents | `txt` `md` `markdown` `rtf` `pdf` | Native text readers, PDFKit page by page |
| Data | `csv` `tsv` `json` `yaml` `yml` | Text extraction |
| Code | `swift` `py` `js` `ts` `go` `rs` `c` `cpp` `h` `java` `kt` `rb` `sh` `sql` | Text extraction |
| Images | `png` `jpg` `jpeg` `heic` `heif` `tif` `tiff` `webp` | Apple Vision OCR |
| Audio | `mp3` `m4a` `wav` `aac` `flac` `aiff` `aif` | SRT/VTT captions |
| Video | `mp4` `mov` `m4v` `avi` `mkv` | SRT/VTT captions |

Bounded by design: 12 MiB per file, 1,000 PDF pages, 60 OCR pages per PDF, a 3,072-pixel OCR edge, and 4 MiB of captions. Folders such as `node_modules`, `vendor`, `DerivedData`, `__pycache__` and `build` are skipped. Symlinks are not followed.

## How it works

```mermaid
flowchart LR
    UI["SwiftUI workspace<br/>AppKit search panel"] --> Kit["LocalLensKit"]
    CLI["locallens-cli"] --> Kit
    Kit --> Readers["Folder scan<br/>PDFKit · Vision · text readers"]
    Kit --> DB[("SQLite + FTS5<br/>text, pages, vectors")]
    Kit --> Rank["Accelerate scoring<br/>rank fusion"]
    Kit --> Worker["Private pipe worker"]
    Worker --> MLX["MLX-One<br/>Metal"]
    MLX --> Model["BGE-small-en-v1.5<br/>384-d · 134 MB"]
```

Indexing reads only the folders you authorize, writes text and page metadata to SQLite, and stores vectors tagged with their model space. A worker failure or a model change never invalidates exact search. Queries run lexical and semantic channels, fuse their ranks, and group page matches into one file result while keeping the best page.

## Build from source

Requires an Apple Silicon Mac with macOS 15+, Xcode 16 or later, and a Swift 6 toolchain.

```sh
swift test
swift build -c release

scripts/build-runtime.sh build/python
scripts/package-app.sh "$(swift build -c release --show-bin-path)/LocalLens" \
    build/python build/LocalLens.app
open build/LocalLens.app
```

Package a development disk image:

```sh
scripts/package-dmg.sh build/LocalLens.app build/LocalLens-0.3.1-macOS-arm64.dmg
```

The CLI shares the engine with the app:

```sh
locallens-cli doctor
locallens-cli index ~/Documents --keyword-only
locallens-cli search "quarterly revenue" --hybrid
locallens-cli related ~/Documents/report.pdf
```

## Limits

Working today: text and PDF search, page citations, PDF Q&A, table extraction, OCR, media captions, related files, filters and the CLI.

Open: Office formats, direct image similarity, audio/video transcription without captions, reranking, multilingual embeddings and clean-machine install testing. The full plan is in [docs/plan.md](docs/plan.md).

## License

[Apache 2.0](LICENSE). LocalLens is an independent project. It is powered by [MLX-One](https://github.com/SSusantAchary/mlx-one) and [MLX](https://github.com/ml-explore/mlx), and uses [BGE-small-en-v1.5](https://huggingface.co/BAAI/bge-small-en-v1.5) (MIT). Third-party notices are in [docs/THIRD_PARTY_LICENSES.md](docs/THIRD_PARTY_LICENSES.md).

<div align="center">

**LocalLens — Find anything. Understand everything. Stay local.**

</div>
