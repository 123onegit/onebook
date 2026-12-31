//! Binary lexicon (`lexicon.bin.zlib`) and OpenCC T2S (`opencc_t2s.bin.zlib`) loaders.

use std::cmp::Ordering;

use crate::symbols::{ParsedSyllable, NO_INITIAL};
use crate::TextSpan;

static LEXICON_ZLIB: &[u8] = include_bytes!("../data/lexicon.bin.zlib");
static OPENCC_ZLIB: &[u8] = include_bytes!("../data/opencc_t2s.bin.zlib");

const BMP_START: u32 = 0x4E00;
const BMP_END: u32 = 0x9FFF;
const BMP_LEN: usize = (BMP_END - BMP_START + 1) as usize;

#[inline]
fn read_u16_le(bytes: &[u8], off: usize) -> u16 {
    u16::from_le_bytes([bytes[off], bytes[off + 1]])
}

#[inline]
fn read_u32_le(bytes: &[u8], off: usize) -> u32 {
    u32::from_le_bytes([bytes[off], bytes[off + 1], bytes[off + 2], bytes[off + 3]])
}

#[derive(Debug, Clone, Copy)]
pub struct SyllableEntry<'a> {
    pub initial: Option<u8>,
    pub final_id: u8,
    pub tone: u8,
    pub cpp_pinyin: &'a str,
}

impl SyllableEntry<'_> {
    pub fn to_parsed(self) -> ParsedSyllable {
        let base_len = self.cpp_pinyin.len().saturating_sub(1);
        ParsedSyllable {
            initial: self.initial,
            final_id: self.final_id,
            tone: self.tone,
            base_pinyin: self.cpp_pinyin[..base_len].to_string(),
        }
    }
}

pub struct Lexicon {
    data: Box<[u8]>,
    syl_count: usize,
    pub max_phrase_chars: usize,
    rare_count: usize,
    phrase_count: usize,
    syl_records_off: usize,
    cpp_blob_off: usize,
    bmp_off: usize,
    rare_off: usize,
    key_offsets_off: usize,
    syl_offsets_off: usize,
    key_blob_off: usize,
    syl_blob_off: usize,
}

impl Lexicon {
    pub fn load_embedded() -> Self {
        let data = miniz_oxide::inflate::decompress_to_vec_zlib(LEXICON_ZLIB)
            .expect("valid embedded lexicon.bin.zlib")
            .into_boxed_slice();
        let b: &[u8] = &data;
        assert!(&b[0..8] == b"ZHLEX001", "invalid lexicon.bin magic");
        let syl_count = read_u16_le(b, 8) as usize;
        let max_phrase_chars = read_u16_le(b, 10) as usize;
        let rare_count = read_u32_le(b, 12) as usize;
        let phrase_count = read_u32_le(b, 16) as usize;
        let cpp_blob_len = read_u32_le(b, 20) as usize;

        let syl_records_off = 24;
        let cpp_blob_off = syl_records_off + syl_count * 6;
        let bmp_off = cpp_blob_off + cpp_blob_len;
        let rare_off = bmp_off + BMP_LEN * 2;
        let key_offsets_off = rare_off + rare_count * 6;
        let syl_offsets_off = key_offsets_off + (phrase_count + 1) * 4;
        let blobs_header_off = syl_offsets_off + (phrase_count + 1) * 4;
        let key_blob_len = read_u32_le(b, blobs_header_off) as usize;
        let _syl_blob_len = read_u32_le(b, blobs_header_off + 4) as usize;
        let key_blob_off = blobs_header_off + 8;
        let syl_blob_off = key_blob_off + key_blob_len;

        Self {
            data,
            syl_count,
            max_phrase_chars,
            rare_count,
            phrase_count,
            syl_records_off,
            cpp_blob_off,
            bmp_off,
            rare_off,
            key_offsets_off,
            syl_offsets_off,
            key_blob_off,
            syl_blob_off,
        }
    }

    pub fn phrase_count(&self) -> usize {
        self.phrase_count
    }

    pub fn syllable_count(&self) -> usize {
        self.syl_count
    }

    #[inline]
    pub fn syllable(&self, id: u16) -> SyllableEntry<'_> {
        let idx = id as usize;
        debug_assert!(idx < self.syl_count);
        let rec_off = self.syl_records_off + idx * 6;
        let b: &[u8] = &self.data;
        let init_raw = b[rec_off];
        let final_id = b[rec_off + 1];
        let tone = b[rec_off + 2];
        let cpp_len = b[rec_off + 3] as usize;
        let cpp_rel = read_u16_le(b, rec_off + 4) as usize;
        let start = self.cpp_blob_off + cpp_rel;
        let cpp_pinyin =
            std::str::from_utf8(&b[start..start + cpp_len]).expect("ASCII cpp pinyin");
        SyllableEntry {
            initial: if init_raw == NO_INITIAL {
                None
            } else {
                Some(init_raw)
            },
            final_id,
            tone,
            cpp_pinyin,
        }
    }

    pub fn lookup_char_id(&self, ch: char) -> Option<u16> {
        let cp = ch as u32;
        let b: &[u8] = &self.data;
        if (BMP_START..=BMP_END).contains(&cp) {
            let off = self.bmp_off + ((cp - BMP_START) as usize) * 2;
            let sid = read_u16_le(b, off);
            if sid != 0xFFFF {
                return Some(sid);
            }
            return None;
        }
        let mut lo = 0usize;
        let mut hi = self.rare_count;
        while lo < hi {
            let mid = lo + (hi - lo) / 2;
            let off = self.rare_off + mid * 6;
            let mid_cp = read_u32_le(b, off);
            match mid_cp.cmp(&cp) {
                Ordering::Less => lo = mid + 1,
                Ordering::Greater => hi = mid,
                Ordering::Equal => return Some(read_u16_le(b, off + 4)),
            }
        }
        None
    }

    pub fn lookup_char(&self, ch: char) -> Option<SyllableEntry<'_>> {
        self.lookup_char_id(ch).map(|id| self.syllable(id))
    }

    /// O(log N) lookup in the delta-filtered phrase table.
    pub fn lookup_phrase(&self, phrase: &str) -> Option<Vec<SyllableEntry<'_>>> {
        // Suppress archaic / rare 2-char upstream entries that corrupt modern Mandarin:
        // - `将将` (classical `qiang1 qiang1` vs modern `jiang1 jiang1`)
        // - `的的` / `了了` (rare literary `di2 di2` / `liao3 liao3` vs emphatic repeated particles;
        //   real lexical compounds like `目的`, `的确`, `的的喀喀湖`, `了解`, `不了了之`, `不甚了了`
        //   remain intact as separate entries).
        if matches!(phrase, "将将" | "的的" | "了了") {
            return None;
        }
        let target = phrase.as_bytes();
        let b: &[u8] = &self.data;
        let mut lo = 0usize;
        let mut hi = self.phrase_count;
        while lo < hi {
            let mid = lo + (hi - lo) / 2;
            let k_start = read_u32_le(b, self.key_offsets_off + mid * 4) as usize;
            let k_end = read_u32_le(b, self.key_offsets_off + (mid + 1) * 4) as usize;
            let mid_key = &b[self.key_blob_off + k_start..self.key_blob_off + k_end];
            match mid_key.cmp(target) {
                Ordering::Less => lo = mid + 1,
                Ordering::Greater => hi = mid,
                Ordering::Equal => {
                    let s_start = read_u32_le(b, self.syl_offsets_off + mid * 4) as usize;
                    let s_end = read_u32_le(b, self.syl_offsets_off + (mid + 1) * 4) as usize;
                    let mut out = Vec::with_capacity(s_end - s_start);
                    for i in s_start..s_end {
                        let sid = read_u16_le(b, self.syl_blob_off + i * 2);
                        out.push(self.syllable(sid));
                    }
                    // Reject corrupt upstream entries where `什么` is not `shen2 me5`
                    // (e.g. `说什么`, `做什么`, `可什么` mapped to `shi2 mo3`).
                    if let Some(byte_pos) = phrase.find("什么") {
                        let char_pos = phrase[..byte_pos].chars().count();
                        if out.get(char_pos).map(|s| s.cpp_pinyin) != Some("shen2")
                            || out.get(char_pos + 1).map(|s| s.cpp_pinyin) != Some("me5")
                        {
                            return None;
                        }
                    }
                    return Some(out);
                }
            }
        }
        None
    }

    pub fn has_phrase(&self, phrase: &str) -> bool {
        let target = phrase.as_bytes();
        let b: &[u8] = &self.data;
        let mut lo = 0usize;
        let mut hi = self.phrase_count;
        while lo < hi {
            let mid = lo + (hi - lo) / 2;
            let k_start = read_u32_le(b, self.key_offsets_off + mid * 4) as usize;
            let k_end = read_u32_le(b, self.key_offsets_off + (mid + 1) * 4) as usize;
            let mid_key = &b[self.key_blob_off + k_start..self.key_blob_off + k_end];
            match mid_key.cmp(target) {
                Ordering::Less => lo = mid + 1,
                Ordering::Greater => hi = mid,
                Ordering::Equal => return true,
            }
        }
        false
    }
}

pub struct OpenCcT2S {
    data: Box<[u8]>,
    char_count: usize,
    phrase_count: usize,
    max_phrase_chars: usize,
    chars_off: usize,
    src_offsets_off: usize,
    dst_offsets_off: usize,
    src_blob_off: usize,
    dst_blob_off: usize,
}

impl OpenCcT2S {
    pub fn load_embedded() -> Self {
        let data = miniz_oxide::inflate::decompress_to_vec_zlib(OPENCC_ZLIB)
            .expect("valid embedded opencc_t2s.bin.zlib")
            .into_boxed_slice();
        let b: &[u8] = &data;
        assert!(&b[0..8] == b"ZHT2S001", "invalid opencc_t2s.bin magic");
        let char_count = read_u32_le(b, 8) as usize;
        let phrase_count = read_u32_le(b, 12) as usize;
        let max_phrase_chars = read_u16_le(b, 16) as usize;

        let chars_off = 20;
        let src_offsets_off = chars_off + char_count * 8;
        let dst_offsets_off = src_offsets_off + (phrase_count + 1) * 4;
        let blobs_header_off = dst_offsets_off + (phrase_count + 1) * 4;
        let src_blob_len = read_u32_le(b, blobs_header_off) as usize;
        let _dst_blob_len = read_u32_le(b, blobs_header_off + 4) as usize;
        let src_blob_off = blobs_header_off + 8;
        let dst_blob_off = src_blob_off + src_blob_len;

        Self {
            data,
            char_count,
            phrase_count,
            max_phrase_chars,
            chars_off,
            src_offsets_off,
            dst_offsets_off,
            src_blob_off,
            dst_blob_off,
        }
    }

    fn lookup_phrase(&self, s: &str) -> Option<&str> {
        let target = s.as_bytes();
        let b: &[u8] = &self.data;
        let mut lo = 0usize;
        let mut hi = self.phrase_count;
        while lo < hi {
            let mid = lo + (hi - lo) / 2;
            let s_start = read_u32_le(b, self.src_offsets_off + mid * 4) as usize;
            let s_end = read_u32_le(b, self.src_offsets_off + (mid + 1) * 4) as usize;
            let mid_key = &b[self.src_blob_off + s_start..self.src_blob_off + s_end];
            match mid_key.cmp(target) {
                Ordering::Less => lo = mid + 1,
                Ordering::Greater => hi = mid,
                Ordering::Equal => {
                    let d_start = read_u32_le(b, self.dst_offsets_off + mid * 4) as usize;
                    let d_end = read_u32_le(b, self.dst_offsets_off + (mid + 1) * 4) as usize;
                    return std::str::from_utf8(
                        &b[self.dst_blob_off + d_start..self.dst_blob_off + d_end],
                    )
                    .ok();
                }
            }
        }
        None
    }

    fn lookup_char(&self, ch: char) -> char {
        let cp = ch as u32;
        let b: &[u8] = &self.data;
        let mut lo = 0usize;
        let mut hi = self.char_count;
        while lo < hi {
            let mid = lo + (hi - lo) / 2;
            let off = self.chars_off + mid * 8;
            let mid_cp = read_u32_le(b, off);
            match mid_cp.cmp(&cp) {
                Ordering::Less => lo = mid + 1,
                Ordering::Greater => hi = mid,
                Ordering::Equal => {
                    let dst_cp = read_u32_le(b, off + 4);
                    return char::from_u32(dst_cp).unwrap_or(ch);
                }
            }
        }
        ch
    }

    /// Convert Traditional Chinese text to Simplified Chinese using longest-match TSPhrases + TSCharacters.
    pub fn convert(&self, text: &str) -> String {
        if text.is_ascii() {
            return text.to_string();
        }
        let char_offsets: Vec<usize> = text.char_indices().map(|(i, _)| i).collect();
        let n = char_offsets.len();
        let mut out = String::with_capacity(text.len());
        let mut i = 0usize;
        while i < n {
            let start_byte = char_offsets[i];
            let max_len = self.max_phrase_chars.min(n - i);
            let mut matched = false;
            for len in (2..=max_len).rev() {
                let end_byte = if i + len < n {
                    char_offsets[i + len]
                } else {
                    text.len()
                };
                if let Some(repl) = self.lookup_phrase(&text[start_byte..end_byte]) {
                    out.push_str(repl);
                    i += len;
                    matched = true;
                    break;
                }
            }
            if !matched {
                let ch = text[start_byte..].chars().next().unwrap();
                out.push(self.lookup_char(ch));
                i += 1;
            }
        }
        out
    }

    pub fn convert_with_spans(&self, text: &str, char_spans: &[TextSpan]) -> (String, Vec<TextSpan>) {
        if text.is_ascii() {
            return (text.to_string(), char_spans.to_vec());
        }
        let char_offsets: Vec<usize> = text.char_indices().map(|(i, _)| i).collect();
        let n = char_offsets.len();
        debug_assert_eq!(n, char_spans.len());
        let mut out = String::with_capacity(text.len());
        let mut out_spans = Vec::with_capacity(n);
        let mut i = 0usize;
        while i < n {
            let start_byte = char_offsets[i];
            let max_len = self.max_phrase_chars.min(n - i);
            let mut matched = false;
            for len in (2..=max_len).rev() {
                let end_byte = if i + len < n {
                    char_offsets[i + len]
                } else {
                    text.len()
                };
                if let Some(repl) = self.lookup_phrase(&text[start_byte..end_byte]) {
                    out.push_str(repl);
                    let repl_chars = repl.chars().count();
                    if repl_chars == len {
                        out_spans.extend_from_slice(&char_spans[i..i + len]);
                    } else {
                        let merged = char_spans[i].merge(char_spans[i + len - 1]);
                        for _ in 0..repl_chars {
                            out_spans.push(merged);
                        }
                    }
                    i += len;
                    matched = true;
                    break;
                }
            }
            if !matched {
                let ch = text[start_byte..].chars().next().unwrap();
                out.push(self.lookup_char(ch));
                out_spans.push(char_spans[i]);
                i += 1;
            }
        }
        debug_assert_eq!(out.chars().count(), out_spans.len());
        (out, out_spans)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn lexicon_lookups() {
        let lex = Lexicon::load_embedded();
        assert!(lex.phrase_count() > 30_000);
        assert_eq!(lex.lookup_char('〇').unwrap().cpp_pinyin, "ling2");
        assert_eq!(lex.lookup_char('中').unwrap().cpp_pinyin, "zhong1");
        let bank = lex.lookup_phrase("银行").unwrap();
        assert_eq!(bank[0].cpp_pinyin, "yin2");
        assert_eq!(bank[1].cpp_pinyin, "hang2");
        let ele = lex.lookup_phrase("电子").unwrap();
        assert_eq!(ele[0].cpp_pinyin, "dian4");
        assert_eq!(ele[1].cpp_pinyin, "zi3");
        let thing = lex.lookup_phrase("东西").unwrap();
        assert_eq!(thing[0].cpp_pinyin, "dong1");
        assert_eq!(thing[1].cpp_pinyin, "xi5");
    }

    #[test]
    fn opencc_t2s_conversion() {
        let cc = OpenCcT2S::load_embedded();
        assert_eq!(cc.convert("臺灣"), "台湾");
        assert_eq!(cc.convert("閱讀"), "阅读");
        assert_eq!(cc.convert("電話"), "电话");
        assert_eq!(cc.convert("圖書館"), "图书馆");
        assert_eq!(cc.convert("繁體中文"), "繁体中文");
        assert_eq!(cc.convert("專業"), "专业");
        assert_eq!(cc.convert("一目瞭然"), "一目了然");
    }
}
