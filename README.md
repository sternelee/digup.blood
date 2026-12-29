# digup.blood

A rewrite of [DigUp](../DigUp) in [Blood](https://github.com/anomalyco/blood) 0.0.26,
built for a smaller binary and faster local multimodal search. macOS Apple Silicon first.

## Status (milestone 1 in progress)

Core engine CLI with text embeddings and hybrid search:

- `digup index <folder>... [--db PATH] [--code] [--include-datasets] [--model PATH] [--no-embed]` —
  crawl (DigUp's rules, project markers, datasets), extract text (txt/md/typ, html, rtf,
  docx/odt, xlsx/ods, pptx/odp), chunk, write SQLite. Chunks with prose get an
  EmbeddingGemma 2 vector stored as f16 in `segments.vec` (`document` prompt with the file
  stem as title).
- `digup search <query...> [--db PATH] [-n N] [--model PATH] [--no-embed]` — hybrid search:
  semantic z-score (zGate 2.0) + keyword coverage, lookup/kind boosts, per DigUp's `Searcher`
  (wordWeight 2.0, code 1.0). Falls back to FTS5 keywords only (`--no-embed` or no model).
  The model defaults to `$DIGUP_MODELS/embeddinggemma-2-Q8_0.gguf` then
  `~/Library/Application Support/DigUp/Models/embeddinggemma-2-Q8_0.gguf`.
- Store schema follows DigUp's `IndexStore` v5 tables (`meta`, `files`, `segments`, `fts`).
  `bsqlite` is Pure Blood SQLite (FTS5 without `UNINDEXED` columns).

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

### Performance (Apple Silicon, CPU SIMD + PoolTasks)

- Forward pass: query 12 tokens 0.35 s (was 3.29 s), document 38 tokens 1.04 s (was 7.33 s),
  document-long 2039 tokens 66.6 s (was 467.5 s, ~7x faster).
- CLI: indexing the 3-file sample takes 6.5 s (was 20 s); a hybrid search 2.6 s
  (includes loading the 310 MB GGUF and building the f32 weight cache each run).
- Next step: keep the model/cache resident (search helper process) and Metal GPU kernels.

Document extractors (ported): `src/office.blood` reads Office Open XML / OpenDocument
archives with a minimal built-in ZIP reader (stored + raw deflate) and an XML event scanner:
docx/odt paragraphs, xlsx/ods sheets (name + rows, shared strings), pptx/odp slides with
notes; RTF strips control words with Windows-1252 escapes. Encrypted OLE documents fail as
password-protected.

Not yet ported:
1. Vision and audio encoders (`mmproj-embeddinggemma-2-Q8_0.gguf`) and the multimodal input pipeline.
2. Code-search specifics (definition-line `focus`, `codePlace`).
3. PDF (text + page render), images (HEIC), audio/video extractors.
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
$B --db $S build --dev -o /Users/sternelee/www/github/blood/.digup-gemmatool gemmatool.main
```

Outside that sandbox, plain `blood check` / `blood test` / `blood build` work in this checkout.
`bsqlite` is pinned in `package.lock` (fetched at tag v0.0.26).

## Layout

```
package.blood   package manifest (deps: bsqlite; caps include Scheduler for PoolTasks)
src/
  model.blood          FileKind, SegmentKind, Modality, IndexOptions, prompts
  rules.blood          classification, secrets, screenshots, project markers, skip rules
  search_text.blood    normalization, has_words/has_prose, snippet
  chunk.blood          clean_text, chunks(1800/200), excerpt
  crawler.blood        folder walk, project roots, dataset detection
  store.blood          SQLite schema, files/segments/vectors/FTS5
  extract.blood        text + HTML extraction, dispatch to office/rtf
  office.blood         ZIP reader, XML scanner, docx/odt/xlsx/ods/pptx/odp + RTF text
  indexer.blood        crawl -> extract -> chunk -> embed -> store
  hybrid.blood         hybrid ranking (z-score + coverage + boosts)
  embed_gguf.blood     GGUF v3 reader, f16/bf16, vector f16 encode/decode
  embed_tokenizer.blood gemma4 BPE tokenizer
  embed_cache.blood    dequantized f32 weight cache
  embed_gemma.blood    gemma-embedding2 forward (parallel matmul/attention)
  gemmatool.blood      tok / embed / check dev tool
  main.blood           CLI
examples/sample/       smoke-test documents
```
