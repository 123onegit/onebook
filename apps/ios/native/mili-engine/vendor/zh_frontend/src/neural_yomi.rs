use std::collections::HashMap;
use std::fs;
use std::mem::ManuallyDrop;
use std::ops::Range;
use std::path::Path;

use chibi_core::gguf::{read, shape_text, Gguf, Tensor};
use chibi_core::integer::Matrix;
use chibi_core::linear::accumulate;
use chibi_core::ops::{add, dot, gelu, layer_norm, normed, softmax};
use chibi_core::weights::Weights;

static POLY_CANDIDATES_ZLIB: &[u8] = include_bytes!("../data/poly_candidates.txt.zlib");

/// Output of `MiliYomiZh::predict` aligned 1:1 with `text.chars()`.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct NeuralYomiPrediction {
    /// Predicted numbered CPP/vocab pinyin (e.g. `"hang2"`, `"r5"`, `"lv4"`) for supervised
    /// polyphone characters, or `None` for non-polyphone characters.
    pub pinyin: Vec<Option<String>>,
    /// Predicted prosodic break level after each character (`0` = none, `1` = `#1`, `2` = `#2`).
    pub breaks: Vec<u8>,
}

struct OwnedAlignedBytes {
    ptr: *mut [u32],
    byte_len: usize,
}

impl OwnedAlignedBytes {
    fn from_slice(bytes: &[u8]) -> Self {
        let word_len = bytes.len().div_ceil(4).max(1);
        let mut words = vec![0u32; word_len].into_boxed_slice();
        if !bytes.is_empty() {
            // SAFETY: `words` holds `word_len * 4 >= bytes.len()` bytes and does not overlap `bytes`.
            unsafe {
                std::ptr::copy_nonoverlapping(
                    bytes.as_ptr(),
                    words.as_mut_ptr().cast::<u8>(),
                    bytes.len(),
                );
            }
        }
        Self {
            ptr: Box::into_raw(words),
            byte_len: bytes.len(),
        }
    }

    /// Borrow the underlying byte buffer with `'static` lifetime.
    ///
    /// # Safety
    /// Caller must ensure `self` outlives all references derived from the returned slice and that
    /// the buffer is never mutated while any such reference exists.
    unsafe fn as_bytes_static(&self) -> &'static [u8] {
        let base = (self.ptr as *const u32).cast::<u8>();
        unsafe { std::slice::from_raw_parts(base, self.byte_len) }
    }
}

impl Drop for OwnedAlignedBytes {
    fn drop(&mut self) {
        // SAFETY: `self.ptr` was produced by `Box::into_raw` in `from_slice` and is dropped once.
        unsafe {
            drop(Box::from_raw(self.ptr));
        }
    }
}

// SAFETY: The backing heap allocation is exclusively owned and immutable after construction.
unsafe impl Send for OwnedAlignedBytes {}
// SAFETY: Shared references only allow immutable reads of the backing buffer.
unsafe impl Sync for OwnedAlignedBytes {}

struct Linear<'a> {
    w: Matrix<'a>,
    b: Option<&'a [f32]>,
    inputs: usize,
    outputs: usize,
}

impl Linear<'_> {
    fn apply(&self, x: &[f32], rows: usize) -> Vec<f32> {
        self.w.apply(x, self.b, rows, self.inputs, self.outputs)
    }
}

struct Norm<'a> {
    w: &'a [f32],
    b: &'a [f32],
}

impl Norm<'_> {
    fn of(&self, x: &[f32]) -> Vec<f32> {
        normed(x, self.w, self.b)
    }
}

struct Attention<'a> {
    qkv: Linear<'a>,
    out: Linear<'a>,
    heads: usize,
}

impl Attention<'_> {
    fn apply(&self, x: &[f32], n: usize, n_pad: usize) -> Vec<f32> {
        let d = self.out.outputs;
        let dh = d / self.heads;
        let qkv_out = self.qkv.apply(x, n_pad);
        let mut attn = vec![0f32; n_pad * d];
        let scale = 1.0 / (dh as f32).sqrt();
        let mut qh = vec![0f32; n * dh];
        let mut kt = vec![0f32; dh * n];
        let mut vh = vec![0f32; n * dh];
        for head in 0..self.heads {
            let at = head * dh;
            for i in 0..n {
                let row = &qkv_out[i * 3 * d..];
                qh[i * dh..(i + 1) * dh].copy_from_slice(&row[at..at + dh]);
                let kv = &row[d..];
                for c in 0..dh {
                    kt[c * n + i] = kv[at + c];
                }
                vh[i * dh..(i + 1) * dh].copy_from_slice(&kv[d + at..d + at + dh]);
            }
            let mut scores = vec![0f32; n * n];
            accumulate(&qh, &kt, n, dh, n, &mut scores);
            for row in scores.chunks_exact_mut(n) {
                softmax(row, scale);
            }
            let mut oh = vec![0f32; n * dh];
            accumulate(&scores, &vh, n, n, dh, &mut oh);
            for i in 0..n {
                attn[i * d + at..i * d + at + dh].copy_from_slice(&oh[i * dh..(i + 1) * dh]);
            }
        }
        self.out.apply(&attn, n_pad)
    }
}

struct EncoderLayer<'a> {
    norm1: Norm<'a>,
    self_attn: Attention<'a>,
    norm2: Norm<'a>,
    linear1: Linear<'a>,
    linear2: Linear<'a>,
}

impl EncoderLayer<'_> {
    fn apply(&self, x: &mut [f32], n: usize, n_pad: usize) {
        let a = self.self_attn.apply(&self.norm1.of(x), n, n_pad);
        add(x, &a);
        let mut h = self.linear1.apply(&self.norm2.of(x), n_pad);
        gelu(&mut h);
        let f = self.linear2.apply(&h, n_pad);
        add(x, &f);
    }
}

struct Lookup<'g, 'a> {
    tensors: &'g HashMap<String, Tensor<'a>>,
}

impl<'a> Lookup<'_, 'a> {
    fn tensor(&self, name: &str, shape: &[usize]) -> Result<Weights<'a>, String> {
        let t = self
            .tensors
            .get(name)
            .ok_or_else(|| format!("missing tensor {name}"))?;
        if t.shape != shape {
            return Err(format!(
                "{name} has shape {}, expected {}",
                shape_text(&t.shape),
                shape_text(shape)
            ));
        }
        Ok(t.weights)
    }

    fn f32(&self, name: &str, shape: &[usize]) -> Result<&'a [f32], String> {
        self.tensor(name, shape)?
            .as_f32()
            .ok_or_else(|| format!("{name} is not f32"))
    }

    fn linear(&self, name: &str, inputs: usize, outputs: usize) -> Result<Linear<'a>, String> {
        Ok(Linear {
            w: Matrix::new(
                self.tensor(&format!("{name}.weight"), &[outputs, inputs])?,
                outputs,
                inputs,
            ),
            b: Some(self.f32(&format!("{name}.bias"), &[outputs])?),
            inputs,
            outputs,
        })
    }

    fn norm(&self, name: &str, d: usize) -> Result<Norm<'a>, String> {
        Ok(Norm {
            w: self.f32(&format!("{name}.weight"), &[d])?,
            b: self.f32(&format!("{name}.bias"), &[d])?,
        })
    }
}

fn row_of(w: &Weights, index: usize, width: usize, out: &mut [f32]) {
    w.values(index * width, width, out);
}

fn normalize_candidate_syl(s: &str) -> String {
    s.trim().to_ascii_lowercase().replace("u:", "v").replace('ü', "v")
}

fn parse_poly_candidate_lines<'a>(
    lines: impl IntoIterator<Item = &'a str>,
    syl2id: &HashMap<String, usize>,
) -> HashMap<char, Vec<usize>> {
    let mut map: HashMap<char, Vec<usize>> = HashMap::new();
    for line in lines {
        let trimmed = line.trim();
        if trimmed.is_empty() || trimmed.starts_with('#') {
            continue;
        }
        let Some((ch_str, syls_str)) = trimmed.split_once('\t') else {
            continue;
        };
        let mut ch_it = ch_str.chars();
        let (Some(ch), None) = (ch_it.next(), ch_it.next()) else {
            continue;
        };
        let mut ids = Vec::new();
        for raw_syl in syls_str.split(',') {
            let norm = normalize_candidate_syl(raw_syl);
            if norm.is_empty() {
                continue;
            }
            if let Some(&sid) = syl2id.get(&norm) {
                if !ids.contains(&sid) {
                    ids.push(sid);
                }
            }
        }
        if ids.len() >= 2 {
            map.insert(ch, ids);
        }
    }
    map
}

fn chunk_ranges(chars: &[char], max_chars: usize) -> Vec<Range<usize>> {
    if chars.is_empty() {
        return Vec::new();
    }
    if chars.len() <= max_chars {
        return vec![0..chars.len()];
    }
    let mut ranges = Vec::new();
    let mut start = 0usize;
    while start < chars.len() {
        if chars.len() - start <= max_chars {
            ranges.push(start..chars.len());
            break;
        }
        let hard_end = start + max_chars;
        let min_end = start + (max_chars / 2).max(1);
        let mut split_end = None;
        for i in (min_end..hard_end).rev() {
            if matches!(
                chars[i],
                '。' | '！' | '？' | '!' | '?' | '；' | ';' | '\n'
            ) {
                split_end = Some(i + 1);
                break;
            }
        }
        if split_end.is_none() {
            for i in (min_end..hard_end).rev() {
                if matches!(chars[i], '，' | ',' | '、' | '：' | ':' | '—' | '…') {
                    split_end = Some(i + 1);
                    break;
                }
            }
        }
        let end = split_end.unwrap_or(hard_end);
        ranges.push(start..end);
        start = end;
    }
    ranges
}

struct MiliYomiZhInner<'a> {
    d: usize,
    emb: usize,
    max_chars: usize,
    embed: Weights<'a>,
    widen: Linear<'a>,
    pos: Weights<'a>,
    layers: Vec<EncoderLayer<'a>>,
    norm: Norm<'a>,
    pinyin_w: Weights<'a>,
    pinyin_b: &'a [f32],
    break_head: Linear<'a>,
    chars: HashMap<char, usize>,
    unk_char: usize,
    syllables: Vec<String>,
    poly_candidates: HashMap<char, Vec<usize>>,
}

impl<'a> MiliYomiZhInner<'a> {
    fn from_gguf(g: &Gguf<'a>) -> Result<Self, String> {
        g.require_layout("mili-yomi-zh", 1)?;
        let emb = g.usize("mili-yomi-zh.emb")?;
        let d = g.usize("mili-yomi-zh.d")?;
        let n_layers = g.usize("mili-yomi-zh.layers")?;
        let ff = g.usize("mili-yomi-zh.ff")?;
        let heads = g.usize("mili-yomi-zh.heads")?;
        let max_chars = g.usize("mili-yomi-zh.max_chars")?;
        if emb == 0 || d == 0 || ff == 0 || heads == 0 || max_chars == 0 {
            return Err("mili-yomi-zh dimensions must all be > 0".to_string());
        }
        if d % heads != 0 {
            return Err(format!("mili-yomi-zh.d ({d}) is not divisible by heads ({heads})"));
        }

        let chars_vec = g.strings("mili-yomi-zh.chars")?;
        let syllables = g.strings("mili-yomi-zh.syllables")?;
        let breaks = g.strings("mili-yomi-zh.breaks")?;
        if chars_vec.is_empty() || syllables.is_empty() {
            return Err("mili-yomi-zh vocab arrays must not be empty".to_string());
        }
        if breaks.len() != 3 {
            return Err(format!(
                "mili-yomi-zh.breaks must have 3 entries, found {}",
                breaks.len()
            ));
        }

        let l = Lookup {
            tensors: &g.tensors,
        };
        let embed = l.tensor("embed.0.weight", &[chars_vec.len(), emb])?;
        let widen = Linear {
            w: Matrix::new(l.tensor("embed.1.weight", &[d, emb])?, d, emb),
            b: None,
            inputs: emb,
            outputs: d,
        };
        let pos = l.tensor("pos.weight", &[max_chars, d])?;

        let mut layers = Vec::with_capacity(n_layers);
        for i in 0..n_layers {
            let p = format!("encoder.layers.{i}");
            let qkv_w = l.tensor(&format!("{p}.self_attn.in_proj_weight"), &[3 * d, d])?;
            let qkv_b = l.f32(&format!("{p}.self_attn.in_proj_bias"), &[3 * d])?;
            let self_attn = Attention {
                qkv: Linear {
                    w: Matrix::new(qkv_w, 3 * d, d),
                    b: Some(qkv_b),
                    inputs: d,
                    outputs: 3 * d,
                },
                out: l.linear(&format!("{p}.self_attn.out_proj"), d, d)?,
                heads,
            };
            layers.push(EncoderLayer {
                norm1: l.norm(&format!("{p}.norm1"), d)?,
                self_attn,
                norm2: l.norm(&format!("{p}.norm2"), d)?,
                linear1: l.linear(&format!("{p}.linear1"), d, ff)?,
                linear2: l.linear(&format!("{p}.linear2"), ff, d)?,
            });
        }

        let norm = l.norm("norm", d)?;
        let pinyin_w = l.tensor("pinyin_head.weight", &[syllables.len(), d])?;
        let pinyin_b = l.f32("pinyin_head.bias", &[syllables.len()])?;
        let break_head = l.linear("break_head", d, breaks.len())?;

        let unk_char = chars_vec
            .iter()
            .position(|s| s == "<unk>")
            .ok_or_else(|| "no <unk> token in mili-yomi-zh.chars".to_string())?;
        let chars: HashMap<char, usize> = chars_vec
            .iter()
            .enumerate()
            .filter_map(|(i, s)| {
                let mut it = s.chars();
                match (it.next(), it.next()) {
                    (Some(c), None) => Some((c, i)),
                    _ => None,
                }
            })
            .collect();
        let syl2id: HashMap<String, usize> = syllables
            .iter()
            .enumerate()
            .map(|(i, s)| (normalize_candidate_syl(s), i))
            .collect();

        let poly_candidates = if g.keys.contains_key("mili-yomi-zh.poly_candidates") {
            let entries = g.strings("mili-yomi-zh.poly_candidates")?;
            parse_poly_candidate_lines(entries.iter().map(String::as_str), &syl2id)
        } else {
            let raw = miniz_oxide::inflate::decompress_to_vec_zlib(POLY_CANDIDATES_ZLIB)
                .map_err(|e| format!("failed to decompress embedded poly_candidates: {e:?}"))?;
            let text = String::from_utf8(raw)
                .map_err(|e| format!("invalid UTF-8 in embedded poly_candidates: {e}"))?;
            parse_poly_candidate_lines(text.lines(), &syl2id)
        };

        Ok(Self {
            d,
            emb,
            max_chars,
            embed,
            widen,
            pos,
            layers,
            norm,
            pinyin_w,
            pinyin_b,
            break_head,
            chars,
            unk_char,
            syllables,
            poly_candidates,
        })
    }

    fn encode_chunk(&self, chunk: &[char]) -> (Vec<f32>, usize) {
        let n = chunk.len();
        debug_assert!(n > 0 && n <= self.max_chars);
        let n_pad = n.next_multiple_of(4);
        let mut rows = vec![0f32; n_pad * self.emb];
        for (i, &c) in chunk.iter().enumerate() {
            let cid = *self.chars.get(&c).unwrap_or(&self.unk_char);
            row_of(
                &self.embed,
                cid,
                self.emb,
                &mut rows[i * self.emb..(i + 1) * self.emb],
            );
        }
        let mut x = self.widen.apply(&rows, n_pad);
        let mut pos_buf = vec![0f32; self.d];
        for i in 0..n {
            row_of(&self.pos, i, self.d, &mut pos_buf);
            add(&mut x[i * self.d..(i + 1) * self.d], &pos_buf);
        }
        for v in &mut x[n * self.d..] {
            *v = 0.0;
        }
        for layer in &self.layers {
            layer.apply(&mut x, n, n_pad);
        }
        layer_norm(&mut x[..n * self.d], self.norm.w, self.norm.b);
        (x, n_pad)
    }

    fn predict_poly_row(&self, h: &[f32], pos: usize, candidates: &[usize]) -> (usize, f32) {
        let h_row = &h[pos * self.d..(pos + 1) * self.d];
        let mut w_row = vec![0f32; self.d];
        let mut scores = Vec::with_capacity(candidates.len());
        let mut best_sid = candidates[0];
        let mut best_score = f32::NEG_INFINITY;
        for &sid in candidates {
            row_of(&self.pinyin_w, sid, self.d, &mut w_row);
            let score = dot(h_row, &w_row) + self.pinyin_b[sid];
            scores.push(score);
            if score > best_score {
                best_score = score;
                best_sid = sid;
            }
        }
        let denom: f32 = scores.iter().map(|&s| (s - best_score).exp()).sum();
        let conf = if denom > 0.0 { 1.0 / denom } else { 1.0 };
        (best_sid, conf)
    }

    fn predict_breaks(&self, h: &[f32], n: usize, n_pad: usize) -> Vec<u8> {
        let logits = self.break_head.apply(h, n_pad);
        let mut out = Vec::with_capacity(n);
        for i in 0..n {
            let row = &logits[i * 3..(i + 1) * 3];
            let mut b = 0u8;
            if row[1] > row[b as usize] {
                b = 1;
            }
            if row[2] > row[b as usize] {
                b = 2;
            }
            out.push(b);
        }
        out
    }

    fn predict_with_conf(&self, text: &str) -> (NeuralYomiPrediction, Vec<f32>) {
        let chars: Vec<char> = text.chars().collect();
        let total = chars.len();
        if total == 0 {
            return (
                NeuralYomiPrediction {
                    pinyin: Vec::new(),
                    breaks: Vec::new(),
                },
                Vec::new(),
            );
        }

        let mut pinyin = Vec::with_capacity(total);
        let mut confs = Vec::with_capacity(total);
        let mut breaks = Vec::with_capacity(total);

        for range in chunk_ranges(&chars, self.max_chars) {
            let chunk = &chars[range];
            let n = chunk.len();
            let (h, n_pad) = self.encode_chunk(chunk);
            for (local_i, &ch) in chunk.iter().enumerate() {
                if let Some(cands) = self.poly_candidates.get(&ch) {
                    let (best_sid, conf) = self.predict_poly_row(&h, local_i, cands);
                    pinyin.push(Some(self.syllables[best_sid].clone()));
                    confs.push(conf);
                } else {
                    pinyin.push(None);
                    confs.push(0.0);
                }
            }
            breaks.extend(self.predict_breaks(&h, n, n_pad));
        }

        debug_assert_eq!(pinyin.len(), total);
        debug_assert_eq!(confs.len(), total);
        debug_assert_eq!(breaks.len(), total);
        (NeuralYomiPrediction { pinyin, breaks }, confs)
    }

    fn predict(&self, text: &str) -> NeuralYomiPrediction {
        self.predict_with_conf(text).0
    }

    fn predict_poly_at(&self, text: &str, char_idx: usize) -> Option<String> {
        let chars: Vec<char> = text.chars().collect();
        let &ch = chars.get(char_idx)?;
        let cands = self.poly_candidates.get(&ch)?;
        for range in chunk_ranges(&chars, self.max_chars) {
            if range.contains(&char_idx) {
                let local_pos = char_idx - range.start;
                let (h, _) = self.encode_chunk(&chars[range]);
                let (best_sid, _) = self.predict_poly_row(&h, local_pos, cands);
                return Some(self.syllables[best_sid].clone());
            }
        }
        None
    }
}

/// Owned, thread-safe (`Send + Sync + 'static`) `mili-yomi-zh` neural polyphone & prosody model.
pub struct MiliYomiZh {
    inner: ManuallyDrop<MiliYomiZhInner<'static>>,
    _storage: OwnedAlignedBytes,
}

impl Drop for MiliYomiZh {
    fn drop(&mut self) {
        // SAFETY: `inner` holds slices borrowing `_storage`; dropping `inner` first ensures
        // zero dangling references when `_storage` is subsequently dropped.
        unsafe {
            ManuallyDrop::drop(&mut self.inner);
        }
    }
}

const _: fn() = || {
    fn assert_send_sync<T: Send + Sync + 'static>() {}
    assert_send_sync::<MiliYomiZh>();
};

impl MiliYomiZh {
    /// Load a `mili-yomi-zh` GGUF model from raw bytes (copied into an owned 4-byte-aligned buffer).
    pub fn from_bytes(bytes: &[u8]) -> Result<Self, String> {
        let storage = OwnedAlignedBytes::from_slice(bytes);
        // SAFETY: `storage` is owned by `Self`, never reallocates or moves its heap buffer, and
        // `Drop` drops `inner` strictly before `_storage`. On error, `gguf` is dropped before
        // `storage` returns and frees its allocation.
        let static_bytes = unsafe { storage.as_bytes_static() };
        let gguf = read(static_bytes)?;
        let inner = MiliYomiZhInner::from_gguf(&gguf)?;
        Ok(Self {
            inner: ManuallyDrop::new(inner),
            _storage: storage,
        })
    }

    /// Load a `mili-yomi-zh` GGUF model from disk.
    pub fn from_file(path: &Path) -> Result<Self, String> {
        let bytes = fs::read(path)
            .map_err(|e| format!("failed to read GGUF {}: {e}", path.display()))?;
        Self::from_bytes(&bytes)
    }

    /// Maximum single-window character length supported by the model's positional embeddings.
    pub fn max_chars(&self) -> usize {
        self.inner.max_chars
    }

    /// Predict polyphone readings and prosodic breaks (`0`/`1`/`2`) aligned 1:1 with `text.chars()`.
    ///
    /// Texts longer than `max_chars()` are cleanly chunked at punctuation or `max_chars()` boundaries.
    pub fn predict(&self, text: &str) -> NeuralYomiPrediction {
        self.inner.predict(text)
    }

    /// Predict polyphone readings, prosodic breaks, and per-character candidate softmax confidences.
    pub fn predict_with_conf(&self, text: &str) -> (NeuralYomiPrediction, Vec<f32>) {
        self.inner.predict_with_conf(text)
    }

    /// Predict the disambiguated syllable for a single character at `char_idx` in `text`.
    ///
    /// Returns `None` if `char_idx` is out of bounds or the character is not in the supervised
    /// polyphone candidate table.
    pub fn predict_poly_at(&self, text: &str, char_idx: usize) -> Option<String> {
        self.inner.predict_poly_at(text, char_idx)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn embedded_poly_candidates_has_exact_601_cpp_chars() {
        let raw = miniz_oxide::inflate::decompress_to_vec_zlib(POLY_CANDIDATES_ZLIB)
            .expect("valid embedded poly_candidates.txt.zlib");
        let text = String::from_utf8(raw).expect("valid UTF-8");
        let mut chars = Vec::new();
        for line in text.lines() {
            if line.trim().is_empty() {
                continue;
            }
            let (ch_str, syls_str) = line.split_once('\t').expect("tab-delimited row");
            let ch = ch_str.chars().next().unwrap();
            assert_eq!(ch_str.chars().count(), 1);
            assert!(syls_str.split(',').count() >= 2);
            chars.push(ch);
        }
        assert_eq!(chars.len(), 601);
        assert!(chars.contains(&'行'));
        assert!(chars.contains(&'重'));
        assert!(chars.contains(&'儿'));
        assert!(!chars.contains(&'一'));
        assert!(!chars.contains(&'不'));
    }

    #[test]
    fn chunk_ranges_covers_long_texts_cleanly() {
        let short: Vec<char> = "你好世界".chars().collect();
        assert_eq!(chunk_ranges(&short, 128), vec![0..4]);

        let with_punct: Vec<char> = "第一句话很长。第二句话也很长，还有第三句话。".chars().collect();
        let ranges = chunk_ranges(&with_punct, 10);
        assert_eq!(ranges[0], 0..7);
        let covered: usize = ranges.iter().map(|r| r.len()).sum();
        assert_eq!(covered, with_punct.len());
        for w in ranges.windows(2) {
            assert_eq!(w[0].end, w[1].start);
        }
        for r in &ranges {
            assert!(!r.is_empty() && r.len() <= 10);
        }

        let no_punct: Vec<char> = "中".repeat(25).chars().collect();
        let ranges = chunk_ranges(&no_punct, 10);
        assert_eq!(ranges, vec![0..10, 10..20, 20..25]);
    }
}
