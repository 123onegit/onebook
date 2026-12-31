//! Pure-Rust frontend ported faithfully from `chibi-runtime/js/frontend.js`
//! and `chibi-runtime/js/tts.mjs`, extended with multi-layout support (`ja-l1-1`,
//! `zh-l1-1`) and UTF-16 source-span tracking for frame-accurate timestamps.
use std::collections::{HashMap, HashSet};

use unicode_normalization::UnicodeNormalization;

const PAD: &str = "<pad>";
const BOS: &str = "<bos>";
const EOS: &str = "<eos>";
const SP: &str = "<sp>";
const UNK: &str = "<unk>";

const LAYOUT_JA_L1_1: &str = "ja-l1-1";
const LAYOUT_ZH_L1_1: &str = "zh-l1-1";
const DEVOICE_V2: &str = "devoice-v2";
const DEVOICE_NONE: &str = "none";

const HIGH: u8 = 2;
const FALL: u8 = 3;

const ENDS: &str = "。．！？!?…";
const OPENING: &str = "「『（(【〈《“‘";
const CLOSING: &str = "」』）)】〉》\"'”’";

fn is_ja_punctuation(s: &str) -> bool {
    matches!(s, "_" | "?" | "!")
}

fn is_zh_non_phone(s: &str) -> bool {
    matches!(s, "#1" | "#2" | "," | "." | "?" | "!" | "—" | "…")
}

fn is_punctuation(s: &str) -> bool {
    is_ja_punctuation(s)
}

fn is_final(s: &str) -> bool {
    matches!(s, "_" | "?" | "!" | "<eos>")
}

fn is_mora_end(s: &str) -> bool {
    matches!(s, "a" | "i" | "u" | "e" | "o" | "A" | "I" | "U" | "E" | "O" | "N" | "cl")
}

fn is_voiceless_onset(s: &str) -> bool {
    matches!(
        s,
        "k" | "s" | "t" | "h" | "p" | "f" | "sh" | "ch" | "ts" | "ky" | "hy" | "py" | "fy" | "ty" | "kw"
    )
}

fn is_fricative(s: &str) -> bool {
    matches!(s, "s" | "sh" | "h" | "f" | "hy" | "fy")
}

fn is_space(c: char) -> bool {
    c.is_whitespace() || c == '\u{FEFF}'
}

fn is_decimal_digit(c: char) -> bool {
    c.is_ascii_digit() || ('\u{FF10}'..='\u{FF19}').contains(&c)
}

fn has_letter_or_number(s: &str) -> bool {
    s.chars().any(|c| c.is_alphabetic() || c.is_numeric())
}

fn collapse_spaces(line: &str) -> String {
    let mut out = String::with_capacity(line.len());
    let mut in_space = false;
    for c in line.chars() {
        if is_space(c) {
            if !in_space {
                out.push(' ');
                in_space = true;
            }
        } else {
            out.push(c);
            in_space = false;
        }
    }
    out.trim().to_string()
}

fn is_decimal_point(chars: &[char], i: usize) -> bool {
    chars[i] == '．'
        && i > 0
        && i + 1 < chars.len()
        && is_decimal_digit(chars[i - 1])
        && is_decimal_digit(chars[i + 1])
}

/// Split Japanese text into sentences, matching `frontend.js`'s `sentences()`.
pub fn sentences(text: &str) -> Vec<String> {
    let mut parts: Vec<String> = Vec::new();
    for line in text.split(['\r', '\n']) {
        let collapsed = collapse_spaces(line);
        let chars: Vec<char> = collapsed.chars().collect();
        let mut current = String::new();
        let mut depth: usize = 0;
        let mut ended = false;
        for (i, &ch) in chars.iter().enumerate() {
            if ended && (CLOSING.contains(ch) || ENDS.contains(ch)) {
                if let Some(last) = parts.last_mut() {
                    last.push(ch);
                }
                continue;
            }
            ended = false;
            current.push(ch);
            if OPENING.contains(ch) {
                depth += 1;
            } else if CLOSING.contains(ch) && depth > 0 {
                depth -= 1;
            } else if ENDS.contains(ch) && depth == 0 && !is_decimal_point(&chars, i) {
                parts.push(std::mem::take(&mut current));
                ended = true;
            }
        }
        if !current.trim().is_empty() {
            parts.push(current);
        }
    }

    let mut merged: Vec<String> = Vec::new();
    for part in parts {
        if !merged.is_empty() && !has_letter_or_number(&part) {
            merged.last_mut().unwrap().push_str(&part);
        } else {
            merged.push(part);
        }
    }

    merged
        .into_iter()
        .filter(|part| has_letter_or_number(part))
        .map(|part| part.trim().to_string())
        .collect()
}

/// Append `。` when `text` ends without a terminal mark, matching `frontend.js`'s `finished()`.
pub fn finished(text: &str) -> String {
    let body = text.trim_end_matches(is_space);
    if body.is_empty() {
        return text.to_string();
    }
    let chars: Vec<char> = body.chars().collect();
    let mut end = chars.len();
    while end > 0 && CLOSING.contains(chars[end - 1]) {
        end -= 1;
    }
    if end > 0 {
        let last = chars[end - 1];
        if ENDS.contains(last) || matches!(last, '、' | '，' | ',') {
            return text.to_string();
        }
    }
    format!("{body}。")
}

/// Split an overlong sentence at clause punctuation or into two character halves,
/// matching `frontend.js`'s `shorter()`.
pub fn shorter(text: &str) -> Vec<String> {
    let mut pieces = Vec::new();
    let mut start = 0;
    for (idx, ch) in text.char_indices() {
        if matches!(ch, '、' | '，' | ',' | '；' | ';' | '：' | ':') {
            let end = idx + ch.len_utf8();
            if end > start {
                pieces.push(text[start..end].to_string());
            }
            start = end;
        }
    }
    if start < text.len() {
        pieces.push(text[start..].to_string());
    }
    if pieces.len() > 1 {
        return pieces;
    }

    let chars: Vec<char> = text.chars().collect();
    if chars.len() < 2 {
        return Vec::new();
    }
    let half = chars.len().div_ceil(2);
    vec![
        chars[..half].iter().collect(),
        chars[half..].iter().collect(),
    ]
}

/// Text paired with per-character UTF-16 `(start, end)` ranges in the original caller string.
///
/// `None` marks synthetic characters introduced by preprocessing (such as an appended `。`).
/// Invariant: `char_spans.len() == text.chars().count()`.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct TrackedText {
    pub text: String,
    pub char_spans: Vec<Option<(u32, u32)>>,
}

impl TrackedText {
    pub fn new() -> Self {
        Self {
            text: String::new(),
            char_spans: Vec::new(),
        }
    }

    pub fn from_original(original: &str) -> Self {
        let mut char_spans = Vec::with_capacity(original.chars().count());
        let mut utf16_pos: u32 = 0;
        for ch in original.chars() {
            let len16 = ch.len_utf16() as u32;
            char_spans.push(Some((utf16_pos, utf16_pos + len16)));
            utf16_pos += len16;
        }
        Self {
            text: original.to_owned(),
            char_spans,
        }
    }

    fn push(&mut self, ch: char, span: Option<(u32, u32)>) {
        self.text.push(ch);
        self.char_spans.push(span);
    }

    fn append(&mut self, other: TrackedText) {
        self.text.push_str(&other.text);
        self.char_spans.extend(other.char_spans);
    }

    pub fn trim(&self) -> Self {
        let chars: Vec<char> = self.text.chars().collect();
        let mut start = 0;
        while start < chars.len() && chars[start].is_whitespace() {
            start += 1;
        }
        let mut end = chars.len();
        while end > start && chars[end - 1].is_whitespace() {
            end -= 1;
        }
        Self {
            text: chars[start..end].iter().collect(),
            char_spans: self.char_spans[start..end].to_vec(),
        }
    }

    pub fn slice_chars(&self, start: usize, end: usize) -> Self {
        let text: String = self.text.chars().skip(start).take(end - start).collect();
        Self {
            text,
            char_spans: self.char_spans[start..end].to_vec(),
        }
    }
}

impl Default for TrackedText {
    fn default() -> Self {
        Self::new()
    }
}

fn merge_spans(spans: &[Option<(u32, u32)>]) -> Option<(u32, u32)> {
    let mut merged: Option<(u32, u32)> = None;
    for &span in spans {
        if let Some((s, e)) = span {
            merged = Some(match merged {
                Some((ms, me)) => (ms.min(s), me.max(e)),
                None => (s, e),
            });
        }
    }
    merged
}

fn collapse_spaces_tracked(line: &TrackedText) -> TrackedText {
    let mut text = String::with_capacity(line.text.len());
    let mut char_spans: Vec<Option<(u32, u32)>> = Vec::with_capacity(line.char_spans.len());
    let mut in_space = false;
    for (ch, &span) in line.text.chars().zip(&line.char_spans) {
        if is_space(ch) {
            if !in_space {
                text.push(' ');
                char_spans.push(span);
                in_space = true;
            } else if let Some(last) = char_spans.last_mut() {
                *last = merge_spans(&[*last, span]);
            }
        } else {
            text.push(ch);
            char_spans.push(span);
            in_space = false;
        }
    }
    TrackedText { text, char_spans }.trim()
}

/// Append `。` (with `None` span) when `original` ends without a terminal mark, matching [`finished`].
pub fn finished_tracked(original: &str) -> TrackedText {
    let mut tracked = TrackedText::from_original(original);
    let body = original.trim_end_matches(is_space);
    if body.is_empty() {
        return tracked;
    }
    let body_chars: Vec<char> = body.chars().collect();
    let mut end = body_chars.len();
    while end > 0 && CLOSING.contains(body_chars[end - 1]) {
        end -= 1;
    }
    if end > 0 {
        let last = body_chars[end - 1];
        if ENDS.contains(last) || matches!(last, '、' | '，' | ',') {
            return tracked;
        }
    }
    let body_len = body_chars.len();
    tracked.text.truncate(body.len());
    tracked.char_spans.truncate(body_len);
    tracked.push('。', None);
    tracked
}

/// Split tracked text into sentences, matching [`sentences`] while preserving original UTF-16 spans.
pub fn sentences_tracked(tracked: &TrackedText) -> Vec<TrackedText> {
    let mut lines: Vec<TrackedText> = Vec::new();
    let mut current_line = TrackedText::new();
    for (ch, &span) in tracked.text.chars().zip(&tracked.char_spans) {
        if ch == '\r' || ch == '\n' {
            lines.push(std::mem::take(&mut current_line));
        } else {
            current_line.push(ch, span);
        }
    }
    lines.push(current_line);

    let mut parts: Vec<TrackedText> = Vec::new();
    for line in &lines {
        let collapsed = collapse_spaces_tracked(line);
        let chars: Vec<char> = collapsed.text.chars().collect();
        let mut current = TrackedText::new();
        let mut depth: usize = 0;
        let mut ended = false;
        for (i, (&ch, &span)) in chars.iter().zip(&collapsed.char_spans).enumerate() {
            if ended && (CLOSING.contains(ch) || ENDS.contains(ch)) {
                if let Some(last) = parts.last_mut() {
                    last.push(ch, span);
                }
                continue;
            }
            ended = false;
            current.push(ch, span);
            if OPENING.contains(ch) {
                depth += 1;
            } else if CLOSING.contains(ch) && depth > 0 {
                depth -= 1;
            } else if ENDS.contains(ch) && depth == 0 && !is_decimal_point(&chars, i) {
                parts.push(std::mem::take(&mut current));
                ended = true;
            }
        }
        if !current.text.trim().is_empty() {
            parts.push(current);
        }
    }

    let mut merged: Vec<TrackedText> = Vec::new();
    for part in parts {
        if !merged.is_empty() && !has_letter_or_number(&part.text) {
            merged.last_mut().unwrap().append(part);
        } else {
            merged.push(part);
        }
    }

    merged
        .into_iter()
        .filter(|part| has_letter_or_number(&part.text))
        .map(|part| part.trim())
        .collect()
}

/// Split an overlong tracked sentence at clause punctuation or into two character halves,
/// matching [`shorter`] while preserving original UTF-16 spans.
pub fn shorter_tracked(tracked: &TrackedText) -> Vec<TrackedText> {
    let chars: Vec<char> = tracked.text.chars().collect();
    let mut pieces = Vec::new();
    let mut start = 0;
    for (idx, &ch) in chars.iter().enumerate() {
        if matches!(ch, '、' | '，' | ',' | '；' | ';' | '：' | ':') {
            let end = idx + 1;
            if end > start {
                pieces.push(tracked.slice_chars(start, end));
            }
            start = end;
        }
    }
    if start < chars.len() {
        pieces.push(tracked.slice_chars(start, chars.len()));
    }
    if pieces.len() > 1 {
        return pieces;
    }

    if chars.len() < 2 {
        return Vec::new();
    }
    let half = chars.len().div_ceil(2);
    vec![
        tracked.slice_chars(0, half),
        tracked.slice_chars(half, chars.len()),
    ]
}

fn is_nfkc_chunk_boundary(c: char) -> bool {
    let mut first: Option<char> = None;
    unicode_normalization::char::decompose_compatible(c, |d| {
        if first.is_none() {
            first = Some(d);
        }
    });
    let Some(first) = first else {
        return false;
    };
    unicode_normalization::char::canonical_combining_class(first) == 0
        && !matches!(first, '\u{1160}'..='\u{11FF}')
}

/// Normalize `tracked` to NFKC while preserving exact UTF-16 source spans across 1->1, 1->N,
/// M->1, combining marks, and supplementary-plane surrogate pairs.
///
/// Guarantees `result.text == tracked.text.nfkc().collect::<String>()` and
/// `result.char_spans.len() == result.text.chars().count()`.
pub fn nfkc_tracked(tracked: &TrackedText) -> TrackedText {
    if tracked.text.is_empty() {
        return TrackedText::new();
    }
    let expected: String = tracked.text.nfkc().collect();
    let chars: Vec<char> = tracked.text.chars().collect();

    let mut out_text = String::with_capacity(expected.len());
    let mut out_spans: Vec<Option<(u32, u32)>> = Vec::with_capacity(expected.chars().count());

    let mut chunk_start = 0;
    while chunk_start < chars.len() {
        let mut chunk_end = chunk_start + 1;
        while chunk_end < chars.len() && !is_nfkc_chunk_boundary(chars[chunk_end]) {
            chunk_end += 1;
        }
        let chunk_str: String = chars[chunk_start..chunk_end].iter().collect();
        let chunk_span = merge_spans(&tracked.char_spans[chunk_start..chunk_end]);
        for norm_ch in chunk_str.nfkc() {
            out_text.push(norm_ch);
            out_spans.push(chunk_span);
        }
        chunk_start = chunk_end;
    }

    if out_text == expected {
        return TrackedText {
            text: out_text,
            char_spans: out_spans,
        };
    }

    align_mismatched_nfkc_spans(&out_text, &out_spans, expected, &tracked.char_spans)
}

fn align_mismatched_nfkc_spans(
    out_text: &str,
    out_spans: &[Option<(u32, u32)>],
    expected: String,
    fallback_spans: &[Option<(u32, u32)>],
) -> TrackedText {
    let out_chars: Vec<char> = out_text.chars().collect();
    let exp_chars: Vec<char> = expected.chars().collect();
    let prefix = out_chars
        .iter()
        .zip(exp_chars.iter())
        .take_while(|(a, b)| a == b)
        .count();
    let max_suffix = (out_chars.len() - prefix).min(exp_chars.len() - prefix);
    let suffix = out_chars[prefix..]
        .iter()
        .rev()
        .zip(exp_chars[prefix..].iter().rev())
        .take(max_suffix)
        .take_while(|(a, b)| a == b)
        .count();
    let mid_span = merge_spans(&out_spans[prefix..out_spans.len() - suffix])
        .or_else(|| merge_spans(fallback_spans));
    let mut fixed_spans = Vec::with_capacity(exp_chars.len());
    fixed_spans.extend_from_slice(&out_spans[..prefix]);
    fixed_spans.resize(exp_chars.len() - suffix, mid_span);
    fixed_spans.extend_from_slice(&out_spans[out_spans.len() - suffix..]);
    TrackedText {
        text: expected,
        char_spans: fixed_spans,
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ModelInput {
    pub symbols: Vec<String>,
    pub ids: Vec<usize>,
    pub stress: Vec<usize>,
    pub unknown: Vec<String>,
}

pub struct Frontend {
    id_map: HashMap<String, usize>,
    phones: HashSet<String>,
    unk_id: usize,
    layout: String,
    devoice_rule: String,
}

impl Frontend {
    pub fn new(symbols: &[String]) -> Result<Self, String> {
        Self::for_layout(symbols, LAYOUT_JA_L1_1, DEVOICE_V2)
    }

    pub fn for_layout(
        symbols: &[String],
        layout: &str,
        devoice_rule: &str,
    ) -> Result<Self, String> {
        if !matches!(devoice_rule, DEVOICE_V2 | DEVOICE_NONE) {
            return Err(format!(
                "unsupported devoice rule '{devoice_rule}'; expected '{DEVOICE_V2}' or '{DEVOICE_NONE}'"
            ));
        }
        let id_map: HashMap<String, usize> = symbols
            .iter()
            .enumerate()
            .map(|(idx, sym)| (sym.clone(), idx))
            .collect();
        let unk_id = *id_map
            .get(UNK)
            .ok_or_else(|| format!("model symbol inventory lacks {UNK}"))?;
        let phones = symbols
            .iter()
            .filter(|s| {
                let sym = s.as_str();
                if matches!(sym, PAD | BOS | EOS | SP | UNK) {
                    return false;
                }
                match layout {
                    LAYOUT_ZH_L1_1 => !is_zh_non_phone(sym),
                    _ => !is_ja_punctuation(sym),
                }
            })
            .cloned()
            .collect();
        Ok(Self {
            id_map,
            phones,
            unk_id,
            layout: layout.to_owned(),
            devoice_rule: devoice_rule.to_owned(),
        })
    }

    /// Validate layer-1 input (`ja-l1-1`, `zh-l1-1`, etc.) and convert it into model token ids
    /// and stress marks, applying `devoice-v2` when configured and adapting pitch levels for
    /// `pitch_values`.
    pub fn from_layer1(
        &self,
        layer_symbols: &[String],
        pitch: &[u8],
        pitch_values: usize,
    ) -> Result<Option<ModelInput>, String> {
        if layer_symbols.len() != pitch.len() {
            return Err(format!(
                "layer 1 needs as many pitch values as symbols; got {} symbols and {} pitch values",
                layer_symbols.len(),
                pitch.len()
            ));
        }
        if layer_symbols.is_empty() {
            return Ok(None);
        }
        if layer_symbols.first().map(String::as_str) != Some(BOS)
            || layer_symbols.last().map(String::as_str) != Some(EOS)
        {
            return Err("layer 1 must start with <bos> and end with <eos>".into());
        }
        if pitch_values == 0 {
            return Err("model pitch_values must be positive".into());
        }

        let is_ja = self.layout == LAYOUT_JA_L1_1;
        if is_ja {
            if let Some(&wrong) = pitch.iter().find(|&&v| v > FALL) {
                return Err(format!(
                    "layer 1 has pitch value {wrong}; expected 0, 1, 2 or 3"
                ));
            }
        } else if let Some(&wrong) = pitch.iter().find(|&&v| (v as usize) >= pitch_values) {
            return Err(format!(
                "layer 1 has pitch value {wrong}; expected 0..{}",
                pitch_values - 1
            ));
        }

        let mut unknown = Vec::new();
        let mut named = Vec::with_capacity(layer_symbols.len());
        let mut has_pronounceable = false;
        for sym in layer_symbols {
            if self.id_map.contains_key(sym) {
                if self.phones.contains(sym) || sym == UNK {
                    has_pronounceable = true;
                }
                named.push(sym.clone());
            } else {
                unknown.push(sym.clone());
                has_pronounceable = true;
                named.push(UNK.to_string());
            }
        }
        if !has_pronounceable {
            return Ok(None);
        }

        let devoiced = if self.devoice_rule == DEVOICE_V2 {
            self.devoice(&named, pitch)
        } else {
            named
        };
        let stress: Vec<usize> = if is_ja && pitch_values != 4 {
            pitch
                .iter()
                .map(|&p| if p == FALL { HIGH as usize } else { p as usize })
                .collect()
        } else {
            pitch.iter().map(|&p| p as usize).collect()
        };
        let ids: Vec<usize> = devoiced
            .iter()
            .map(|s| self.id_map.get(s).copied().unwrap_or(self.unk_id))
            .collect();

        Ok(Some(ModelInput {
            symbols: devoiced,
            ids,
            stress,
            unknown,
        }))
    }

    /// Rule `devoice-v2` ported line-for-line from `frontend.js`.
    pub fn devoice(&self, symbols: &[String], stress: &[u8]) -> Vec<String> {
        struct Mora<'a> {
            onset: Vec<&'a str>,
            end: usize,
            pitch: u8,
            after: &'a str,
        }

        let mut morae: Vec<Mora<'_>> = Vec::new();
        let mut onset: Vec<&str> = Vec::new();
        for (i, sym) in symbols.iter().enumerate() {
            let s = sym.as_str();
            if s == SP || s == EOS || is_punctuation(s) {
                if let Some(last) = morae.last_mut()
                    && (last.after.is_empty() || last.after == SP)
                {
                    last.after = s;
                }
                continue;
            }
            if is_mora_end(s) {
                morae.push(Mora {
                    onset: std::mem::take(&mut onset),
                    end: i,
                    pitch: stress[i],
                    after: "",
                });
            } else if self.phones.contains(s) {
                onset.push(s);
            }
        }

        let mut out = symbols.to_vec();
        let mut done = vec![false; morae.len()];

        let candidate = |m: &Mora<'_>, out: &[String]| -> bool {
            let vowel = out[m.end].as_str();
            (vowel == "i" || vowel == "u")
                && m.onset
                    .last()
                    .is_some_and(|&o| is_voiceless_onset(o))
        };

        let can_go = |k: usize, out: &[String]| -> bool {
            let m = &morae[k];
            if is_final(m.after) || k + 1 == morae.len() {
                return m.onset.last().copied() == Some("s") && out[m.end] == "u";
            }
            let next = &morae[k + 1];
            m.pitch != FALL
                && symbols[next.end] != "cl"
                && next.onset.first().is_some_and(|&o| is_voiceless_onset(o))
        };

        let mut k = 0;
        while k < morae.len() {
            if !candidate(&morae[k], &out) || (k > 0 && done[k - 1]) || !can_go(k, &out) {
                k += 1;
                continue;
            }
            if k + 1 < morae.len() {
                let next = &morae[k + 1];
                if !is_final(morae[k].after)
                    && next.onset.first().is_some_and(|&o| is_fricative(o))
                    && candidate(next, &out)
                    && can_go(k + 1, &out)
                {
                    done[k + 1] = true;
                    k += 2;
                    continue;
                }
            }
            done[k] = true;
            k += 1;
        }

        for (j, m) in morae.iter().enumerate() {
            if done[j] {
                out[m.end] = out[m.end].to_ascii_uppercase();
            }
        }
        out
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn test_inventory() -> Vec<String> {
        [
            "<pad>", "<bos>", "<eos>", "<sp>", "<unk>", "_", "?", "!", "a", "i", "u", "e", "o",
            "A", "I", "U", "E", "O", "N", "cl", "k", "g", "s", "z", "t", "d", "n", "h", "b", "p",
            "m", "y", "r", "w", "f", "v", "sh", "j", "ch", "ts", "ky", "gy", "ny", "hy", "by",
            "py", "my", "ry", "fy", "ty", "dy", "kw", "gw",
        ]
        .into_iter()
        .map(String::from)
        .collect()
    }

    #[test]
    fn sentences_handles_japanese_punctuation_quotes_and_decimals() {
        assert_eq!(
            sentences("こんにちは。元気ですか？「行こう！」と言った。"),
            vec!["こんにちは。", "元気ですか？", "「行こう！」と言った。"]
        );
        assert_eq!(
            sentences("今日は１．５キロ歩いた。すごい！？"),
            vec!["今日は１．５キロ歩いた。", "すごい！？"]
        );
        assert_eq!(
            sentences("一行目\n\n二行目。"),
            vec!["一行目", "二行目。"]
        );
        assert_eq!(sentences("。。。"), Vec::<String>::new());
    }

    #[test]
    fn finished_adds_period_unless_terminal_or_comma() {
        assert_eq!(finished("こんにちは"), "こんにちは。");
        assert_eq!(finished("こんにちは。"), "こんにちは。");
        assert_eq!(finished("元気ですか？"), "元気ですか？");
        assert_eq!(finished("「行こう！」"), "「行こう！」");
        assert_eq!(finished("「行こう」"), "「行こう」。");
        assert_eq!(finished("えーと、"), "えーと、");
        assert_eq!(finished("   "), "   ");
    }

    #[test]
    fn shorter_splits_at_clause_marks_then_halves() {
        assert_eq!(
            shorter("朝起きて、顔を洗って、出かけた。"),
            vec!["朝起きて、", "顔を洗って、", "出かけた。"]
        );
        assert_eq!(shorter("あいうえお"), vec!["あいう", "えお"]);
        assert_eq!(shorter("あ"), Vec::<String>::new());
    }

    #[test]
    fn devoice_v2_matches_japanese_rules() {
        let fe = Frontend::new(&test_inventory()).unwrap();

        // "desu" at sentence end -> "d e s U"
        let syms: Vec<String> = ["<bos>", "d", "e", "s", "u", "_", "<eos>"]
            .into_iter()
            .map(String::from)
            .collect();
        let pitch = [0, 2, 2, 1, 1, 0, 0];
        let out = fe.from_layer1(&syms, &pitch, 4).unwrap().unwrap();
        assert_eq!(out.symbols, ["<bos>", "d", "e", "s", "U", "_", "<eos>"]);
        assert_eq!(out.stress, vec![0, 2, 2, 1, 1, 0, 0]);

        // "kiku" with fall on "ki" (pitch 3) does NOT devoice "i"
        let syms_fall: Vec<String> = ["<bos>", "k", "i", "k", "u", "<eos>"]
            .into_iter()
            .map(String::from)
            .collect();
        let pitch_fall = [0, 3, 3, 1, 1, 0];
        let out_fall = fe.from_layer1(&syms_fall, &pitch_fall, 4).unwrap().unwrap();
        assert_eq!(out_fall.symbols, ["<bos>", "k", "i", "k", "u", "<eos>"]);

        // "kiku" without fall (pitch 1) DOES devoice "i" before voiceless "k"
        let pitch_flat = [0, 1, 1, 2, 2, 0];
        let out_flat = fe.from_layer1(&syms_fall, &pitch_flat, 4).unwrap().unwrap();
        assert_eq!(out_flat.symbols, ["<bos>", "k", "I", "k", "u", "<eos>"]);

        // Two consecutive candidates where second starts with fricative ("k u sh i t a"):
        // second ("sh i") devoices instead of first ("k u").
        let syms_fric: Vec<String> = ["<bos>", "k", "u", "sh", "i", "t", "a", "<eos>"]
            .into_iter()
            .map(String::from)
            .collect();
        let pitch_fric = [0, 1, 1, 2, 2, 2, 2, 0];
        let out_fric = fe.from_layer1(&syms_fric, &pitch_fric, 4).unwrap().unwrap();
        assert_eq!(
            out_fric.symbols,
            ["<bos>", "k", "u", "sh", "I", "t", "a", "<eos>"]
        );
    }

    #[test]
    fn from_layer1_maps_fall_to_high_for_3_level_models_and_validates() {
        let fe = Frontend::new(&test_inventory()).unwrap();
        let syms: Vec<String> = ["<bos>", "a", "<eos>"]
            .into_iter()
            .map(String::from)
            .collect();
        let out3 = fe.from_layer1(&syms, &[0, 3, 0], 3).unwrap().unwrap();
        assert_eq!(out3.stress, vec![0, 2, 0]);

        assert!(fe.from_layer1(&syms, &[0, 3], 4).is_err());
        assert!(fe.from_layer1(&syms, &[0, 4, 0], 4).is_err());
        assert!(
            fe.from_layer1(&["a".into(), "<eos>".into()], &[1, 0], 4)
                .is_err()
        );
    }

    #[test]
    fn zh_layout_supports_6_pitch_values_commas_and_no_devoice() {
        let zh_syms: Vec<String> = [
            "<pad>", "<bos>", "<eos>", "<sp>", "<unk>", "#1", "#2", ",", ".", "?", "!", "—", "…",
            "n", "h", "sh", "j", "s", "i", "ao", "u", "ir", "ie", "a",
        ]
        .into_iter()
        .map(String::from)
        .collect();
        let fe = Frontend::for_layout(&zh_syms, "zh-l1-1", "none").unwrap();
        let syms: Vec<String> = [
            "<bos>", "n", "i", "h", "ao", ",", "s", "u", "a", ".", "<eos>",
        ]
        .into_iter()
        .map(String::from)
        .collect();
        let pitch = [0, 2, 2, 3, 3, 0, 1, 1, 5, 0, 0];
        let out = fe.from_layer1(&syms, &pitch, 6).unwrap().unwrap();
        assert_eq!(out.symbols, syms);
        assert_eq!(out.stress, vec![0, 2, 2, 3, 3, 0, 1, 1, 5, 0, 0]);
        assert!(fe.from_layer1(&syms, &[0, 6, 2, 3, 3, 0, 1, 1, 5, 0, 0], 6).is_err());
        let punct: Vec<String> = ["<bos>", ",", "#1", ".", "<eos>"]
            .into_iter()
            .map(String::from)
            .collect();
        assert!(fe.from_layer1(&punct, &[0, 0, 0, 0, 0], 6).unwrap().is_none());
    }

    fn slice_utf16(s: &str, start: u32, end: u32) -> String {
        let units: Vec<u16> = s.encode_utf16().collect();
        String::from_utf16(&units[start as usize..end as usize]).unwrap()
    }

    #[test]
    fn tracked_pipeline_matches_untracked_and_preserves_utf16_spans() {
        let samples = [
            "こんにちは",
            "こんにちは。元気ですか？「行こう！」と言った。",
            "今日は１．５キロ歩いた。すごい！？",
            "一行目\n\n二行目。",
            "😀こんにちは！\n㈱テストのｶﾞｯｺｳとe\u{301}…です",
        ];
        for sample in samples {
            let fin_t = finished_tracked(sample);
            assert_eq!(fin_t.text, finished(sample));
            assert_eq!(fin_t.char_spans.len(), fin_t.text.chars().count());

            let sents_t = sentences_tracked(&fin_t);
            let sents_plain = sentences(&finished(sample));
            assert_eq!(
                sents_t.iter().map(|t| t.text.as_str()).collect::<Vec<_>>(),
                sents_plain.iter().map(String::as_str).collect::<Vec<_>>()
            );

            for st in &sents_t {
                assert_eq!(st.char_spans.len(), st.text.chars().count());
                let norm = nfkc_tracked(st);
                let expected: String = st.text.nfkc().collect();
                assert_eq!(norm.text, expected);
                assert_eq!(norm.char_spans.len(), norm.text.chars().count());
                for (ch, span) in norm.text.chars().zip(&norm.char_spans) {
                    if let Some((u16_s, u16_e)) = *span {
                        let orig_slice = slice_utf16(sample, u16_s, u16_e);
                        assert!(!orig_slice.is_empty(), "empty slice for {ch:?}");
                    }
                }

                let pieces_t = shorter_tracked(st);
                let pieces_plain = shorter(&st.text);
                assert_eq!(
                    pieces_t.iter().map(|p| p.text.as_str()).collect::<Vec<_>>(),
                    pieces_plain.iter().map(String::as_str).collect::<Vec<_>>()
                );
            }
        }
    }

    #[test]
    fn nfkc_tracked_handles_1_to_n_m_to_1_and_surrogate_pairs() {
        let input = "😀㈱ｶﾞか\u{3099}…Ａ";
        let tracked = TrackedText::from_original(input);
        let norm = nfkc_tracked(&tracked);
        assert_eq!(norm.text, "😀(株)ガが...A");
        assert_eq!(norm.char_spans.len(), norm.text.chars().count());

        assert_eq!(norm.char_spans[0], Some((0, 2)));
        assert_eq!(slice_utf16(input, 0, 2), "😀");
        for idx in 1..=3 {
            assert_eq!(norm.char_spans[idx], Some((2, 3)));
            assert_eq!(slice_utf16(input, 2, 3), "㈱");
        }
        assert_eq!(norm.char_spans[4], Some((3, 5)));
        assert_eq!(slice_utf16(input, 3, 5), "ｶﾞ");
        assert_eq!(norm.char_spans[5], Some((5, 7)));
        assert_eq!(slice_utf16(input, 5, 7), "か\u{3099}");
        for idx in 6..=8 {
            assert_eq!(norm.char_spans[idx], Some((7, 8)));
            assert_eq!(slice_utf16(input, 7, 8), "…");
        }
        assert_eq!(norm.char_spans[9], Some((8, 9)));
        assert_eq!(slice_utf16(input, 8, 9), "Ａ");
    }
}
