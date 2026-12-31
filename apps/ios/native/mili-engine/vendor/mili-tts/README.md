# mili-tts (`mili_tts`)

`mili-tts` is a small, pure Apache-2.0 on-device Mandarin Chinese speech synthesizer (`mili_tts.mili_tts_zh`). It converts Mandarin text to 24 kHz speech using a pure-Rust frontend (`zh_frontend`), an optional neural polyphone and prosodic-break model (`mili-yomi-zh` v2, `1.88 MiB` `Q4_1` / `2.86 MiB` `Q8_0`), and a bundled two-voice acoustic GGUF (`suqing` female and `luchuan` male, `2.96 MiB` `Q4_1` / `4.82 MiB` `Q8_0`).

All source code, training scripts, base checkpoints, replay data, and released voice weights are distributed under the Apache License 2.0 for unrestricted commercial and non-commercial use.

Pre-trained GGUF weights, the 165-speaker Apache-2.0 AISHELL-3 base checkpoint, and the replay kit are hosted at [kevinzhow/mili-tts](https://huggingface.co/kevinzhow/mili-tts) on Hugging Face.

## Architecture

`mili-tts` splits synthesis into three modular stages with zero train-inference skew.

1. **Pure-Rust Mandarin frontend (`zh_frontend`).** Runs Unicode NFKC, OpenCC Traditional-to-Simplified conversion, priority-ordered text normalization (dates, times, currency, percentages, units, phone numbers, and English tech acronyms), `jieba-rs` segmentation and POS tagging, delta-compressed phrase-pinyin lookup, ordered tone sandhi (`一`, `不`, AA neutral tone, and word-aware 3-3 sandhi), and curated lexical erhua. Both Python training (`zh-frontend --batch-jsonl`) and Rust runtime inference call the same crate.
2. **Optional neural polyphone and prosody frontend (`mili-yomi-zh` v2).** A `2.69M`-parameter 6-layer Transformer (`d=192`, `ff=512`, `heads=4`) trained on Apache-2.0 CPP, AISHELL-3 spoken polyphones, and zero-leakage Wikipedia distillation data. It disambiguates multi-reading Hanzi with a `0.80` confidence guard (`conf-guard(0.80)`) and predicts `#1` and `#2` prosodic breaks inside unmodified Rust `chibi-core` (`layout = 1`). Enable it in `zh_frontend` with `--features neural-yomi` (`MiliYomiZh` and `to_zh_l1_with_spans_and_neural`). Training, distillation, and GGUF export code live in `mili_tts.mili_tts_zh.yomi`.
3. **Acoustic model and source-filter vocoder (`mili_tts.mili_tts_zh`).** A `4.5M`-parameter network made of a 4-layer Transformer text encoder, a duration predictor (256 samples per frame at 24 kHz), a 2-layer prosody Transformer (pitch, voicing, and energy), a 5-layer acoustic Transformer, and a source-filter harmonic-plus-noise vocoder (`synth_fft = 512`, `noise_fft = 256`, `harmonic_limit = 0.47`). Exported GGUF files use layout-2 wire-format keys so they load unmodified in [simulacra-inc/chibi-runtime](https://github.com/simulacra-inc/chibi-runtime).

## Bundled voices and Hugging Face repository layout

The [kevinzhow/mili-tts](https://huggingface.co/kevinzhow/mili-tts) repository follows the layout of `simulacra-inc/chibi-tts`:

```text
kevinzhow/mili-tts/
├── mili-tts-zh/
│   ├── mili-tts-zh-duo-q8_0.gguf        # 4.82 MiB, bundled suqing (female) + luchuan (male)
│   ├── mili-tts-zh-duo-q4_1.gguf        # 2.96 MiB, bundled suqing (female) + luchuan (male)
│   ├── mili-tts-zh-suqing-q8_0.gguf     # 4.82 MiB, standalone female voice
│   ├── mili-tts-zh-suqing-q4_1.gguf     # 2.96 MiB, standalone female voice
│   ├── mili-tts-zh-luchuan-q8_0.gguf    # 4.82 MiB, standalone male voice
│   └── mili-tts-zh-luchuan-q4_1.gguf    # 2.96 MiB, standalone male voice
├── mili-yomi-zh/
│   ├── mili-yomi-zh-q8_0.gguf           # 2.86 MiB, v2 neural polyphone + prosody frontend
│   └── mili-yomi-zh-q4_1.gguf           # 1.88 MiB, v2 neural polyphone + prosody frontend
└── base/
    ├── last.pt                          # 165-speaker Apache-2.0 AISHELL-3 training state
    ├── model/                           # config.json + model.safetensors
    └── replay/                          # manifest.jsonl + wav24/ (1,155 clips for add-voice)
```

- **Native desktop, server, and mobile (`x86_64` and `ARM64`).** Use `Q8_0` (`4.82 MiB` acoustic, `2.86 MiB` yomi) for peak 1-core CPU speed (`25.1x RT` synth, `22.4x RT` end-to-end).
- **Browser, WebAssembly (`wasm32` with `relaxed-simd`), and ultra-compact bundles.** Use `Q4_1` (`2.96 MiB` acoustic, `1.88 MiB` yomi) to reduce download size by `38.6%` (`8.2x RT` synth on 1 core) while preserving tone accuracy.

## Mandarin `zh-l1-1` symbol inventory

`zh_frontend/src/symbols.rs` and `src/mili_tts/mili_tts_zh/text.py` share an exact 72-symbol table with `pitch_values = 6`.

| Group | Count | IDs | Symbols |
|---|---:|---|---|
| Specials | 5 | `0..4` | `<pad>`, `<bos>`, `<eos>`, `<sp>`, `<unk>` |
| Punctuation and breaks | 8 | `5..12` | `#1`, `#2`, `,`, `.`, `?`, `!`, `—`, `…` |
| Initials | 21 | `13..33` | `b`, `p`, `m`, `f`, `d`, `t`, `n`, `l`, `g`, `k`, `h`, `j`, `q`, `x`, `zh`, `ch`, `sh`, `r`, `z`, `c`, `s` |
| Finals | 38 | `34..71` | `a`, `o`, `e`, `i`, `u`, `ü`, `ai`, `ei`, `ao`, `ou`, `ia`, `ie`, `iao`, `iu`, `ua`, `uo`, `uai`, `ui`, `üe`, `an`, `en`, `ang`, `eng`, `ong`, `ian`, `in`, `iang`, `ing`, `iong`, `uan`, `un`, `uang`, `ueng`, `üan`, `ün`, `er`, `ir`, `iz` |

The tone channel (`pitch_values = 6`) assigns `0` to specials, punctuation, prosodic breaks, and initials. It assigns `1` through `4` to lexical or post-sandhi finals, and `5` to neutral-tone finals and erhua `er`.

## Benchmarks

### Pure-Rust frontend (`zh_frontend`) and `mili-yomi-zh` v2

Measured in release mode with zero C, C++, Python, or ONNX runtime dependencies. `zh_frontend` applies `conf-guard(0.80)` so high-confidence neural disambiguation overrides the rule lexicon while low-confidence predictions fall back safely to phrase-lexicon rules.

| Frontend configuration | Params | Size | CPP `test.sent` (`10,254`) | `AISHELL-3/test` | Py-vs-Rust parity |
|---|---:|---:|---:|---:|---:|
| Single-char `pinyin.txt` baseline | 0 | n/a | `80.18%` | n/a | n/a |
| Pure-Rust `zh_frontend` (rules only) | 0 | `3.57 MiB` CLI (`2.31 MiB` assets) | `93.74%` (`9,612 / 10,254`) | n/a | n/a |
| `mili-yomi-zh` v2 (`6L d=192 ff=512`, `Q8_0`) | `2.69M` | `2.86 MiB` | `98.55%` | `93.00%` | `100%` |
| `mili-yomi-zh` v2 (`6L d=192 ff=512`, `Q4_1`) | `2.69M` | `1.88 MiB` | `98.53%` | `93.00%` | `100%` |

### Official `Seed-TTS-eval` Mandarin CER benchmark (Pure Apache-2.0 Duo)

Evaluated end-to-end with Rust `chibi-runtime`, `zh_frontend` (`conf-guard(0.80)`), and `mili-yomi-zh` v2 with zero Python inference and zero train-validation overlap. Audio is transcribed and scored with `FunASR paraformer-zh` using the `lang="zh"` rules from [BytedanceSpeech/seed-tts-eval](https://github.com/BytedanceSpeech/seed-tts-eval).

| Voice | Quantization | Size | `test-zh` (2,020) Micro CER | `test-zh` Pinyin PER (tone / toneless) | `hardcase` (400) Micro CER | 1-core median RTF (synth / E2E) | Hygiene (NaN / clip / fail) |
|---|---|---:|---:|---:|---:|---:|---|
| `suqing` (female) | `Q8_0` | `4.82 MiB` | `1.514%` | `0.684% / 0.390%` | `6.341%` | `0.0398` (`25.1x RT`) / `0.0447` (`22.4x RT`) | `0 / 0 / 0` |
| `suqing` (female) | `Q4_1` | `2.96 MiB` | `1.488%` | `0.651% / 0.386%` | `6.212%` | `0.1213` (`8.2x RT`) / `0.1257` (`8.0x RT`) | `0 / 0 / 0` |
| `luchuan` (male) | `Q8_0` | `4.82 MiB` | `1.625%` | `0.790% / 0.438%` | `6.801%` | `0.0398` (`25.1x RT`) / `0.0447` (`22.4x RT`) | `0 / 0 / 0` |
| `luchuan` (male) | `Q4_1` | `2.96 MiB` | `1.633%` | `0.774% / 0.433%` | `6.663%` | `0.1213` (`8.2x RT`) / `0.1257` (`8.0x RT`) | `0 / 0 / 0` |

- **Held-out duo test (`174` utterances).** `mili-tts-zh-duo-q4_1.gguf` achieves `2.921%` micro CER (vs `2.836%` teacher WAV ceiling; expressive prose `0.596%` `suqing` and `0.778%` `luchuan`, both `0.000%` toneless PER) and `100%` (`174/174`) ECAPA speaker separation (`0.9874` own-speaker cosine, minimum margin `+0.0212`).
- **1-core CPU footprint (5-pass interleaved, `RAYON_NUM_THREADS=1`).** `Q8_0` loads in `1.20 ms` with `78.4 MiB` peak RSS (`25.1x RT` synth, `22.4x RT` E2E); `Q4_1` loads in `0.69 ms` with `78.4 MiB` peak RSS (`8.2x RT` synth, `8.0x RT` E2E).
- **Audio hygiene.** Across `10,036` real-Rust synthesized utterances, `0` errors, `0` NaN/Inf, `0` clipping (`> 0.999`), and `0` `<unk>` tokens were observed.

### Tone-contour QC gate and voice enrollment

`src/mili_tts/mili_tts_zh/tone_gate.py` checks Mandarin tone contours independently from ASR using `torchfcpe` F0 in speaker-normalized semitones over each aligned syllable final.

`mili-tts-zh add-voice` (`src/mili_tts/mili_tts_zh/add_voice.py`) enrolls new Mandarin voices under a strict commercial license allowlist (`Apache-2.0`, `MIT`, `CC-BY-4.0`, `CC0-1.0`, and `CC0`):

- **Track A (`--ref-audio`).** Builds a 700-sentence tone-bigram-balanced prompt set from a 10 to 30 second reference clip, synthesizes training audio with Apache-2.0 `Qwen/Qwen3-TTS-12Hz-1.7B-Base`, filters clips with audio hygiene, `FunASR`, MFA, and `tone_gate.py`, selects F0-nearest speaker anchors in semitones, fine-tunes, and exports a standalone or multi-voice GGUF.
- **Track B (`--studio-manifest`).** Ingests commercial studio WAV recordings directly with `soxr` 24 kHz mono resampling, peak normalization, `torchfcpe` F0 and `tone_gate.py` filtering, anchor initialization, and GGUF export.

## Install

Requirements:

- Rust toolchain (stable, edition 2021) for `zh_frontend`
- Python 3.11 or later with PyTorch 2.4 or later for training, alignment, and GGUF export

Build the pure-Rust frontend:

```sh
git clone https://github.com/kevinzhow/mili-tts.git
cd mili-tts
cd zh_frontend && cargo build --release && cd ..
```

To build `zh_frontend` with neural `mili-yomi-zh` support (`MiliYomiZh` and `to_zh_l1_with_spans_and_neural`):

```sh
cd zh_frontend && cargo build --release --features neural-yomi && cd ..
```

Install the Python package:

```sh
pip install -e .
```

## Quick start

Run the Rust Mandarin frontend from the command line:

```sh
printf '{"text":"今天是2026年12月28日，一行人去中国银行。"}\n' \
  | ./zh_frontend/target/release/zh-frontend --batch-jsonl
```

Synthesize Mandarin speech from a Python checkpoint directory (`model.safetensors` and `config.json`):

```sh
mili-tts-zh speak \
  --model runs/m2_duo/model \
  --voice suqing \
  --text "你好，欢迎使用中文语音合成。" \
  --output hello.wav
```

Or run synthesis from Python:

```python
from mili_tts.mili_tts_zh import ZhFrontendClient, load, speak

model = load("runs/m2_duo/model")
frontend = ZhFrontendClient()
wave, utterances = speak(model, frontend, "你好，欢迎使用中文语音合成。", "suqing")
```

## Training and GGUF export

The `mili-tts` (alias `mili-tts-zh`) CLI provides `prepare-features`, `prepare-dataset`, `train`, `checkpoint`, `export-gguf`, `add-voice`, and `speak`.

The training loop includes `channels_last` discriminators with precomputed MRD STFT magnitudes, in-place `leaky_relu`, Triton-fused FP32 feature-matching L1 loss, single-backward `gan_scale`, deferred metric synchronization, per-voice F0-nearest anchor initialization (`--anchor-voices`), milestone checkpoint export (`--save-milestones`), and multi-voice GGUF slicing (`--voices`).

```sh
# 1. Extract 24 kHz acoustic features (mel, wave, torchfcpe F0)
mili-tts-zh prepare-features --manifest data/manifest.jsonl --output data/features

# 2. Align with Montreal Forced Aligner (mandarin_mfa v3.0) and build zh-l1-1 annotations
mili-tts-zh prepare-dataset \
  --manifest data/manifest.jsonl \
  --features data/features \
  --alignments data/alignments \
  --output data/annotations

# 3. Train a multi-speaker base or branch with per-voice F0-nearest anchors
mili-tts-zh train \
  --train data/annotations/train.jsonl \
  --validation data/annotations/validation.jsonl \
  --output runs/m2_duo \
  --init-from base/last.pt \
  --config data/config_duo.json \
  --anchor-voices "suqing=SSB0005,SSB0011;luchuan=SSB0009,SSB0018" \
  --identity data/identity.json \
  --amp bf16 \
  --vocoder-crop-frames 64 \
  --gan-scale-every 4 \
  --crops 1 \
  --d-every 1 \
  --lr-schedule cosine \
  --save-milestones

# 4. Write model.safetensors and config.json from last.pt
mili-tts-zh checkpoint runs/m2_duo/last.pt runs/m2_duo/model

# 5. Export bundled Duo GGUF or single-voice GGUF (q8 for native, q4 for wasm32)
mili-tts-zh export-gguf runs/m2_duo/model mili-tts-zh-duo-q8_0.gguf \
  --weights q8 --voices suqing,luchuan
mili-tts-zh export-gguf runs/m2_duo/model mili-tts-zh-suqing-q4_1.gguf \
  --weights q4 --voice suqing

# 6. Enroll a new voice (Track A reference audio or Track B studio manifest) with torchfcpe tone-gate QC
mili-tts-zh add-voice --ref-audio ref_15s.wav --voice my_voice_zh --out-dir runs/my_voice --license Apache-2.0 --dry-run
mili-tts-zh add-voice --studio-manifest studio.jsonl --voice my_voice_zh --out-dir runs/my_voice --base-checkpoint base/model --license CC-BY-4.0 --dry-run
```

### Training and exporting `mili-yomi-zh`

The `mili_tts.mili_tts_zh.yomi` package contains the teacher training, soft-target distillation, student training, and layout-1 GGUF export scripts:

```sh
# 1. Fine-tune the Mainland Putonghua BERT teacher
python -m mili_tts.mili_tts_zh.yomi.train_teacher \
  --data-dir data/yomi_prepared \
  --out-dir runs/yomi_teacher \
  --cpp-test-sent data/cpp/test.sent \
  --cpp-test-lb data/cpp/test.lb

# 2. Distill soft candidate probabilities over an unlabeled zero-leakage pool
python -m mili_tts.mili_tts_zh.yomi.distill \
  --teacher-ckpt runs/yomi_teacher/best.pt \
  --vocab data/yomi_prepared/vocab.json \
  --pool-jsonl data/yomi_prepared/distill_pool_unlabeled.jsonl \
  --out-jsonl data/yomi_prepared/distill_g2pw_cpp.jsonl \
  --summary-json data/yomi_prepared/distill_summary.json

# 3. Train the 6L d=192 ff=512 student and export Q8_0 + Q4_1 GGUFs
python -m mili_tts.mili_tts_zh.yomi.train_student \
  --data-dir data/yomi_prepared \
  --distill-jsonl data/yomi_prepared/distill_g2pw_cpp.jsonl \
  --cpp-test-sent data/cpp/test.sent \
  --cpp-test-lb data/cpp/test.lb \
  --out-dir runs/yomi_6l

# 4. Re-export a trained checkpoint to Q8_0 or Q4_1 GGUF
python -m mili_tts.mili_tts_zh.yomi.export_gguf \
  --vocab data/yomi_prepared/vocab.json \
  --ckpt runs/yomi_6l/best.pt \
  --out runs/yomi_6l/mili-yomi-zh-q8_0.gguf \
  --quant q8
```

Dataset preparation and profiling helpers live in `scripts/`:

- `scripts/prepare_m2_aishell3.py`: Clean AISHELL-3 north-speaker splits, features, and annotations
- `scripts/prepare_m2_c1.py`: Single-speaker custom voice preparation with cross-split leakage filtering
- `scripts/merge_m2_datasets.py`: Hardlink-based multi-corpus merger with zero-leakage verification
- `scripts/profile_step.py`: Stage-by-stage training step micro-profiler

## Testing

Run the pure-Rust frontend test suite:

```sh
cd zh_frontend
RUSTFLAGS="-D warnings" cargo test --release --all-features
```

Run the Python unit test suite:

```sh
PYTHONPATH=src pytest tests/
```

## Credits and attribution

- **Upstream architecture and runtime compatibility.** Acoustic network, source-filter vocoder, training skeleton, and layout-2 GGUF wire format are derived from [simulacra-inc/chibi-tts](https://github.com/simulacra-inc/chibi-tts) (MIT / Apache-2.0) and remain wire-compatible with [simulacra-inc/chibi-runtime](https://github.com/simulacra-inc/chibi-runtime) (MIT / Apache-2.0).
- **Mandarin lexicons and segmenter.** `jieba-rs` (MIT), `mozillazg/phrase-pinyin-data` and `mozillazg/pinyin-data` (MIT), `BYVoid/OpenCC` (Apache-2.0), and Montreal Forced Aligner `mandarin_mfa` v3.0 (MIT).
- **Open training corpora and teachers.** AISHELL-3 (OpenSLR SLR93, Apache-2.0), `Qwen/Qwen3-TTS-12Hz-1.7B-VoiceDesign` and `Qwen/Qwen3-TTS-12Hz-1.7B-Base` (Apache-2.0, synthetic voice teacher for `suqing` and `luchuan`), `kakaobrain/g2pM` CPP benchmark (Apache-2.0), `google-bert/bert-base-chinese` (Apache-2.0), and `wikimedia/wikipedia` `20231101.zh` (CC-BY-SA-4.0).

## License

This project is licensed under the Apache License 2.0. See [LICENSE](LICENSE) and [NOTICE](NOTICE).
