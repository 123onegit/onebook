//! Clean Chinese-aware sentence splitter with quote/bracket tracking and clause fallback.

use crate::TextSpan;

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct SentenceSlice {
    pub text: String,
    pub span: TextSpan,
}

fn is_terminal_punct(ch: char) -> bool {
    matches!(ch, '。' | '！' | '？' | '!' | '?')
}

fn is_clause_punct(ch: char) -> bool {
    matches!(ch, '；' | '：' | '，' | '、' | '—' | ';' | ',')
}

fn is_closing_quote_or_bracket(ch: char) -> bool {
    matches!(
        ch,
        '”' | '’' | '」' | '』' | '）' | ')' | '》' | '】' | ']' | '"' | '\''
    )
}

fn is_opening_quote_or_bracket(ch: char) -> bool {
    matches!(ch, '“' | '‘' | '「' | '『' | '（' | '(' | '《' | '【' | '[')
}

fn make_trimmed_slice(
    chars: &[char],
    utf16_prefix: &[usize],
    base_char: usize,
    start: usize,
    end: usize,
) -> Option<SentenceSlice> {
    let mut s = start;
    let mut e = end;
    while s < e && chars[s].is_whitespace() {
        s += 1;
    }
    while e > s && chars[e - 1].is_whitespace() {
        e -= 1;
    }
    if s == e {
        return None;
    }
    Some(SentenceSlice {
        text: chars[s..e].iter().collect(),
        span: TextSpan {
            char_start: base_char + s,
            char_end: base_char + e,
            utf16_start: utf16_prefix[s],
            utf16_end: utf16_prefix[e],
        },
    })
}

fn split_long_sentence_with_spans(slice: SentenceSlice, max_chars: usize) -> Vec<SentenceSlice> {
    let chars: Vec<char> = slice.text.chars().collect();
    if max_chars == 0 || chars.len() <= max_chars {
        return vec![slice];
    }

    let mut utf16_prefix = Vec::with_capacity(chars.len() + 1);
    let mut u16_acc = slice.span.utf16_start;
    utf16_prefix.push(u16_acc);
    for &ch in &chars {
        u16_acc += ch.len_utf16();
        utf16_prefix.push(u16_acc);
    }
    let base_char = slice.span.char_start;

    let mut out = Vec::new();
    let mut start = 0usize;
    while start < chars.len() {
        let rem = chars.len() - start;
        if rem <= max_chars {
            if let Some(chunk) =
                make_trimmed_slice(&chars, &utf16_prefix, base_char, start, chars.len())
            {
                out.push(chunk);
            }
            break;
        }
        let limit = start + max_chars;
        let min_pos = start + (max_chars / 3).max(1);
        let mut split_at = None;
        for idx in (min_pos..limit).rev() {
            if is_clause_punct(chars[idx]) {
                split_at = Some(idx + 1);
                break;
            }
        }
        let end = split_at.unwrap_or(limit);
        if let Some(chunk) = make_trimmed_slice(&chars, &utf16_prefix, base_char, start, end) {
            out.push(chunk);
        }
        start = end;
    }
    out
}

/// Split Mandarin (and mixed) paragraphs into sentences with exact original `TextSpan` offsets.
///
/// - Splits on `。！？…!?` and non-decimal `.` (preserving `3.14`, `v1.2`).
/// - Keeps paired quotes/brackets (`“…”`, `「…」`, `（…）`) attached cleanly to their sentence.
/// - Applies clause fallback (`；：，、—;,`) when a sentence exceeds `max_chars` (`0` = no limit).
pub fn split_sentences_with_spans(text: &str, max_chars: usize) -> Vec<SentenceSlice> {
    let chars: Vec<char> = text.chars().collect();
    let mut trim_start = 0usize;
    let mut trim_end = chars.len();
    while trim_start < trim_end && chars[trim_start].is_whitespace() {
        trim_start += 1;
    }
    while trim_end > trim_start && chars[trim_end - 1].is_whitespace() {
        trim_end -= 1;
    }
    if trim_start == trim_end {
        return Vec::new();
    }

    let mut utf16_prefix = Vec::with_capacity(chars.len() + 1);
    let mut u16_acc = 0usize;
    utf16_prefix.push(0);
    for &ch in &chars {
        u16_acc += ch.len_utf16();
        utf16_prefix.push(u16_acc);
    }

    let mut raw_sents: Vec<SentenceSlice> = Vec::new();
    let mut seg_start = trim_start;
    let mut quote_depth: usize = 0;
    let mut i = trim_start;

    while i < trim_end {
        let ch = chars[i];

        if ch == '\n' || ch == '\r' {
            if let Some(s) = make_trimmed_slice(&chars, &utf16_prefix, 0, seg_start, i) {
                raw_sents.push(s);
            }
            quote_depth = 0;
            i += 1;
            seg_start = i;
            continue;
        }

        if is_opening_quote_or_bracket(ch) {
            quote_depth += 1;
            i += 1;
            continue;
        }

        let is_ellipsis = ch == '…'
            || (ch == '.' && i + 2 < trim_end && chars[i + 1] == '.' && chars[i + 2] == '.');
        let is_period = ch == '.'
            && !is_ellipsis
            && !(i > trim_start
                && chars[i - 1].is_ascii_digit()
                && i + 1 < trim_end
                && chars[i + 1].is_ascii_digit());

        if is_terminal_punct(ch) || is_ellipsis || is_period {
            while i < trim_end {
                let c = chars[i];
                let c_is_ascii_ellipsis =
                    c == '.' && i + 2 < trim_end && chars[i + 1] == '.' && chars[i + 2] == '.';
                if is_terminal_punct(c) || c == '…' {
                    i += 1;
                } else if c == '.' && (is_ellipsis || is_period || c_is_ascii_ellipsis) {
                    while i < trim_end && chars[i] == '.' {
                        i += 1;
                    }
                } else {
                    break;
                }
            }

            while i < trim_end && is_closing_quote_or_bracket(chars[i]) {
                quote_depth = quote_depth.saturating_sub(1);
                i += 1;
            }

            if quote_depth == 0 {
                if let Some(s) = make_trimmed_slice(&chars, &utf16_prefix, 0, seg_start, i) {
                    raw_sents.push(s);
                }
                seg_start = i;
            }
            continue;
        }

        if is_closing_quote_or_bracket(ch) {
            quote_depth = quote_depth.saturating_sub(1);
            i += 1;
            continue;
        }

        i += 1;
    }

    if let Some(rem) = make_trimmed_slice(&chars, &utf16_prefix, 0, seg_start, trim_end) {
        raw_sents.push(rem);
    }

    let mut out = Vec::with_capacity(raw_sents.len());
    for s in raw_sents {
        out.extend(split_long_sentence_with_spans(s, max_chars));
    }
    out
}

/// Split Mandarin (and mixed) paragraphs into sentences without English-only regexes.
///
/// - Splits on `。！？…!?` and non-decimal `.` (preserving `3.14`, `v1.2`).
/// - Keeps paired quotes/brackets (`“…”`, `「…」`, `（…）`) attached cleanly to their sentence.
/// - Applies clause fallback (`；：，、—;,`) when a sentence exceeds `max_chars` (`0` = no limit).
pub fn split_sentences(text: &str, max_chars: usize) -> Vec<String> {
    split_sentences_with_spans(text, max_chars)
        .into_iter()
        .map(|s| s.text)
        .collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn chinese_sentences_and_quotes() {
        assert_eq!(
            split_sentences("你好！今天天气真好。我们去散步吧？", 100),
            vec!["你好！", "今天天气真好。", "我们去散步吧？"]
        );
        assert_eq!(
            split_sentences("他说：“今天真开心！”然后就走了。", 100),
            vec!["他说：“今天真开心！”", "然后就走了。"]
        );
        assert_eq!(
            split_sentences("价格是3.14元。好便宜！", 100),
            vec!["价格是3.14元。", "好便宜！"]
        );
        assert_eq!(
            split_sentences("等等……你确定吗？！", 100),
            vec!["等等……", "你确定吗？！"]
        );
        assert_eq!(
            split_sentences("等等...？", 100),
            vec!["等等...？"]
        );
        assert_eq!(
            split_sentences("等等……？", 100),
            vec!["等等……？"]
        );
        assert_eq!(
            split_sentences("等等...！真的吗？", 100),
            vec!["等等...！", "真的吗？"]
        );
        assert!(split_sentences("   \n\t  ", 100).is_empty());
    }

    #[test]
    fn clause_fallback_for_long_sentence() {
        let long = "今天早上我们去了公园，看到了很多盛开的花朵，还有许多孩子在草地上奔跑，大家都很开心。";
        let chunks = split_sentences(long, 20);
        assert!(chunks.len() >= 3);
        for c in &chunks {
            assert!(c.chars().count() <= 20, "chunk too long: {c}");
        }
    }
}
