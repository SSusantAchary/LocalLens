# LocalLens

LocalLens is a native macOS utility that indexes selected local folders and searches documents by keyword and meaning. Apple Vision can index text inside images. Powered by MLX-One.

## Install the development app

Open the ARM64 DMG and drag **LocalLens** onto **Applications**. Open LocalLens and select **Welcome → Try Sample Files** to try keyword search, screenshot OCR, and the PDF preview with bundled examples. Select **Choose Folder** to search your own files. The English model enables semantic search after its verified download.

The [Welcome screenshot](docs/design/screenshots/welcome-light.png) shows the implemented app. The [implementation status](docs/IMPLEMENTATION_STATUS.md) lists the release gates still open.

## Development build

Use an Apple Silicon Mac with macOS 15 or later and a Swift 6 toolchain.

```sh
swift test
swift build -c release
scripts/build-runtime.sh build/python
scripts/package-app.sh "$(swift build -c release --show-bin-path)/LocalLens" build/python build/LocalLens.app
open build/LocalLens.app
```

Choose a folder in the workspace. Filename and keyword search work immediately. In Settings, download the English document model to enable meaning-based search. The app verifies the model's SHA-256 checksums and stores it in Application Support. Control–Option–Space opens the floating search panel by default. Choose another combination in Settings.

The development app bundle uses ad hoc signing. To create and verify a local development disk image, run:

```sh
scripts/package-dmg.sh build/LocalLens.app build/LocalLens-development-arm64.dmg
```

## Verification

```sh
scripts/smoke-search.sh "$(swift build --show-bin-path)/locallens-cli" build/python \
    "$HOME/Library/Application Support/LocalLens/models/5c38ec7c405ec4b44b94cc5a9bb96e735b38267a"
```

The smoke test uses a temporary synthetic corpus and exercises the native MLX worker plus Swift keyword, semantic and hybrid search. [Implementation status](docs/IMPLEMENTATION_STATUS.md) covers qualification and remaining work.

Run the [sample retrieval notebook](notebooks/01_sample_retrieval.ipynb) or use the command-line evaluator:

```sh
python3 scripts/evaluate-retrieval.py "$(swift build --show-bin-path)/locallens-cli" build/python \
    "$HOME/Library/Application Support/LocalLens/models/5c38ec7c405ec4b44b94cc5a9bb96e735b38267a"
```
