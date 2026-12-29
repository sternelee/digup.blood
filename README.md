# digup.blood

A rewrite of [DigUp](../DigUp) in [Blood](https://github.com/anomalyco/blood) 0.0.26,
built for a smaller binary and faster local multimodal search. macOS Apple Silicon first.

## Status (milestone 1 in progress)

Core engine CLI, text-only vertical slice:

- `digup index <folder>... [--db PATH] [--code] [--include-datasets] [--model PATH] [--no-embed]` —
  crawl (DigUp's rules, project markers, datasets), extract text (txt/md/typ, html), chunk,
  write SQLite. Chunks with prose get an EmbeddingGemma 2 vector stored as f16 in
  `segments.vec` (`document` prompt with the file stem as title).
- `digup search <query...> [--db PATH] [-n N] [--model PATH] [--no-embed]` — hybrid search:
  semantic z-score + keyword coverage, lookup/kind boosts, per DigUp's `Searcher`
  (zGate 2.0, wordWeight 2.0). Falls back to FTS5 keywords only (`--no-embed` or no model).
  The model defaults to `$DIGUP_MODELS/embeddinggemma-2-Q8_0.gguf` then
  `~/Library/Application Support/DigUp/Models/embeddinggemma-2-Q8_0.gguf`.
- Store schema follows DigUp's `IndexStore` v5 tables (`meta`, `files`, `segments`, `fts`).
  `bsqlite` is Pure Blood SQLite (FTS5 without `UNINDEXED` columns).

Ported modules: `model`, `rules`, `search_text`, `chunk`, `crawler`, `store`, `extract`, `indexer`.

### EmbeddingGemma 2 text model (ported)

`src/embed_gguf.blood`, `src/embed_tokenizer.blood`, `src/embed_gemma.blood` implement the
`gemma-embedding2` text model in pure Blood: GGUF metadata/tensors, gemma4 BPE tokenizer
(token-for-token equal to a llama.cpp-style reference), Q8_0/BF16 dequantization, NEOX RoPE,
non-causal attention with symmetric 1024 sliding window every 6th layer, GEGLU FFN, per-layer
embeddings, 512 -> 768 output projection, mean pooling and L2 normalization.

`gemmatool` checks a vector against llama.cpp b11461 reference vectors
(`DigUp/Tests/LlamaRuntimeTests/Reference/vectors.json`):

```sh
.tools/blood-0.0.26/blood --db /Users/sternelee/www/github/blood/.digup-store \
  build --dev -o /Users/sternelee/www/github/blood/.digup-gemmatool gemmatool.main
/Users/sternelee/www/github/blood/.digup-gemmatool check \
  "$HOME/Library/Application Support/DigUp/Models/embeddinggemma-2-Q8_0.gguf" \
  /Users/sternelee/www/github/DigUp/Tests/LlamaRuntimeTests/Reference/vectors.json query
```

Reference texts `query`, `query-bn`, `query-ar`, `document` (and `document-long`) are
validated at cosine >= 0.999. The vision/audio encoders (`mmproj-embeddinggemma-2-Q8_0.gguf`)
are the next port, then vectors into `segments.vec` and hybrid ranking.

Not yet ported:
1. Vision and audio encoders (`mmproj-embeddinggemma-2-Q8_0.gguf`) and the multimodal
   input pipeline; 768-d vectors stored as fp16 in `segments.vec`.
2. Hybrid ranking (meaning z-score + keyword boost, modality normalization).
3. Extractors: PDF (text + page render), Office (zip/xml), RTF, images (HEIC), audio/video.
4. Native UI via `pkg/ui`.

## Build and test

Blood 0.0.26 lives in `.tools/blood-0.0.26/blood` (downloaded release, gitignored).
The environment this repo was created in only allows atomic renames inside the
primary checkout, so the compiler cache/store are redirected there:

```sh
export BLOOD_CACHE_DIR=/Users/sternelee/www/github/blood/.digup-cache
B=$PWD/.tools/blood-0.0.26/blood
S=/Users/sternelee/www/github/blood/.digup-store
$B --db $S check
$B --db $S test
$B --db $S build --dev -o /Users/sternelee/www/github/blood/.digup-digup-bin
```

Outside that sandbox, plain `blood check` / `blood test` / `blood build` work in this checkout.
`bsqlite` is pinned in `package.lock` (fetched at tag v0.0.26).

## Layout

```
package.blood   package manifest (deps: bsqlite)
src/
  model.blood        FileKind, SegmentKind, Modality, IndexOptions, prompts
  rules.blood        classification, secrets, screenshots, project markers, skip rules
  search_text.blood  normalization, has_words/has_prose, snippet
  chunk.blood        clean_text, chunks(1800/200), excerpt
  crawler.blood      folder walk, project roots, dataset detection
  store.blood        SQLite schema, files/segments/FTS5, keyword_search
  extract.blood      text + HTML extraction
  indexer.blood      crawl -> extract -> chunk -> store
  main.blood         CLI
examples/sample/       smoke-test documents
```
