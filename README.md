# digup.blood

A rewrite of [DigUp](../DigUp) in [Blood](https://github.com/anomalyco/blood) 0.0.26,
built for a smaller binary and faster local multimodal search. macOS Apple Silicon first.

## Status (milestone 1 in progress)

Core engine CLI with text embeddings and hybrid search:

- `digup index <folder>... [--db PATH] [--code] [--include-datasets] [--model PATH] [--mmproj PATH] [--no-embed]` —
  crawl (DigUp's rules, project markers, datasets), extract text (txt/md/typ, html, rtf,
  docx/odt, xlsx/ods, pptx/odp, pdf), chunk, write SQLite. Chunks with prose get an
  EmbeddingGemma 2 vector stored as f16 in `segments.vec` (`document` prompt with the file
  stem as title). PDFs use the pure-Blood `pdf` package for raw text extraction
  (FlateDecode, single-byte fonts; encrypted docs and Type0/ToUnicode fonts are skipped) and
  store `.page` segments; pages with fewer than `min_page_text` characters per page (scans,
  slides, image-only PDFs, or docs the text parser rejects) are rendered at 1400 px with
  CoreGraphics, embedded as `.page_image` vectors (budget 280, `loc` = page number) and OCR'd
  with Vision into `.ocr` text segments (loc = page number). PNG and baseline JPEG screenshots/photos use the built-in codecs;
  progressive JPEG, indexed/interlaced/16-bit PNG, GIF, WebP, BMP, TIFF, QOI, PPM and TGA fall
  back to the pure-Blood `image` package; SVG is rendered with the pure-Blood `svg` package
  (fitted inside the size cap, composited on white), ICO and JXL (JPEG XL) go through ImageIO.
  Images are embedded with the gemma4v vision tower +
  `--mmproj` (auto-found next to the text model as `mmproj-embeddinggemma-2-Q8_0.gguf`):
  long side capped at 1536 px (screenshots, budget 280) or 1024 px (photos, budget 140), short
  side >= 256 px, stored as an `.image` segment with modality `image` plus a keyword-searchable
  `.name` segment. HEIC/HEIF/AVIF/JP2/JXL and camera RAW (CR2/NEF/ARW/DNG/RAF/ORF/RW2) plus
  EXIF orientation go through macOS ImageIO (thumbnail with transform, capped at the same long
  side).
  Screenshots get OCR through Vision as an `.ocr` text segment for keyword search (no vector,
  matching DigUp). WAV (PCM/float) and FLAC audio files are decoded in pure Blood; MP3/M4A/M4B/
  AAC/AIFF/AIF/CAF go through macOS AudioToolbox, with an ffmpeg fallback (also used for
  OGG/OGA/Opus/WMA/AMR/MKA and whenever AudioToolbox is unavailable) into 16 kHz mono f32.
  Audio is cut into 30 s windows every 25 s (RMS > 0.003, tail >= 2 s), embedded with the
  gemma4a audio tower and stored as `.audio` segments (modality `audio`, `loc`/`loc_end` in
  seconds). Videos (MP4/MOV/MKV/WebM/AVI and the other video extensions) sample frames every
  `frame_interval` seconds (3 s) through ffmpeg (PNG stream, 8x8 average-hash dedup within 4
  bits), embed each kept frame with the vision tower (budget 70) as `.frame` segments
  (`loc`/`loc_end` seconds), and embed the soundtrack's audio windows as `.audio` segments.
- `digup search <query...> [--db PATH] [-n N] [--model PATH] [--no-embed]` — hybrid search:
  semantic z-score (zGate 2.0) + keyword coverage, lookup/kind boosts, per DigUp's `Searcher`
  (wordWeight 2.0, code 1.0). Falls back to FTS5 keywords only (`--no-embed` or no model).
  The model defaults to `$DIGUP_MODELS/embeddinggemma-2-Q8_0.gguf` then
  `~/Library/Application Support/DigUp/Models/embeddinggemma-2-Q8_0.gguf`.
- Store schema follows DigUp's `IndexStore` tables (`meta`, `files`, `segments`, `fts`);
  schema 6 prepares FTS text with `fts_text`, storing unspaced scripts (Chinese, Japanese,
  Korean, Thai, Lao, Myanmar, Khmer) one character per token and turning their queries into
  adjacent phrases, so a word inside a run of characters matches anywhere. Existing v5
  indexes migrate in place on open. `bsqlite` is Pure Blood SQLite (FTS5 without `UNINDEXED`
  columns).
- **Multilingual keyword search**: Unicode-aware letter/number classification (with combining
  marks kept inside words, so Bengali vowel signs, Devanagari matras, Thai tone marks and
  Arabic harakat do not split a word); prefix matching for inflecting scripts (Indic, Arabic);
  one-character Chinese/Japanese/Korean/Thai terms kept instead of dropped as too short;
  prose detection counts unspaced characters as words so CJK/Thai text also gets vectors; and
  `\uXXXX` surrogate pairs in notebooks decode to real scalars. Emoji are separators in the
  FTS tokenizer, so an emoji-only query matches nothing.
- **Code search** (`--code`): reads source files, repo docs and settings as stretches of whole
  lines (natural breaks at block starts / blank lines, repo-relative title, generated/minified/
  key files skipped), stores line spans and summaries in `code.sqlite` beside the main DB.
  `digup search "code: ..."` routes to it with the `code retrieval` prompt, identifier
  phrase matching (snake_case / camelCase / dotted), `codeWordWeight` 1.0, and definition-line
  focus (definers, C-style definitions, declarations) shown as `lines A-B line N`.
  Notebooks (`.ipynb`) are read via a light JSON scan of code/markdown cell sources.
- **Native GUI** (`digupui`, built with the [zrowui](https://github.com/StringNick/zrowui)
  framework, `zrowui_ui` 0.4.0): a Raycast-style launcher for local files in a compact
  920x580 window — one command bar (brand mark + search field + model-status dot + Settings),
  debounced live search as you type (140 ms), kind scope chips, a keyboard-driven result list
  with thumbnails and kind badges, a preview/detail pane with Open / Reveal in Finder, and a
  footer with status, count and shortcut hints. Styled after the Blood language site — warm
  near-black ground, bone ink, crimson accents, square corners and monospace type — with
  pixel-art touches (a 7x7 pixel blood-drop logo with a heartbeat pulse, pixel kind badges,
  dither rules, a pixel download progress bar) and animated pixel "blood flow" veins along
  the top and bottom edges plus a pulsing accent on the selected row. A Settings page manages the folders DigUp
  indexes (in-app folder browser, remove, Index now, optional code index) and the models
  (installed/missing status, one-click download of the two pinned Hugging Face Q8_0 files with
  progress, reload, reveal). Slow work runs beside the interface on a `zrowui_lane` worker:
  the EmbeddingGemma 2 text model + dequantized f32 cache are loaded once and stay resident
  in the worker for the life of the window (~70 ms/query in release after load), and previews
  render there too through `src/preview.blood`.

### EmbeddingGemma 2 text model (ported, verified)

`src/embed_gguf.blood`, `src/embed_tokenizer.blood`, `src/embed_gemma.blood`,
`src/embed_cache.blood` implement the `gemma-embedding2` text model in pure Blood: GGUF
metadata/tensors, gemma4 BPE tokenizer (token-for-token equal to a llama.cpp-style reference),
Q8_0/BF16 weights cached once as f32, NEOX RoPE, non-causal attention with symmetric 1024
sliding window every 6th layer, GEGLU FFN, per-layer embeddings, 512 -> 768 output projection,
mean pooling and L2 normalization. Matrix multiplies and attention run in parallel over tokens
on `std.tasks.PoolTasks` threads.

`gemmatool check` compares vectors with llama.cpp b11461 reference vectors
(`DigUp/Tests/LlamaRuntimeTests/Reference/vectors.json`); all five pass at cosine >= 0.999:

| text | tokens | cosine |
|---|---:|---:|
| query | 12 | 0.99999982 |
| query-bn | 13 | 0.99999976 |
| query-ar | 15 | 1.00000036 |
| document | 38 | 0.99999946 |
| document-long | 2039 | 0.99999964 |

### EmbeddingGemma 2 vision encoder (gemma4v, ported, verified)

`src/embed_mmproj.blood` and `src/embed_image.blood` port the `gemma4v` vision tower from
`mmproj-embeddinggemma-2-Q8_0.gguf`: PNG decode (8-bit RGB/RGBA, non-interlaced), Pillow-compatible
bicubic resize with the image-sizing soft-token budget (sides rounded to multiples of 48 px,
`target_size` matching DigUp `ImageSizing.swift`), patchify with `2*p - 1` normalization,
16-layer ViT (RMSNorm, Q/K per-head RMSNorm over 64 dims, 2D NEOX RoPE base 100, non-causal
attention with scale 1.0, GEGLU FFN, post norms), 3x3 average pooling scaled by `sqrt(768)`,
ungated RMSNorm and the `mm.input_projection` to 512 dims. Image sequences are framed as
`<bos> <|image> [soft tokens] <image|> <eos>` like `mtmd`. The vision weight cache holds only
`v.*` and `mm.input_projection` tensors (the `v.patch_embd.weight` F32 matrix included).

`src/embed_jpeg.blood` adds a pure Blood baseline JPEG decoder: DQT/DHT/SOF0/SOF1/DRI/SOS
parsing, canonical Huffman, direct 2D IDCT, libjpeg-style 3:1 triangle upsampling for 4:2:0
and BT.601 YCbCr -> RGB. Against Pillow's decode of `photo.jpg`, 99.9% of channel values are
identical (max diff 4, mean 0.096). `decode_image_rgb` sniffs the PNG/JPEG signature and
`prepare_image` applies the same long-side / short-side sizing to both formats.

`gemmatool imgcheck` compares against the llama.cpp b11461 image references (PNG and JPEG):

| image | format | budget | soft tokens | cosine | time (release) |
|---|---|---:|---:|---:|---:|
| screen-280 | PNG | 280 | 273 | 0.99987370 | 14.6 s |
| photo-140 | JPEG | 140 | 130 | 0.99973816 | 5.96 s |
| frame-70 | JPEG | 70 | 63 | 0.99943173 | 2.58 s |

`gemmatool imgprep <image.png|jpg> <budget> <out.rgb> [orig]` writes the resized RGB8 (or raw
decoded RGB when `orig` is passed) for Pillow cross-checks.

### EmbeddingGemma 2 audio encoder (gemma4a, ported, verified)

`src/embed_audio.blood` ports the `gemma4a` audio Conformer from
`mmproj-embeddinggemma-2-Q8_0.gguf`: WAV decoding (8/16/24/32-bit PCM, 32-bit float, any
channel count, 16 kHz mono) and FLAC via the `flac` package, then the mtmd gemma4a front end:
HTK 128-bin mel filterbank (fmin 0, fmax 8000, no area norm), 512-point DFT over a 320-sample
periodic Hann window (hop 160) with magnitude spectra and `ln(max(x, 0.001))`; the subsampling
stack (two 3x3 stride-2 convs + channel LayerNorm + ReLU, flattened to 1024 features, F32 input
projection); 12 Conformer layers with dual half-step FFNs (SiLU, post RMSNorm, residual 0.5),
chunked local attention (chunk 12, context 24, sinusoidal RPE 13 positions, tanh softcap 50,
per-dim Q scale), causal depthwise conv (kernel 5) with GLU, all ClippableLinear weights
clamped from the model's F32 clamp tensors; output projection 1024 -> 1536 + bias, RMSNorm
without weight, and the `mm.a.input_projection` 1536 -> 512. Audio sequences are framed as
`<bos> <|audio> [soft tokens] <audio|> <eos>`. The audio weight cache holds only `a.blk.*`,
`a.pre_encode.out.weight`, `mm.a.input_projection.weight` (Q8_0 dequantized) and the F32
`a.input_projection.weight`.

`gemmatool audiocheck` compares against the llama.cpp b11461 reference (`speech.wav`, 4 s,
100 soft tokens):

| audio | soft tokens | cosine | time (release) |
|---|---:|---:|---:|
| speech | 100 | 0.99999958 | 2.18 s |

`gemmatool audiotokens` and `gemmatool softcheck` dump/check intermediate soft-token rows.

### macOS framework bridge (native/macos_media.m)

`src/platform.blood` binds three C symbols compiled from `native/macos_media.m` (Obj-C ARC,
linked frameworks Foundation, Vision, ImageIO, CoreGraphics, AudioToolbox):

- `blood_digup_ocr`: VNRecognizeTextRequest (accurate, language correction, automatic language
  detection) over CGImageSource; results joined by newlines.
- `blood_digup_imageio_decode`: CGImageSource thumbnail with transform (EXIF orientation) and
  max-pixel cap, drawn into an sRGB RGB8 buffer; verified on `photo.jpg` 1024x768 (mean channel
  difference 0.21 vs Pillow).
- `blood_digup_audio_wav`: ExtAudioFile to 16 kHz mono signed 16-bit PCM wrapped as an in-memory
  WAV, then decoded by the in-tree WAV reader.
- `blood_digup_pdf_page_count` / `blood_digup_pdf_render_page`: CGPDFDocument + CGBitmapContext
  page rasterization on white at up to 1400 px on the long side (rotation-aware; verified on a
  200x200 text page rendered at 600x600 with 906 text pixels and on a PIL image-only PDF).
- `blood_digup_ocr_rgb`: Vision OCR directly on packed RGB8 pixels (used for rendered PDF pages).

- `ffmpeg_audio` / `ffmpeg_video_frames` (in `src/platform.blood`): run `ffmpeg` through
  `std.sys.run_bytes` and read binary stdout directly — `-f f32le` 16 kHz mono samples and
  `-f image2pipe -c:v png` frames split on the PNG signature — so no temporary files are needed.

All functions use a two-call probe pattern (an empty output buffer returns the required byte
count) so Blood never handles raw pointers. `gemmatool ocr <image>`, `gemmatool imgio <in> <max> <out.rgb>`
and `gemmatool pdfpage <pdf> <page> <max> <out.rgb>` exercise the bridge directly. Note: in the project's sandboxed build shell Vision (ANE cache) and
AudioToolbox decoders are blocked by the sandbox, so OCR and MP3/AAC decoding degrade cleanly
(empty OCR, skipped audio) there; ImageIO decoding was verified in that environment.

### Performance (Apple Silicon, CPU SIMD + PoolTasks)

Release builds (`blood build --release`) are the fast path; dev builds are 5-7x slower on
the same code:

| workload | dev build | release build |
|---|---:|---:|
| text query (12 tokens) | 0.35 s | 0.068 s |
| text document (38 tokens) | 1.04 s | 0.179 s |
| text document-long (2039 tokens) | 66.6 s | 9.9 s |
| image screen-280 (2457 patches -> 273 soft tokens) | 69.8 s | 14.6 s |
| image photo-140 (130 soft tokens) | - | 5.96 s |
| image frame-70 (63 soft tokens) | - | 2.58 s |
| audio speech (100 soft tokens + text forward) | - | 2.18 s |

- Binary size: `digup` release 4.8 MB, `gemmatool` release 669 KB (dev builds 16 MB / 6.1 MB).
- CLI: indexing one 1440x900 PNG screenshot takes ~16.8 s in release and a 1024x768 JPEG
  photo ~7.6 s (includes loading the 310 MB text model + 554 MB mmproj and building the f32
  caches); keyword search on the image index 0.3 s. A 4 s WAV/FLAC audio file indexes in
  ~3.7-4 s; a PDF + WebP pair in ~8 s; FLAC + progressive JPEG in ~10 s; a one-page scanned
  PDF ~15.6 s; a 4 s video with sound + an MP3 in ~8.5 s (frames + audio windows). Text-only
  indexing of the 3-file sample takes 6.5 s (dev).
- Next steps: a CLI-side resident helper process (the GUI now keeps the model/cache resident in
  its own worker), Metal GPU kernels, and caching the vision projection per file mtime.

Document extractors (ported): `src/office.blood` reads Office Open XML / OpenDocument
archives with a minimal built-in ZIP reader (stored + raw deflate) and an XML event scanner:
docx/odt paragraphs, xlsx/ods sheets (name + rows, shared strings), pptx/odp slides with
notes; RTF strips control words with Windows-1252 escapes. Encrypted OLE documents fail as
password-protected.

Not yet ported (large architectural work):
1. GUI parity extras: folder onboarding and settings (the search window now embeds queries with
   a resident model and shows image/PDF/video thumbnail previews).
2. CLI-side resident model/cache helper process (avoid reloading per CLI run) and Metal GPU
   kernels.

## Native GUI (digupui / zrowui)

`src/digupui.blood` is a Raycast-style file launcher built on the zrowui framework
(`zrowui_ui`, `zrowui_lane`, `zrowui_host`, pinned in `package.lock`). The window is a
declarative `Windows<Win, Msg>` state:

- **Command bar**: brand mark + `DigUp` wordmark, the search field (autofocused), a model-status
  dot (`model ready` / `model loading` / `words only`) and a `Settings` button (`Meta+,`).
- **Live search**: typing schedules a 140 ms debounce alarm on the host desk (`Desk.after`);
  when it fires the query is embedded and searched without pressing a button. Previous
  results stay visible until the new ones arrive; results are applied only when their
  sequence matches the latest search. Clearing the query clears the list.
- **Scope chips**: compact pill chips for All / Doc / Image / Audio / Video / Code; selecting
  one filters the list and jumps the selection to the first visible hit.
- **Result list**: 340 pt panel with keyed, scrollable rows — selected rows show an accent
  bar and tinted background; each row has a 40 pt thumbnail (or kind glyph), file name, kind
  badge, meta line (z/cos or bm25, code lines/focus) and a one-line excerpt. Up/Down skips
  filtered-out rows; click selects.
- **Preview pane**: hero preview image fitted to 460x190 (or a "Rendering preview…" / error
  placeholder), then name + kind badge, path, meta, divider, excerpt and `Open` /
  `Reveal in Finder` actions.
- **Keyboard**: `Enter` opens the highlighted result when the list is fresh for the query,
  otherwise forces an immediate search; `Meta+Enter` reveals it in Finder; `ArrowUp` /
  `ArrowDown` move the selection; `Escape` closes the folder picker, then Settings, then
  clears the query, then quits; `Meta+,` toggles Settings. The footer shows status text,
  `N / M` count and shortcut hints.
- **States**: empty launcher prompt ("Search your files"), "Searching…", "No matches for
  <query>", and a "Preview" empty state.

### Settings page

The Settings modal (`Settings` button or `Meta+,`) has three sections:

- **Search folders**: the list of directories to index, persisted in `~/.digup/gui.conf`
  (`root=...` lines plus `code=0|1`). `Add folder…` opens an in-app folder picker modal with
  an editable path field (`Go` / Enter), `Up`, a scrollable list of visible subdirectories,
  and `Add this folder`. Each folder row has `Remove`. `Index now` queues an indexing job for
  all folders into the main index (and, when `Code index: on`, a second pass into
  `code.sqlite`); the note line shows stage progress and the final counts, and the current
  query is refreshed when indexing finishes.
- **Model**: shows the model folder and the status of the two files DigUp uses
  (`embeddinggemma-2-Q8_0.gguf` 310 MB, `mmproj-embeddinggemma-2-Q8_0.gguf` 555 MB) as
  `installed` / `missing` badges. `Download models` fetches the missing files from
  `ggml-org/embeddinggemma-2-GGUF` at the pinned revision `bfcd2987…` with `curl -C -` (resumable
  `.partial` files, size-verified rename) and reports byte progress; the downloaded text model
  is loaded into the resident worker automatically. `Reload model` re-runs the loader and
  `Reveal models` opens the model folder in Finder.
- **Index paths**: main and code index locations, with a note about `DIGUP_DB` /
  `DIGUP_MODELS`.

### Background worker

`State` updates through messages (`apply_msg`); work that can wait is sent as `Job`s to a
`zrowui_lane.Lane<Job, Msg>` worker (`beside`):

- **Resident model cache**: `Job.LoadModel` parses `embeddinggemma-2-Q8_0.gguf` and builds its
  dequantized f32 `WeightCache` once; the worker keeps both in local state across jobs and
  answers `ModelLoaded`. `Job.Search` embeds the query (`query_prompt` / `code_query_prompt`)
  with that resident model and runs `hybrid_search` (or `keyword_search` when the model is
  absent/unloaded) on the main index (`DIGUP_DB` or `~/.digup/index.sqlite`) or, for a `code:`
  prefix, on `code.sqlite` beside it.
- **Thumbnail previews**: results queue `Job.Preview` requests rendered by
  `digup.render_preview` (`src/preview.blood`: image/screenshot decode and downscale, PDF
  matched page via `pdf_render_page`, video frame at the matched second via
  `ffmpeg_video_frame`). Returned RGBA8 bytes arrive as `PreviewReady`; `settle` uploads them
  with `AppSession.upload_image_rgba` into cached `Thumb` ids by kind/path/loc (128 px row
  thumbnails, 768 px detail preview), deduplicating requests and remembering failed keys.
- **Settings jobs**: `ListDirs` (folder picker), `SaveSettings` (`~/.digup/gui.conf`),
  `DownloadModels` (curl + progress answers), `IndexAll` (`digup.index_roots` for main and
  optional code index). `Open` / `Reveal` run `open` / `open -R`.

```sh
blood build --release digupui.main -o digup-gui   # ~12 MB
./digup-gui
```

The package pins `toolchain: "0.0.28"` and depends on `zrowui_ui`, `zrowui_host` and
`zrowui_lane` from `https://github.com/StringNick/zrowui.git` (tag `latest`), plus the grants
for their transitive packages in `package.blood`. The GUI still links the same
`native/macos_media.m` bridge and process capability as the CLI.

`blood test` includes headless zrowui tests (`src/digupui_tests.blood`) that drive the update
logic (filters, debounce alarm, fresh-Enter open, Escape flow, preview request dedupe,
settings/folder/picker/model-download/indexing state, settings file round-trip, directory
listing and index-stage smoke), render the launcher, Settings and folder picker through
`AppSession` + `Headless` into `.shots/digupui.png`, `.shots/digupui-settings.png` and
`.shots/digupui-picker.png`. Setting `DIGUP_GUI_TEST_DB` to an indexed SQLite file also runs an
end-to-end worker test (model load, hybrid search, preview render).

## Build and test

The package requires Blood 0.0.28 (declared as `toolchain: "0.0.28"` in `package.blood`;
`blood toolchain list` shows installed toolchains). The compiler auto-switches to it:

```sh
blood check
blood test                       # 69 tests incl. headless zrowui render/update tests
blood build --release digup.main -o digup                 # CLI
blood build --release gemmatool.main -o gemmatool         # dev tool
blood build --release digupui.main -o digup-gui           # zrowui GUI (~12 MB)
```

`package.lock` pins `bsqlite`, `image`, `pdf`, `flac`, `svg` and zrowui packages to resolvable
commits; run `blood pkg lock` after changing `package.blood`. `blood test` writes the rendered
launcher, Settings and folder picker to `.shots/digupui.png`, `.shots/digupui-settings.png` and `.shots/digupui-picker.png` (ignored by git).

### Packaging a macOS DMG

`scripts/package-macos.sh` builds the release GUI into a `DigUp.app` bundle (Info.plist,
pixel blood-drop `AppIcon.icns` drawn by `scripts/make-icon.py`, ad-hoc signature) and wraps it
in `dist/DigUp-<version>.dmg` with an `/Applications` drop link:

```sh
scripts/package-macos.sh                 # ad-hoc signed DMG -> dist/DigUp-0.1.0.dmg
```

For distribution, set a Developer ID identity and a `notarytool` keychain profile; the app and
the DMG are then signed with the hardened runtime, notarized and stapled:

```sh
SIGN_ID="Developer ID Application: Your Name (TEAMID)" \
NOTARY_PROFILE=DigUp scripts/package-macos.sh
```

`VERSION` and `BUILD_NUMBER` override the version (default: the `package.blood` version and a
timestamp). The DMG contains a self-contained arm64 binary that links only system frameworks.
Do not keep a built binary named `digup.blood` in the repo root: the compiler scans `*.blood`
files as sources and fails with `invalid UTF-8`.

### Release workflow

`.github/workflows/release.yml` runs on the `xcode-27` runner (zrowui's AppKit bridge needs
the macOS 27 SDK) for every `v*` tag (or manually via `workflow_dispatch`, which only uploads a
build artifact). It installs Blood, caches the
toolchain and package cache, runs `blood test`, packages the DMG with the tag version
(`v0.2.0` -> `DigUp-0.2.0.dmg`), uploads it as an artifact and publishes a GitHub Release with
generated notes. Add the `MACOS_SIGN_ID`, `APPLE_ID`, `APPLE_PASSWORD` and `APPLE_TEAM_ID`
secrets to also sign with a Developer ID and notarize; without them the release DMG is ad-hoc
signed.

## Layout

```
package.blood   package manifest (deps: bsqlite, image, pdf, flac, svg, zrowui_ui/host/lane + grants; toolchain 0.0.28; ffi bridge)
src/
  model.blood          FileKind, SegmentKind, Modality, IndexOptions, prompts
  rules.blood          classification, secrets, screenshots, project markers, skip rules
  search_text.blood    normalization, has_words/has_prose, snippet
  chunk.blood          clean_text, chunks(1800/200), excerpt
  crawler.blood        folder walk, project roots, dataset detection
  store.blood          SQLite schema, files/segments/vectors/FTS5
  code.blood           code line stretches, repo titles, code_definition/first_line, identifiers
  extract.blood        text + HTML extraction, dispatch to office/rtf
  office.blood         ZIP reader, XML scanner, docx/odt/xlsx/ods/pptx/odp + RTF text
  indexer.blood        crawl -> extract/chunk/embed (text, code, PDF, images, WAV/FLAC audio) -> store
  hybrid.blood         hybrid ranking (z-score + coverage + boosts)
  embed_gguf.blood     GGUF v3 reader, f16/bf16, vector f16 encode/decode
  embed_tokenizer.blood gemma4 BPE tokenizer
  embed_cache.blood    dequantized f32 weight cache
  embed_gemma.blood    gemma-embedding2 forward (parallel matmul/attention)
  embed_mmproj.blood   mmproj GGUF loader for the gemma4v vision tower
  embed_image.blood    PNG/JPEG codecs, image pkg / ImageIO / SVG fallbacks, prepare sizing, bicubic resize, 2D RoPE, gemma4v vision + projection
  embed_jpeg.blood     baseline JPEG decoder (Huffman, IDCT, 4:2:0 triangle upsample, YCbCr -> RGB)
  embed_audio.blood    WAV/FLAC decode, gemma4a log-mel front end, Conformer tower, embed_audio
  platform.blood       macOS bridge wrappers (Vision OCR, ImageIO, AudioToolbox) and MacMedia extern service
  gemmatool.blood      tok / embed / check / imgcheck / imgprep / audiocheck / ocr / imgio / pdfpage dev tool
  preview.blood        GUI preview rendering: image/PDF page/video frame -> bounded RGBA8, fit_preview
  main.blood           CLI
  digupui.blood        native desktop GUI on zrowui (zrowui_ui/lane): declarative Windows app, resident model, thumbnails
  digupui_tests.blood  headless zrowui update/render tests + optional worker integration test
native/macos_media.m   C/Obj-C framework bridge (Vision, ImageIO, AudioToolbox)
examples/sample/       smoke-test documents
```
