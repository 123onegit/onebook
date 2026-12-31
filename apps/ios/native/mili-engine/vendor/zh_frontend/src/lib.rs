//! Pure-Rust Mandarin Chinese TTS frontend (`zh-l1-1`, 72 symbols, 6 pitch/tone values).

pub mod english;
pub mod erhua;
pub mod g2p;
pub mod lexicon;
#[cfg(feature = "neural-yomi")]
pub mod neural_yomi;
pub mod sandhi;
pub mod splitter;
pub mod symbols;
pub mod tn;

#[cfg(feature = "neural-yomi")]
pub use neural_yomi::{MiliYomiZh, NeuralYomiPrediction};

use std::io::{BufReader, Cursor};

use jieba_rs::Jieba;
use serde::{Deserialize, Serialize};

static JIEBA_DICT_ZLIB: &[u8] = include_bytes!("../data/jieba_dict.zlib");

use crate::g2p::ClauseItem;
use crate::lexicon::{Lexicon, OpenCcT2S};
use crate::symbols::{
    symbol_id as lookup_symbol_id, symbol_str, SYM_BOS, SYM_BREAK_1, SYM_BREAK_2, SYM_COMMA,
    SYM_DASH, SYM_ELLIPSIS, SYM_EOS, SYM_EXCLAM, SYM_PERIOD, SYM_QUESTION,
};
use crate::tn::PunctKind;

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub struct TextSpan {
    pub char_start: usize,
    pub char_end: usize,
    pub utf16_start: usize,
    pub utf16_end: usize,
}

impl TextSpan {
    pub fn offset(self, char_offset: usize, utf16_offset: usize) -> Self {
        Self {
            char_start: self.char_start + char_offset,
            char_end: self.char_end + char_offset,
            utf16_start: self.utf16_start + utf16_offset,
            utf16_end: self.utf16_end + utf16_offset,
        }
    }

    pub fn merge(self, other: Self) -> Self {
        Self {
            char_start: self.char_start.min(other.char_start),
            char_end: self.char_end.max(other.char_end),
            utf16_start: self.utf16_start.min(other.utf16_start),
            utf16_end: self.utf16_end.max(other.utf16_end),
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct TimedSegment {
    pub char_start: usize,
    pub char_end: usize,
    pub utf16_start: usize,
    pub utf16_end: usize,
    pub start_ms: u32,
    pub end_ms: u32,
    pub text: String,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct FrontendOutput {
    pub symbols: Vec<String>,
    pub tones: Vec<u8>,
    pub pinyin: Vec<String>,
    #[serde(default)]
    pub symbol_spans: Vec<Option<TextSpan>>,
}

impl FrontendOutput {
    pub fn empty() -> Self {
        Self {
            symbols: Vec::new(),
            tones: Vec::new(),
            pinyin: Vec::new(),
            symbol_spans: Vec::new(),
        }
    }

    pub fn offset_spans(&mut self, char_offset: usize, utf16_offset: usize) {
        offset_spans(&mut self.symbol_spans, char_offset, utf16_offset);
    }
}

pub fn offset_spans(spans: &mut [Option<TextSpan>], char_offset: usize, utf16_offset: usize) {
    for span in spans.iter_mut().flatten() {
        *span = span.offset(char_offset, utf16_offset);
    }
}

struct TextIndex {
    byte_offsets: Vec<usize>,
    utf16_offsets: Vec<usize>,
}

impl TextIndex {
    fn new(text: &str) -> Self {
        let mut byte_offsets = Vec::with_capacity(text.len() + 1);
        let mut utf16_offsets = Vec::with_capacity(text.len() + 1);
        let mut utf16_acc = 0usize;
        for (byte_idx, ch) in text.char_indices() {
            byte_offsets.push(byte_idx);
            utf16_offsets.push(utf16_acc);
            utf16_acc += ch.len_utf16();
        }
        byte_offsets.push(text.len());
        utf16_offsets.push(utf16_acc);
        Self {
            byte_offsets,
            utf16_offsets,
        }
    }

    fn total_chars(&self) -> usize {
        self.byte_offsets.len() - 1
    }

    fn validate_and_slice<'a>(&self, text: &'a str, span: TextSpan) -> Result<&'a str, String> {
        if span.char_start > span.char_end || span.utf16_start > span.utf16_end {
            return Err(format!(
                "invalid reversed TextSpan: char {}..{}, utf16 {}..{}",
                span.char_start, span.char_end, span.utf16_start, span.utf16_end
            ));
        }
        if span.char_end > self.total_chars() {
            return Err(format!(
                "TextSpan char_end {} exceeds text char length {}",
                span.char_end,
                self.total_chars()
            ));
        }
        let expected_u16_start = self.utf16_offsets[span.char_start];
        let expected_u16_end = self.utf16_offsets[span.char_end];
        if span.utf16_start != expected_u16_start || span.utf16_end != expected_u16_end {
            return Err(format!(
                "TextSpan utf16 {}..{} does not match char {}..{} (expected utf16 {}..{})",
                span.utf16_start,
                span.utf16_end,
                span.char_start,
                span.char_end,
                expected_u16_start,
                expected_u16_end
            ));
        }
        let b_start = self.byte_offsets[span.char_start];
        let b_end = self.byte_offsets[span.char_end];
        Ok(&text[b_start..b_end])
    }
}

fn frames_to_ms(frame: u64, sample_rate: u32, hop_samples: usize) -> Result<u32, String> {
    let sr = sample_rate as u128;
    let num = (frame as u128)
        .checked_mul(hop_samples as u128)
        .and_then(|v| v.checked_mul(1000))
        .and_then(|v| v.checked_add(sr / 2))
        .ok_or_else(|| "frame timestamp arithmetic overflow".to_string())?;
    let ms = num / sr;
    u32::try_from(ms).map_err(|_| format!("timestamp {ms} ms exceeds u32::MAX"))
}

fn align_durations_inner(
    original_text: &str,
    index: &TextIndex,
    symbol_spans: &[Option<TextSpan>],
    durations: &[usize],
    sample_rate: u32,
    hop_samples: usize,
    frame_offset: u64,
    out: &mut Vec<TimedSegment>,
) -> Result<u64, String> {
    if symbol_spans.len() != durations.len() {
        return Err(format!(
            "symbol_spans length ({}) != durations length ({})",
            symbol_spans.len(),
            durations.len()
        ));
    }

    let mut cur_frame = frame_offset;
    let mut pending: Option<(TextSpan, u64, u64)> = None;

    let flush = |p: (TextSpan, u64, u64), out: &mut Vec<TimedSegment>| -> Result<(), String> {
        let (span, start_frame, end_frame) = p;
        let text = index.validate_and_slice(original_text, span)?.to_string();
        let start_ms = frames_to_ms(start_frame, sample_rate, hop_samples)?;
        let end_ms = frames_to_ms(end_frame, sample_rate, hop_samples)?;
        out.push(TimedSegment {
            char_start: span.char_start,
            char_end: span.char_end,
            utf16_start: span.utf16_start,
            utf16_end: span.utf16_end,
            start_ms,
            end_ms,
            text,
        });
        Ok(())
    };

    for (span_opt, &dur) in symbol_spans.iter().zip(durations.iter()) {
        let sym_start = cur_frame;
        let sym_end = cur_frame
            .checked_add(dur as u64)
            .ok_or_else(|| "cumulative frame count overflow".to_string())?;
        cur_frame = sym_end;

        if let Some(span) = *span_opt {
            if let Some((p_span, _p_start, p_end)) = pending.as_mut() {
                if *p_span == span {
                    *p_end = sym_end;
                } else {
                    let prev = pending.take().unwrap();
                    flush(prev, out)?;
                    pending = Some((span, sym_start, sym_end));
                }
            } else {
                pending = Some((span, sym_start, sym_end));
            }
        }
    }

    if let Some(prev) = pending {
        flush(prev, out)?;
    }

    Ok(cur_frame)
}

/// Align per-symbol frame durations to original-input `TimedSegment`s with half-up integer ms rounding.
pub fn align_durations(
    original_text: &str,
    symbol_spans: &[Option<TextSpan>],
    durations: &[usize],
    sample_rate: u32,
    hop_samples: usize,
) -> Result<Vec<TimedSegment>, String> {
    if sample_rate == 0 {
        return Err("sample_rate must be > 0".to_string());
    }
    if hop_samples == 0 {
        return Err("hop_samples must be > 0".to_string());
    }
    let index = TextIndex::new(original_text);
    let mut out = Vec::new();
    align_durations_inner(
        original_text,
        &index,
        symbol_spans,
        durations,
        sample_rate,
        hop_samples,
        0,
        &mut out,
    )?;
    Ok(out)
}

/// Align multiple sentences against `original_text`, accumulating cumulative frame offsets with zero drift.
pub fn align_sentence_durations(
    original_text: &str,
    sentences: &[(&[Option<TextSpan>], &[usize])],
    sample_rate: u32,
    hop_samples: usize,
) -> Result<Vec<TimedSegment>, String> {
    if sample_rate == 0 {
        return Err("sample_rate must be > 0".to_string());
    }
    if hop_samples == 0 {
        return Err("hop_samples must be > 0".to_string());
    }
    let index = TextIndex::new(original_text);
    let mut out = Vec::new();
    let mut frame_offset = 0u64;
    for &(symbol_spans, durations) in sentences {
        frame_offset = align_durations_inner(
            original_text,
            &index,
            symbol_spans,
            durations,
            sample_rate,
            hop_samples,
            frame_offset,
            &mut out,
        )?;
    }
    Ok(out)
}

pub struct ZhFrontend {
    jieba: Jieba,
    lexicon: Lexicon,
    opencc: OpenCcT2S,
}

impl Default for ZhFrontend {
    fn default() -> Self {
        Self::new()
    }
}

impl ZhFrontend {
    pub fn new() -> Self {
        let dict_bytes = miniz_oxide::inflate::decompress_to_vec_zlib(JIEBA_DICT_ZLIB)
            .expect("valid embedded jieba_dict.zlib");
        let mut reader = BufReader::new(Cursor::new(dict_bytes));
        let jieba = Jieba::with_dict(&mut reader).expect("valid embedded jieba dict");
        Self {
            jieba,
            lexicon: Lexicon::load_embedded(),
            opencc: OpenCcT2S::load_embedded(),
        }
    }

    pub fn symbol_id(&self, sym: &str) -> Option<u8> {
        lookup_symbol_id(sym)
    }

    pub fn split_sentences(&self, text: &str, max_chars: usize) -> Vec<String> {
        splitter::split_sentences(text, max_chars)
    }

    pub fn split_sentences_with_spans(
        &self,
        text: &str,
        max_chars: usize,
    ) -> Vec<splitter::SentenceSlice> {
        splitter::split_sentences_with_spans(text, max_chars)
    }

    pub fn t2s(&self, text: &str) -> String {
        self.opencc.convert(text)
    }

    /// Run full Mandarin TN -> G2P -> ordered clause-scoped sandhi -> `zh-l1-1` symbols & tones.
    pub fn frontend(&self, text: &str) -> FrontendOutput {
        let spans = tn::normalize(text, &self.opencc);
        let mut items = g2p::g2p_spans(&spans, &self.jieba, &self.lexicon);

        let has_words = items.iter().any(|it| match it {
            ClauseItem::Word(w) => !w.tokens.is_empty(),
            ClauseItem::Punct(_, _) => false,
        });
        if !has_words {
            return FrontendOutput::empty();
        }

        sandhi::apply_clause_sandhi(&mut items, &self.jieba, &self.lexicon);

        let mut symbols: Vec<String> = Vec::new();
        let mut tones: Vec<u8> = Vec::new();
        let mut pinyin: Vec<String> = Vec::new();
        let mut symbol_spans: Vec<Option<TextSpan>> = Vec::new();

        symbols.push(symbol_str(SYM_BOS).to_string());
        tones.push(0);
        symbol_spans.push(None);

        let mut prev_was_word = false;
        let mut prev_was_punct = false;

        for item in &items {
            match item {
                ClauseItem::Punct(kind, span) => {
                    if !prev_was_word && !prev_was_punct {
                        continue;
                    }
                    let sym_id = match kind {
                        PunctKind::Comma => SYM_COMMA,
                        PunctKind::Period => SYM_PERIOD,
                        PunctKind::Question => SYM_QUESTION,
                        PunctKind::Exclam => SYM_EXCLAM,
                        PunctKind::Dash => SYM_DASH,
                        PunctKind::Ellipsis => SYM_ELLIPSIS,
                        PunctKind::Pause => SYM_BREAK_2,
                    };
                    let span_opt = if matches!(kind, PunctKind::Pause) {
                        None
                    } else {
                        Some(*span)
                    };
                    if symbols.last().map(|s| s.as_str()) != Some(symbol_str(sym_id)) {
                        symbols.push(symbol_str(sym_id).to_string());
                        tones.push(0);
                        symbol_spans.push(span_opt);
                    } else if let (Some(Some(last_span)), Some(cur_span)) =
                        (symbol_spans.last_mut(), span_opt)
                    {
                        *last_span = last_span.merge(cur_span);
                    }
                    prev_was_word = false;
                    prev_was_punct = true;
                }
                ClauseItem::Word(word) => {
                    if word.tokens.is_empty() {
                        continue;
                    }
                    if prev_was_word {
                        symbols.push(symbol_str(SYM_BREAK_1).to_string());
                        tones.push(0);
                        symbol_spans.push(None);
                    }
                    for tok in &word.tokens {
                        if let Some(ini) = tok.syl.initial {
                            symbols.push(symbol_str(ini).to_string());
                            tones.push(0);
                            symbol_spans.push(tok.span);
                        }
                        symbols.push(symbol_str(tok.syl.final_id).to_string());
                        tones.push(tok.syl.tone);
                        symbol_spans.push(tok.span);
                        pinyin.push(tok.syl.to_cpp_pinyin());
                    }
                    prev_was_word = true;
                    prev_was_punct = false;
                }
            }
        }

        // Strip trailing prosodic breaks (`#1` / `#2`) before `<eos>`, keeping real punctuation.
        while symbols.last().map(|s| s.as_str()) == Some(symbol_str(SYM_BREAK_2))
            || symbols.last().map(|s| s.as_str()) == Some(symbol_str(SYM_BREAK_1))
        {
            symbols.pop();
            tones.pop();
            symbol_spans.pop();
        }

        symbols.push(symbol_str(SYM_EOS).to_string());
        tones.push(0);
        symbol_spans.push(None);

        debug_assert_eq!(symbols.len(), tones.len());
        debug_assert_eq!(symbols.len(), symbol_spans.len());
        FrontendOutput {
            symbols,
            tones,
            pinyin,
            symbol_spans,
        }
    }

    pub fn frontend_sentences(&self, text: &str, max_chars: usize) -> Vec<FrontendOutput> {
        let sents = splitter::split_sentences_with_spans(text, max_chars);
        let mut out = Vec::with_capacity(sents.len());
        for s in sents {
            let mut fo = self.frontend(&s.text);
            if !fo.symbols.is_empty() {
                fo.offset_spans(s.span.char_start, s.span.utf16_start);
                out.push(fo);
            }
        }
        out
    }

    /// Rule-only Mandarin frontend returning `zh-l1-1` symbols, tones, pinyin, and spans.
    pub fn to_zh_l1(&self, text: &str) -> FrontendOutput {
        self.frontend(text)
    }

    /// Rule-only Mandarin frontend returning `zh-l1-1` output with original-text `TextSpan`s.
    pub fn to_zh_l1_with_spans(&self, text: &str) -> FrontendOutput {
        self.frontend(text)
    }

    /// Mandarin frontend enhanced with `MiliYomiZh` neural polyphone disambiguation and prosodic breaks.
    #[cfg(feature = "neural-yomi")]
    pub fn to_zh_l1_with_neural(&self, text: &str, yomi: &MiliYomiZh) -> FrontendOutput {
        let spans = tn::normalize(text, &self.opencc);
        let mut items = g2p::g2p_spans(&spans, &self.jieba, &self.lexicon);

        let has_words = items.iter().any(|it| match it {
            ClauseItem::Word(w) => !w.tokens.is_empty(),
            ClauseItem::Punct(_, _) => false,
        });
        if !has_words {
            return FrontendOutput::empty();
        }

        // Reconstruct flat normalized text across ClauseItems (including punctuation for attention context)
        // and map each spoken token/word back to its flat char position.
        struct ItemFlatMap {
            token_positions: Vec<usize>,
            pre_end_pos: Option<usize>,
        }

        let mut clean_text = String::new();
        let mut flat_pos = 0usize;
        let mut item_maps = Vec::with_capacity(items.len());

        for item in &items {
            match item {
                ClauseItem::Punct(kind, _) => {
                    let pch = match kind {
                        PunctKind::Comma => '，',
                        PunctKind::Period => '。',
                        PunctKind::Question => '？',
                        PunctKind::Exclam => '！',
                        PunctKind::Dash => '—',
                        PunctKind::Ellipsis => '…',
                        PunctKind::Pause => '、',
                    };
                    clean_text.push(pch);
                    flat_pos += 1;
                    item_maps.push(ItemFlatMap {
                        token_positions: Vec::new(),
                        pre_end_pos: None,
                    });
                }
                ClauseItem::Word(word) => {
                    if word.is_pre_phonemized {
                        let mut end_pos = None;
                        for ch in word.surface.chars() {
                            clean_text.push(ch);
                            end_pos = Some(flat_pos);
                            flat_pos += 1;
                        }
                        item_maps.push(ItemFlatMap {
                            token_positions: Vec::new(),
                            pre_end_pos: end_pos,
                        });
                    } else {
                        let mut positions = Vec::with_capacity(word.tokens.len());
                        for tok in &word.tokens {
                            clean_text.push(tok.ch);
                            positions.push(flat_pos);
                            flat_pos += 1;
                        }
                        item_maps.push(ItemFlatMap {
                            token_positions: positions,
                            pre_end_pos: None,
                        });
                    }
                }
            }
        }

        let (pred, confs) = yomi.predict_with_conf(&clean_text);

        // Confidence-gated phrase-lexicon provenance guard: defer to a multi-char `LexiconPhrase`
        // match when the neural candidate softmax confidence falls below this threshold, unless the
        // lexicon entry only differs by neutral tone 5 on the same base syllable (e.g. `答应 ying5`
        // vs `ying4`, `认识 shi5` vs `shi2`).
        const LEXICON_CONFIDENCE_GUARD: f32 = 0.80;

        // Apply neural polyphone overrides BEFORE clause sandhi so 一/不/AA/3-3 sandhi operate on
        // the neural-disambiguated readings.
        for (item_idx, item) in items.iter_mut().enumerate() {
            let ClauseItem::Word(word) = item else {
                continue;
            };
            if word.is_pre_phonemized {
                continue;
            }
            let positions = &item_maps[item_idx].token_positions;
            for (t_idx, tok) in word.tokens.iter_mut().enumerate() {
                if tok.no_sandhi || tok.source == g2p::ResolutionSource::FixedSpan {
                    continue;
                }
                let Some(&pos) = positions.get(t_idx) else {
                    continue;
                };
                let Some(py) = pred.pinyin.get(pos).and_then(|o| o.as_deref()) else {
                    continue;
                };
                let conf = confs.get(pos).copied().unwrap_or(1.0);
                if tok.source == g2p::ResolutionSource::LexiconPhrase
                    && conf < LEXICON_CONFIDENCE_GUARD
                {
                    let neutral_tone_only_diff = tok.syl.tone == 5
                        && py.len() > 1
                        && py[..py.len() - 1] == tok.syl.base_pinyin;
                    if !neutral_tone_only_diff {
                        continue;
                    }
                }
                if py == "r5" {
                    tok.is_erhua = true;
                    tok.syl = symbols::ParsedSyllable {
                        initial: None,
                        final_id: symbols::SYM_ER,
                        tone: 5,
                        base_pinyin: "er".to_string(),
                    };
                    tok.lexical_tone = 5;
                } else if let Some(parsed) = symbols::parse_pinyin(py) {
                    if tok.ch == '儿' {
                        tok.is_erhua = false;
                    }
                    tok.lexical_tone = parsed.tone;
                    tok.syl = parsed;
                }
            }
        }

        sandhi::apply_clause_sandhi(&mut items, &self.jieba, &self.lexicon);

        let mut symbols: Vec<String> = Vec::new();
        let mut tones: Vec<u8> = Vec::new();
        let mut pinyin: Vec<String> = Vec::new();
        let mut symbol_spans: Vec<Option<TextSpan>> = Vec::new();

        symbols.push(symbol_str(SYM_BOS).to_string());
        tones.push(0);
        symbol_spans.push(None);

        let mut prev_was_word = false;
        let mut prev_was_punct = false;
        let mut pending_break: u8 = 0;

        let flush_break = |brk: &mut u8,
                           prev_word: bool,
                           symbols: &mut Vec<String>,
                           tones: &mut Vec<u8>,
                           symbol_spans: &mut Vec<Option<TextSpan>>| {
            if prev_word && *brk > 0 {
                let sym = if *brk >= 2 { SYM_BREAK_2 } else { SYM_BREAK_1 };
                symbols.push(symbol_str(sym).to_string());
                tones.push(0);
                symbol_spans.push(None);
            }
            *brk = 0;
        };

        let emit_token = |tok: &g2p::CharToken,
                          symbols: &mut Vec<String>,
                          tones: &mut Vec<u8>,
                          pinyin: &mut Vec<String>,
                          symbol_spans: &mut Vec<Option<TextSpan>>| {
            if let Some(ini) = tok.syl.initial {
                symbols.push(symbol_str(ini).to_string());
                tones.push(0);
                symbol_spans.push(tok.span);
            }
            symbols.push(symbol_str(tok.syl.final_id).to_string());
            tones.push(tok.syl.tone);
            symbol_spans.push(tok.span);
            pinyin.push(tok.syl.to_cpp_pinyin());
        };

        for (item_idx, item) in items.iter().enumerate() {
            match item {
                ClauseItem::Punct(kind, span) => {
                    pending_break = 0;
                    if !prev_was_word && !prev_was_punct {
                        continue;
                    }
                    let sym_id = match kind {
                        PunctKind::Comma => SYM_COMMA,
                        PunctKind::Period => SYM_PERIOD,
                        PunctKind::Question => SYM_QUESTION,
                        PunctKind::Exclam => SYM_EXCLAM,
                        PunctKind::Dash => SYM_DASH,
                        PunctKind::Ellipsis => SYM_ELLIPSIS,
                        PunctKind::Pause => SYM_BREAK_2,
                    };
                    if !matches!(kind, PunctKind::Pause) {
                        while symbols.last().map(|s| s.as_str()) == Some(symbol_str(SYM_BREAK_1))
                            || symbols.last().map(|s| s.as_str()) == Some(symbol_str(SYM_BREAK_2))
                        {
                            symbols.pop();
                            tones.pop();
                            symbol_spans.pop();
                        }
                    } else if prev_was_punct {
                        continue;
                    }
                    let span_opt = if matches!(kind, PunctKind::Pause) {
                        None
                    } else {
                        Some(*span)
                    };
                    if symbols.last().map(|s| s.as_str()) != Some(symbol_str(sym_id)) {
                        symbols.push(symbol_str(sym_id).to_string());
                        tones.push(0);
                        symbol_spans.push(span_opt);
                    } else if let (Some(Some(last_span)), Some(cur_span)) =
                        (symbol_spans.last_mut(), span_opt)
                    {
                        *last_span = last_span.merge(cur_span);
                    }
                    prev_was_word = false;
                    prev_was_punct = true;
                }
                ClauseItem::Word(word) => {
                    if word.tokens.is_empty() {
                        continue;
                    }
                    if word.is_pre_phonemized {
                        flush_break(
                            &mut pending_break,
                            prev_was_word,
                            &mut symbols,
                            &mut tones,
                            &mut symbol_spans,
                        );
                        for tok in &word.tokens {
                            emit_token(
                                tok,
                                &mut symbols,
                                &mut tones,
                                &mut pinyin,
                                &mut symbol_spans,
                            );
                        }
                        if let Some(end_pos) = item_maps[item_idx].pre_end_pos {
                            pending_break = pred.breaks.get(end_pos).copied().unwrap_or(0);
                        }
                        prev_was_word = true;
                        prev_was_punct = false;
                    } else {
                        let positions = &item_maps[item_idx].token_positions;
                        for (t_idx, tok) in word.tokens.iter().enumerate() {
                            flush_break(
                                &mut pending_break,
                                prev_was_word,
                                &mut symbols,
                                &mut tones,
                                &mut symbol_spans,
                            );
                            emit_token(
                                tok,
                                &mut symbols,
                                &mut tones,
                                &mut pinyin,
                                &mut symbol_spans,
                            );
                            prev_was_word = true;
                            prev_was_punct = false;
                            if let Some(&pos) = positions.get(t_idx) {
                                pending_break = pred.breaks.get(pos).copied().unwrap_or(0);
                            }
                        }
                    }
                }
            }
        }

        // Strip trailing prosodic breaks (`#1` / `#2`) before `<eos>`, keeping real punctuation.
        while symbols.last().map(|s| s.as_str()) == Some(symbol_str(SYM_BREAK_2))
            || symbols.last().map(|s| s.as_str()) == Some(symbol_str(SYM_BREAK_1))
        {
            symbols.pop();
            tones.pop();
            symbol_spans.pop();
        }

        symbols.push(symbol_str(SYM_EOS).to_string());
        tones.push(0);
        symbol_spans.push(None);

        debug_assert_eq!(symbols.len(), tones.len());
        debug_assert_eq!(symbols.len(), symbol_spans.len());
        FrontendOutput {
            symbols,
            tones,
            pinyin,
            symbol_spans,
        }
    }

    /// Mandarin frontend enhanced with `MiliYomiZh`, returning `zh-l1-1` output with `TextSpan`s.
    #[cfg(feature = "neural-yomi")]
    pub fn to_zh_l1_with_spans_and_neural(
        &self,
        text: &str,
        yomi: &MiliYomiZh,
    ) -> FrontendOutput {
        self.to_zh_l1_with_neural(text, yomi)
    }

    /// Split `text` into sentences and run `to_zh_l1_with_neural` on each with offset spans.
    #[cfg(feature = "neural-yomi")]
    pub fn frontend_sentences_with_neural(
        &self,
        text: &str,
        max_chars: usize,
        yomi: &MiliYomiZh,
    ) -> Vec<FrontendOutput> {
        let sents = splitter::split_sentences_with_spans(text, max_chars);
        let mut out = Vec::with_capacity(sents.len());
        for s in sents {
            let mut fo = self.to_zh_l1_with_neural(&s.text, yomi);
            if !fo.symbols.is_empty() {
                fo.offset_spans(s.span.char_start, s.span.utf16_start);
                out.push(fo);
            }
        }
        out
    }

    /// Predict the pre-sandhi lexical CPP pinyin for character at `char_idx` inside `clean_sent`.
    pub fn predict_char_pinyin_cpp(&self, clean_sent: &str, char_idx: usize) -> String {
        g2p::predict_char_cpp(clean_sent, char_idx, &self.jieba, &self.lexicon)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn smoke_end_to_end() {
        let fe = ZhFrontend::new();

        assert_eq!(fe.frontend("不一般").pinyin, vec!["bu2", "yi4", "ban1"]);
        assert_eq!(fe.frontend("不一样").pinyin, vec!["bu4", "yi2", "yang4"]);
        assert_eq!(fe.frontend("是不是").pinyin, vec!["shi4", "bu5", "shi4"]);
        assert_eq!(fe.frontend("看不见").pinyin, vec!["kan4", "bu5", "jian4"]);
        assert_eq!(fe.frontend("看一看").pinyin, vec!["kan4", "yi5", "kan4"]);

        assert_eq!(fe.frontend("礼拜一去").pinyin, vec!["li3", "bai4", "yi1", "qu4"]);
        assert_eq!(fe.frontend("星期一去").pinyin, vec!["xing1", "qi1", "yi1", "qu4"]);
        assert_eq!(fe.frontend("一百一十").pinyin, vec!["yi4", "bai3", "yi1", "shi2"]);

        assert_eq!(fe.frontend("你好").pinyin, vec!["ni2", "hao3"]);
        assert_eq!(fe.frontend("展览馆").pinyin, vec!["zhan2", "lan2", "guan3"]);
        assert_eq!(fe.frontend("纸老虎").pinyin, vec!["zhi3", "lao2", "hu3"]);
        assert_eq!(fe.frontend("我买好酒").pinyin, vec!["wo2", "mai3", "hao2", "jiu3"]);

        assert_eq!(fe.frontend("一行人").pinyin, vec!["yi4", "xing2", "ren2"]);
        assert_eq!(fe.frontend("一行字").pinyin, vec!["yi4", "hang2", "zi4"]);
        assert_eq!(fe.frontend("获得").pinyin, vec!["huo4", "de2"]);
        assert_eq!(fe.frontend("土地").pinyin, vec!["tu3", "di4"]);
        assert_eq!(fe.frontend("电子").pinyin, vec!["dian4", "zi3"]);
        assert_eq!(fe.frontend("东西").pinyin, vec!["dong1", "xi5"]);

        let hua = fe.frontend("花儿");
        assert_eq!(hua.pinyin, vec!["hua1", "er5"]);
        assert_eq!(hua.symbols, vec!["<bos>", "h", "ua", "er", "<eos>"]);
        assert_eq!(hua.tones, vec![0, 0, 1, 5, 0]);

        let er_tong = fe.frontend("儿童");
        assert_eq!(er_tong.pinyin, vec!["er2", "tong2"]);
        assert_eq!(er_tong.tones, vec![0, 2, 0, 2, 0]);

        assert!(fe.frontend("   。。。！！！  ").symbols.is_empty());
        assert_eq!(fe.to_zh_l1("你好，世界！"), fe.frontend("你好，世界！"));
        assert_eq!(
            fe.to_zh_l1_with_spans("你好，世界！"),
            fe.frontend("你好，世界！")
        );
    }

    #[test]
    fn audit_regression_end_to_end() {
        let fe = ZhFrontend::new();

        assert_eq!(fe.frontend("5g").pinyin, vec!["wu3", "ke4"]);
        assert_eq!(fe.frontend("5G").pinyin, vec!["wu3", "ji4"]);
        assert_eq!(
            fe.frontend("14:00:05").pinyin,
            vec!["shi2", "si4", "dian3", "ling2", "fen1", "ling2", "wu2", "miao3"]
        );
        assert_eq!(
            fe.frontend("14:30:00").pinyin,
            vec!["shi2", "si4", "dian3", "san1", "shi2", "fen1", "ling2", "miao3"]
        );
        assert_eq!(
            fe.frontend("13800138000.").pinyin,
            vec!["yao1", "san1", "ba1", "ling2", "ling2", "yao1", "san1", "ba1", "ling2", "ling2", "ling2"]
        );
        assert_eq!(fe.frontend("13800138000.").symbols.iter().filter(|s| s.as_str() == ".").count(), 1);

        assert_eq!(fe.frontend("一天一天").pinyin, vec!["yi4", "tian1", "yi4", "tian1"]);
        assert_eq!(fe.frontend("一个一个").pinyin, vec!["yi2", "ge5", "yi2", "ge5"]);
        assert_eq!(fe.frontend("一年一年").pinyin, vec!["yi4", "nian2", "yi4", "nian2"]);

        assert_eq!(fe.frontend("想想").pinyin, vec!["xiang3", "xiang5"]);
        assert_eq!(fe.frontend("走走").pinyin, vec!["zou3", "zou5"]);
        assert_eq!(fe.frontend("我走走").pinyin, vec!["wo2", "zou3", "zou5"]);

        assert_eq!(fe.frontend("数量一量").pinyin, vec!["shu4", "liang4", "yi2", "liang4"]);
        assert_eq!(fe.frontend("量一量").pinyin, vec!["liang2", "yi5", "liang2"]);
        assert_eq!(fe.frontend("数一数").pinyin, vec!["shu3", "yi5", "shu3"]);
        assert_eq!(fe.frontend("那一个一个").pinyin, vec!["na4", "yi2", "ge5", "yi2", "ge5"]);
        assert_eq!(fe.frontend("一点儿时间").pinyin, vec!["yi4", "dian3", "er5", "shi2", "jian1"]);
        assert_eq!(fe.frontend("闺女儿").pinyin, vec!["gui1", "nu:3", "er5"]);
        assert_eq!(fe.frontend("孙女儿").pinyin, vec!["sun1", "nu:3", "er5"]);
        assert_eq!(fe.frontend("外孙女儿").pinyin, vec!["wai4", "sun1", "nu:3", "er5"]);
        assert_eq!(fe.frontend("儿媳妇儿").pinyin, vec!["er2", "xi2", "fu4", "er5"]);
    }

    #[test]
    fn fe_rule_fixes_yi_measure_huan_hai_gei_and_modal_dei() {
        let fe = ZhFrontend::new();

        // 1. 一章 / 一卷 / 一期: measure-word sandhi vs 第一 ordinal exemption
        assert_eq!(
            fe.frontend("最动人的一章").pinyin,
            vec!["zui4", "dong4", "ren2", "de5", "yi4", "zhang1"]
        );
        assert_eq!(fe.frontend("写完一章").pinyin, vec!["xie3", "wan2", "yi4", "zhang1"]);
        assert_eq!(fe.frontend("这一期").pinyin, vec!["zhe4", "yi4", "qi1"]);
        assert_eq!(fe.frontend("读完一卷").pinyin, vec!["du2", "wan2", "yi2", "juan4"]);
        assert_eq!(fe.frontend("第一章").pinyin, vec!["di4", "yi1", "zhang1"]);
        assert_eq!(fe.frontend("第一卷").pinyin, vec!["di4", "yi1", "juan4"]);
        assert_eq!(fe.frontend("第一期").pinyin, vec!["di4", "yi1", "qi1"]);
        // Calendar / ordinal exemptions remain intact
        assert_eq!(fe.frontend("一月").pinyin, vec!["yi1", "yue4"]);
        assert_eq!(fe.frontend("一号").pinyin, vec!["yi1", "hao4"]);
        assert_eq!(fe.frontend("一楼").pinyin, vec!["yi1", "lou2"]);

        // 2. 还给 + recipient + verb (`hai2 gei3`) vs verb "return" (`huan2 gei3`)
        assert_eq!(
            fe.frontend("还给客人留了一点儿刚烤好的点心").pinyin[..2],
            ["hai2", "gei3"]
        );
        assert_eq!(fe.frontend("还给我带了礼物").pinyin[..2], ["hai2", "gei2"]);
        assert_eq!(fe.frontend("还给大家准备了茶").pinyin[..2], ["hai2", "gei3"]);
        assert_eq!(fe.frontend("还给孩子买了新鞋").pinyin[..2], ["hai2", "gei3"]);
        assert_eq!(fe.frontend("把书还给他").pinyin, vec!["ba3", "shu1", "huan2", "gei3", "ta1"]);
        assert_eq!(fe.frontend("还给图书馆").pinyin[..2], ["huan2", "gei3"]);
        assert_eq!(fe.frontend("还给你了").pinyin[..2], ["huan2", "gei2"]);
        assert_eq!(fe.frontend("记得还给老师").pinyin[2..4], ["huan2", "gei2"]);

        // 3. 得 + modal action adverb/verb (`dei3`, undergoing 3-3 sandhi to `dei2` before tone 3)
        // vs complement (`de5`) vs lexical (`de2`)
        assert_eq!(fe.predict_char_pinyin_cpp("我们得赶紧跑过去才行", 2), "dei3");
        assert_eq!(
            fe.frontend("我们得赶紧跑过去才行").pinyin[..3],
            ["wo3", "men5", "dei2"]
        );
        assert_eq!(fe.predict_char_pinyin_cpp("你得马上去", 1), "dei3");
        assert_eq!(fe.frontend("我得先看看").pinyin[..2], ["wo2", "dei3"]);
        assert_eq!(fe.predict_char_pinyin_cpp("大家得好好学", 2), "dei3");
        assert_eq!(fe.frontend("这事得亲自做").pinyin[..3], ["zhe4", "shi4", "dei3"]);
        // Structural complement `de5` must stay `de5`
        assert_eq!(
            fe.frontend("整理得格外漂亮").pinyin[..3],
            ["zheng2", "li3", "de5"]
        );
        assert_eq!(fe.frontend("跑得很快").pinyin, vec!["pao3", "de5", "hen3", "kuai4"]);
        assert_eq!(fe.frontend("写得好").pinyin, vec!["xie3", "de5", "hao3"]);
        assert_eq!(fe.frontend("看得见").pinyin, vec!["kan4", "de5", "jian4"]);
        // Lexical `de2` must stay `de2`
        assert_eq!(fe.frontend("获得").pinyin, vec!["huo4", "de2"]);
        assert_eq!(fe.frontend("得到").pinyin, vec!["de2", "dao4"]);
        assert_eq!(fe.frontend("得意").pinyin, vec!["de2", "yi4"]);
    }
}
