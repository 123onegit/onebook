//! Deterministic Mandarin Text Normalization (TN) with typed `NormSpan` output.
//!
//! Priority order (strict):
//! 1. ISO/slash/dot dates (`2026-12-28`, `2026/11/23`)
//! 2. Clock times (`14:30:05`, `09:05`, `14:30`)
//! 3. Phone / serial numbers (`13800138000`, `010-12345678`)
//! 4. Currency (`¥199.50`, `$9.9`, `€100`, `-¥50`)
//! 5. Temperatures (`-5.5℃`, `36.5°C`) and percentages (`100%`, `-12.5%`)
//! 6. Ratios (`3:2`, `16:9`) and fractions (`3/4`)
//! 7. Numbers with units (`50km`, `10kg`, `25ms`, `3.5GHz`, `512MB`, `100km/h`)
//! 8. Years (`2026年`)
//! 9. Decimals (`-3.14`) and cardinal integers
//! 10. English acronyms / loanwords / Latin tokens (`App`, `iOS`, `Wi-Fi`, `AI`, `5G`, `A-Z`)

use unicode_normalization::UnicodeNormalization;

use crate::english;
use crate::lexicon::OpenCcT2S;
use crate::symbols::ParsedSyllable;
use crate::TextSpan;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum PunctKind {
    Comma,
    Period,
    Question,
    Exclam,
    Dash,
    Ellipsis,
    /// `；`, `：`, `、` -> `#2`
    Pause,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum NormSpan {
    Text {
        text: String,
        char_spans: Vec<TextSpan>,
    },
    FixedHanzi {
        text: String,
        no_sandhi: bool,
        yao_for_one: bool,
        span: TextSpan,
    },
    PrePhonemized {
        surface: String,
        syllables: Vec<ParsedSyllable>,
        span: TextSpan,
    },
    Punct {
        kind: PunctKind,
        span: TextSpan,
    },
}

const DIGIT_CHARS: [char; 10] = ['零', '一', '二', '三', '四', '五', '六', '七', '八', '九'];
const YEAR_DIGIT_CHARS: [char; 10] = ['〇', '一', '二', '三', '四', '五', '六', '七', '八', '九'];

fn digits_to_hanzi(digits: &str, year_zero: bool) -> String {
    let table = if year_zero {
        &YEAR_DIGIT_CHARS
    } else {
        &DIGIT_CHARS
    };
    digits
        .bytes()
        .filter_map(|b| {
            if b.is_ascii_digit() {
                Some(table[(b - b'0') as usize])
            } else {
                None
            }
        })
        .collect()
}

/// Convert an unsigned integer (0..=9999) to Mandarin cardinal Chinese.
fn int_under_10000(n: u64, omit_leading_one_ten: bool) -> String {
    debug_assert!(n < 10_000);
    if n == 0 {
        return "零".to_string();
    }
    let units = [(1000, '千'), (100, '百'), (10, '十'), (1, '\0')];
    let mut out = String::new();
    let mut rem = n;
    let mut need_zero = false;
    for &(div, unit) in &units {
        let d = (rem / div) as usize;
        rem %= div;
        if d == 0 {
            if !out.is_empty() {
                need_zero = true;
            }
        } else {
            if need_zero {
                out.push('零');
                need_zero = false;
            }
            if !(div == 10 && d == 1 && out.is_empty() && omit_leading_one_ten) {
                out.push(DIGIT_CHARS[d]);
            }
            if unit != '\0' {
                out.push(unit);
            }
        }
    }
    out
}

/// Convert any unsigned 64-bit integer into Mandarin cardinal text.
pub fn int_to_hanzi(n: u64) -> String {
    if n == 0 {
        return "零".to_string();
    }
    let groups: [(u64, &str); 4] = [
        (1_000_000_000_000, "兆"),
        (100_000_000, "亿"),
        (10_000, "万"),
        (1, ""),
    ];
    let mut out = String::new();
    let mut rem = n;
    let mut prev_group_present = false;
    let mut prev_had_trailing_zero = false;

    for &(div, suffix) in &groups {
        let g = rem / div;
        rem %= div;
        if g == 0 {
            if prev_group_present {
                prev_had_trailing_zero = true;
            }
            continue;
        }
        if prev_group_present && (prev_had_trailing_zero || g < 1000) {
            out.push('零');
        }
        if g >= 10_000 {
            out.push_str(&int_to_hanzi(g));
        } else {
            let omit_one_ten = !prev_group_present;
            out.push_str(&int_under_10000(g, omit_one_ten));
        }
        out.push_str(suffix);
        prev_group_present = true;
        prev_had_trailing_zero = g % 10 == 0;
    }
    out
}

/// Push a cardinal integer as `NormSpan`s, marking non-leading / trailing `一` inside
/// compound numbers (`二十一`, `一百一十`, `一百零一`) as `no_sandhi` while letting
/// leading `一百`/`一千`/`一万`/`一亿` undergo normal `一` sandhi.
fn push_cardinal_int(spans: &mut Vec<NormSpan>, n: u64, force_no_sandhi: bool, span: TextSpan) {
    let text = int_to_hanzi(n);
    if force_no_sandhi {
        spans.push(NormSpan::FixedHanzi {
            text,
            no_sandhi: true,
            yao_for_one: false,
            span,
        });
        return;
    }
    let chars: Vec<char> = text.chars().collect();
    let has_inner_yi = chars.iter().enumerate().any(|(i, &c)| i > 0 && c == '一');
    if !has_inner_yi {
        push_text(spans, &text, span);
        return;
    }
    let mut buf = String::new();
    for (i, &c) in chars.iter().enumerate() {
        if i > 0 && c == '一' {
            if !buf.is_empty() {
                push_text(spans, &std::mem::take(&mut buf), span);
            }
            spans.push(NormSpan::FixedHanzi {
                text: "一".to_string(),
                no_sandhi: true,
                yao_for_one: false,
                span,
            });
        } else {
            buf.push(c);
        }
    }
    if !buf.is_empty() {
        push_text(spans, &buf, span);
    }
}

fn push_decimal(
    spans: &mut Vec<NormSpan>,
    int_str: &str,
    frac_str: &str,
    trim_trailing_zeros: bool,
    span: TextSpan,
) {
    if let Ok(int_val) = int_str.parse::<u64>() {
        push_cardinal_int(spans, int_val, false, span);
    } else {
        spans.push(NormSpan::FixedHanzi {
            text: digits_to_hanzi(int_str, false),
            no_sandhi: true,
            yao_for_one: false,
            span,
        });
    }
    let frac = if trim_trailing_zeros {
        frac_str.trim_end_matches('0')
    } else {
        frac_str
    };
    if !frac.is_empty() {
        push_text(spans, "点", span);
        spans.push(NormSpan::FixedHanzi {
            text: digits_to_hanzi(frac, false),
            no_sandhi: true,
            yao_for_one: false,
            span,
        });
    }
}

fn push_number_str(spans: &mut Vec<NormSpan>, s: &str, trim_trailing_zeros: bool, span: TextSpan) {
    if let Some((int_s, frac_s)) = s.split_once('.') {
        push_decimal(spans, int_s, frac_s, trim_trailing_zeros, span);
    } else if let Ok(v) = s.parse::<u64>() {
        push_cardinal_int(spans, v, false, span);
    } else {
        spans.push(NormSpan::FixedHanzi {
            text: digits_to_hanzi(s, false),
            no_sandhi: true,
            yao_for_one: false,
            span,
        });
    }
}

fn nfkc_preserving_ellipsis_with_spans(input: &str) -> (String, Vec<TextSpan>) {
    let mut out = String::with_capacity(input.len());
    let mut spans = Vec::with_capacity(input.chars().count());
    let mut char_idx = 0usize;
    let mut utf16_idx = 0usize;
    for ch in input.chars() {
        let u16_len = ch.len_utf16();
        let span = TextSpan {
            char_start: char_idx,
            char_end: char_idx + 1,
            utf16_start: utf16_idx,
            utf16_end: utf16_idx + u16_len,
        };
        char_idx += 1;
        utf16_idx += u16_len;
        if ch == '…' {
            out.push('…');
            spans.push(span);
        } else if ch == '￥' {
            out.push('¥');
            spans.push(span);
        } else {
            for nc in std::iter::once(ch).nfkc() {
                out.push(nc);
                spans.push(span);
            }
        }
    }
    debug_assert_eq!(out.chars().count(), spans.len());
    (out, spans)
}

fn is_hanzi(ch: char) -> bool {
    let cp = ch as u32;
    (0x4E00..=0x9FFF).contains(&cp)
        || (0x3400..=0x4DBF).contains(&cp)
        || (0x20000..=0x2FA1F).contains(&cp)
        || cp == 0x3007
}

fn is_ascii_digit_at(bytes: &[u8], i: usize) -> bool {
    bytes.get(i).is_some_and(|b| b.is_ascii_digit())
}

fn scan_digits(bytes: &[u8], start: usize) -> usize {
    let mut i = start;
    while i < bytes.len() && bytes[i].is_ascii_digit() {
        i += 1;
    }
    i
}

/// Scan unsigned decimal or integer `(\d+(\.\d+)?)`. Returns `(end_idx, has_dot)`.
fn scan_unsigned_num(bytes: &[u8], start: usize) -> Option<(usize, bool)> {
    let d_end = scan_digits(bytes, start);
    if d_end == start {
        return None;
    }
    if bytes.get(d_end) == Some(&b'.') && is_ascii_digit_at(bytes, d_end + 1) {
        let f_end = scan_digits(bytes, d_end + 1);
        Some((f_end, true))
    } else {
        Some((d_end, false))
    }
}

/// Check if a negative sign `-` at `idx` is a unary minus (not a hyphen between two numbers/letters).
fn is_unary_minus(s: &str, idx: usize) -> bool {
    if idx == 0 {
        return true;
    }
    let prev = s[..idx].chars().next_back().unwrap();
    !prev.is_ascii_alphanumeric()
}

/// Match ISO/slash/dot date `YYYY(-|/|.)MM(-|/|.)DD` starting at `idx`.
fn try_parse_date(s: &str, idx: usize) -> Option<(usize, u32, u32, u32)> {
    let b = s.as_bytes();
    if idx > 0 && is_ascii_digit_at(b, idx - 1) {
        return None;
    }
    let y_end = scan_digits(b, idx);
    if y_end - idx != 4 {
        return None;
    }
    let sep = *b.get(y_end)?;
    if !matches!(sep, b'-' | b'/' | b'.') {
        return None;
    }
    let m_start = y_end + 1;
    let m_end = scan_digits(b, m_start);
    if !(1..=2).contains(&(m_end - m_start)) {
        return None;
    }
    if b.get(m_end) != Some(&sep) {
        return None;
    }
    let d_start = m_end + 1;
    let d_end = scan_digits(b, d_start);
    if !(1..=2).contains(&(d_end - d_start)) {
        return None;
    }
    if is_ascii_digit_at(b, d_end) || b.get(d_end) == Some(&sep) {
        return None;
    }
    let year: u32 = s[idx..y_end].parse().ok()?;
    let month: u32 = s[m_start..m_end].parse().ok()?;
    let day: u32 = s[d_start..d_end].parse().ok()?;
    if (1000..=2999).contains(&year) && (1..=12).contains(&month) && (1..=31).contains(&day) {
        Some((d_end, year, month, day))
    } else {
        None
    }
}

/// Match clock time `HH:MM(:SS)?` where MM (and SS if present) are EXACTLY 2 digits.
fn try_parse_time(s: &str, idx: usize) -> Option<(usize, u32, u32, Option<u32>)> {
    let b = s.as_bytes();
    if idx > 0 && (is_ascii_digit_at(b, idx - 1) || b[idx - 1] == b':') {
        return None;
    }
    let h_end = scan_digits(b, idx);
    if !(1..=2).contains(&(h_end - idx)) || b.get(h_end) != Some(&b':') {
        return None;
    }
    let m_start = h_end + 1;
    let m_end = scan_digits(b, m_start);
    if m_end - m_start != 2 {
        return None;
    }
    let hour: u32 = s[idx..h_end].parse().ok()?;
    let min: u32 = s[m_start..m_end].parse().ok()?;
    if hour > 23 || min > 59 {
        return None;
    }
    if b.get(m_end) == Some(&b':') {
        let s_start = m_end + 1;
        let s_end = scan_digits(b, s_start);
        if s_end - s_start == 2 && b.get(s_end) != Some(&b':') {
            let sec: u32 = s[s_start..s_end].parse().ok()?;
            if sec <= 59 {
                return Some((s_end, hour, min, Some(sec)));
            }
        }
        return None;
    }
    Some((m_end, hour, min, None))
}

fn has_non_phone_suffix(s: &str, end: usize) -> bool {
    let b = s.as_bytes();
    let Some(&next) = b.get(end) else {
        return false;
    };
    if next == b'.' {
        return is_ascii_digit_at(b, end + 1);
    }
    if matches!(next, b'%' | b':' | b'/') || next.is_ascii_alphabetic() {
        return true;
    }
    let after = &s[end..];
    after.starts_with('℃')
        || after.starts_with('°')
        || after.starts_with('℉')
        || after.starts_with('年')
}

/// Match hyphenated landline `0\d{2,3}-\d{7,8}`, service line `400/800-\d{3}-\d{4}`, or long phone/serial.
fn try_parse_phone_or_serial(s: &str, idx: usize) -> Option<(usize, String, bool)> {
    let b = s.as_bytes();
    if idx > 0 && is_ascii_digit_at(b, idx - 1) {
        return None;
    }
    let d1_end = scan_digits(b, idx);
    let d1_len = d1_end - idx;
    if d1_len == 0 {
        return None;
    }

    if b[idx] == b'0' && (3..=4).contains(&d1_len) && b.get(d1_end) == Some(&b'-') {
        let d2_start = d1_end + 1;
        let d2_end = scan_digits(b, d2_start);
        let d2_len = d2_end - d2_start;
        if (7..=8).contains(&d2_len) && !has_non_phone_suffix(s, d2_end) {
            let digits = format!("{}{}", &s[idx..d1_end], &s[d2_start..d2_end]);
            return Some((d2_end, digits, true));
        }
    }

    if (d1_len == 3 && (&s[idx..d1_end] == "400" || &s[idx..d1_end] == "800"))
        && b.get(d1_end) == Some(&b'-')
    {
        let d2_start = d1_end + 1;
        let d2_end = scan_digits(b, d2_start);
        if d2_end - d2_start == 3 && b.get(d2_end) == Some(&b'-') {
            let d3_start = d2_end + 1;
            let d3_end = scan_digits(b, d3_start);
            if d3_end - d3_start == 4 && !has_non_phone_suffix(s, d3_end) {
                let digits = format!(
                    "{}{}{}",
                    &s[idx..d1_end],
                    &s[d2_start..d2_end],
                    &s[d3_start..d3_end]
                );
                return Some((d3_end, digits, true));
            }
        }
    }

    if d1_len >= 7 && !has_non_phone_suffix(s, d1_end) {
        let digits = &s[idx..d1_end];
        if d1_len == 11 && b[idx] == b'1' && (b'3'..=b'9').contains(&b[idx + 1]) {
            return Some((d1_end, digits.to_string(), true));
        }
        if b[idx] == b'0' {
            return Some((d1_end, digits.to_string(), true));
        }
        // Keep round powers of 10 / cardinals like 1000000 and 100000000 as cardinals.
        let non_zero_count = digits.bytes().filter(|&c| c != b'0').count();
        let ends_many_zeros = digits.ends_with("0000");
        if !(ends_many_zeros && non_zero_count <= 3) && non_zero_count >= 3 {
            let is_phone = (7..=12).contains(&d1_len);
            return Some((d1_end, digits.to_string(), is_phone));
        }
    }
    None
}

/// Ordered longest-first unit table (case-sensitive).
static UNITS: &[(&str, &str)] = &[
    ("km/h", "千米每小时"),
    ("m/s", "米每秒"),
    ("GHz", "吉赫兹"),
    ("MHz", "兆赫兹"),
    ("kHz", "千赫兹"),
    ("Hz", "赫兹"),
    ("TB", "太字节"),
    ("GB", "吉字节"),
    ("MB", "兆字节"),
    ("KB", "千字节"),
    ("km", "千米"),
    ("cm", "厘米"),
    ("mm", "毫米"),
    ("um", "微米"),
    ("nm", "纳米"),
    ("kg", "千克"),
    ("mg", "毫克"),
    ("ml", "毫升"),
    ("mL", "毫升"),
    ("ms", "毫秒"),
    ("ns", "纳秒"),
    ("kW", "千瓦"),
    ("mA", "毫安"),
    ("m", "米"),
    ("g", "克"),
    ("L", "升"),
    ("s", "秒"),
    ("W", "瓦"),
    ("V", "伏"),
];

fn try_match_unit(s: &str, idx: usize) -> Option<(usize, &'static str)> {
    let rest = &s[idx..];
    for &(u, zh) in UNITS {
        if rest.starts_with(u) {
            let after = idx + u.len();
            // Do not match if immediately followed by another ASCII letter (e.g. `5msx` or `5min`)
            if s.as_bytes()
                .get(after)
                .is_some_and(|b| b.is_ascii_alphabetic())
            {
                continue;
            }
            return Some((after, zh));
        }
    }
    None
}

fn push_text(spans: &mut Vec<NormSpan>, text: &str, span: TextSpan) {
    if text.is_empty() {
        return;
    }
    let count = text.chars().count();
    if let Some(NormSpan::Text {
        text: last,
        char_spans,
    }) = spans.last_mut()
    {
        last.push_str(text);
        char_spans.extend(std::iter::repeat_n(span, count));
    } else {
        spans.push(NormSpan::Text {
            text: text.to_string(),
            char_spans: vec![span; count],
        });
    }
}

fn push_punct(spans: &mut Vec<NormSpan>, kind: PunctKind, span: TextSpan) {
    if let Some(NormSpan::Punct {
        kind: prev,
        span: prev_span,
    }) = spans.last_mut()
    {
        if *prev == kind {
            *prev_span = prev_span.merge(span);
            return;
        }
    }
    spans.push(NormSpan::Punct { kind, span });
}

#[inline]
fn span_for_bytes(
    start: usize,
    end: usize,
    byte_to_char: &[usize],
    char_spans: &[TextSpan],
) -> TextSpan {
    let c_start = byte_to_char[start];
    let c_end = byte_to_char[end];
    debug_assert!(c_start < c_end);
    char_spans[c_start].merge(char_spans[c_end - 1])
}

/// Normalize raw UTF-8 text (NFKC + OpenCC T2S + priority-ordered TN) into typed `NormSpan`s.
pub fn normalize(raw: &str, opencc: &OpenCcT2S) -> Vec<NormSpan> {
    let (nfkc, nfkc_spans) = nfkc_preserving_ellipsis_with_spans(raw);
    let (s, char_spans) = opencc.convert_with_spans(&nfkc, &nfkc_spans);
    let b = s.as_bytes();
    let len = s.len();

    let mut byte_to_char = vec![0usize; len + 1];
    for (ci, (bi, ch)) in s.char_indices().enumerate() {
        let ch_len = ch.len_utf8();
        for b_off in bi..bi + ch_len {
            byte_to_char[b_off] = ci;
        }
    }
    byte_to_char[len] = char_spans.len();

    let mut spans: Vec<NormSpan> = Vec::new();
    let mut i = 0usize;

    while i < len {
        if is_ascii_digit_at(b, i) {
            if let Some((end, year, month, day)) = try_parse_date(&s, i) {
                let span = span_for_bytes(i, end, &byte_to_char, &char_spans);
                spans.push(NormSpan::FixedHanzi {
                    text: digits_to_hanzi(&format!("{year:04}"), true),
                    no_sandhi: true,
                    yao_for_one: false,
                    span,
                });
                push_text(&mut spans, "年", span);
                push_cardinal_int(&mut spans, month as u64, true, span);
                push_text(&mut spans, "月", span);
                push_cardinal_int(&mut spans, day as u64, true, span);
                push_text(&mut spans, "日", span);
                i = end;
                continue;
            }
        }

        if is_ascii_digit_at(b, i) {
            if let Some((end, hour, min, sec)) = try_parse_time(&s, i) {
                let span = span_for_bytes(i, end, &byte_to_char, &char_spans);
                push_cardinal_int(&mut spans, hour as u64, false, span);
                push_text(&mut spans, "点", span);
                if min == 0 && sec.is_none() {
                    push_text(&mut spans, "整", span);
                } else {
                    if (1..10).contains(&min) {
                        push_text(&mut spans, "零", span);
                    }
                    push_cardinal_int(&mut spans, min as u64, false, span);
                    push_text(&mut spans, "分", span);
                    if let Some(sec_val) = sec {
                        if (1..10).contains(&sec_val) {
                            push_text(&mut spans, "零", span);
                        }
                        push_cardinal_int(&mut spans, sec_val as u64, false, span);
                        push_text(&mut spans, "秒", span);
                    }
                }
                i = end;
                continue;
            }
        }

        if is_ascii_digit_at(b, i) {
            if let Some((end, digits, yao)) = try_parse_phone_or_serial(&s, i) {
                let span = span_for_bytes(i, end, &byte_to_char, &char_spans);
                spans.push(NormSpan::FixedHanzi {
                    text: digits_to_hanzi(&digits, false),
                    no_sandhi: true,
                    yao_for_one: yao,
                    span,
                });
                i = end;
                continue;
            }
        }

        {
            let (has_neg, sym_idx) = if b[i] == b'-' && is_unary_minus(&s, i) {
                (true, i + 1)
            } else {
                (false, i)
            };
            if sym_idx < len {
                let rest = &s[sym_idx..];
                let currency = if let Some(r) = rest.strip_prefix('¥') {
                    Some(("元", rest.len() - r.len()))
                } else if let Some(r) = rest.strip_prefix('$') {
                    Some(("美元", rest.len() - r.len()))
                } else if let Some(r) = rest.strip_prefix('€') {
                    Some(("欧元", rest.len() - r.len()))
                } else if let Some(r) = rest.strip_prefix('£') {
                    Some(("英镑", rest.len() - r.len()))
                } else {
                    None
                };
                if let Some((unit_zh, sym_len)) = currency {
                    let num_start = sym_idx + sym_len;
                    if let Some((num_end, _)) = scan_unsigned_num(b, num_start) {
                        let span = span_for_bytes(i, num_end, &byte_to_char, &char_spans);
                        if has_neg {
                            push_text(&mut spans, "负", span);
                        }
                        push_number_str(&mut spans, &s[num_start..num_end], true, span);
                        push_text(&mut spans, unit_zh, span);
                        i = num_end;
                        continue;
                    }
                }
            }
        }

        if is_ascii_digit_at(b, i) {
            let mut j = i;
            while j < len && (b[j].is_ascii_alphanumeric() || b[j] == b'-') {
                j += 1;
            }
            let tok = &s[i..j];
            if tok.bytes().any(|c| c.is_ascii_alphabetic()) {
                if let Some(syls) = english::lookup_exact(tok) {
                    let span = span_for_bytes(i, j, &byte_to_char, &char_spans);
                    spans.push(NormSpan::PrePhonemized {
                        surface: tok.to_string(),
                        syllables: syls,
                        span,
                    });
                    i = j;
                    continue;
                }
            }
        }

        {
            let (has_neg, num_start) = if b[i] == b'-'
                && is_unary_minus(&s, i)
                && is_ascii_digit_at(b, i + 1)
            {
                (true, i + 1)
            } else {
                (false, i)
            };

            if is_ascii_digit_at(b, num_start) {
                if let Some((num_end, has_dot)) = scan_unsigned_num(b, num_start) {
                    let after = &s[num_end..];

                    if let Some(unit_len) = after
                        .strip_prefix("°C")
                        .or_else(|| after.strip_prefix("°c"))
                        .map(|r| after.len() - r.len())
                    {
                        let end = num_end + unit_len;
                        let span = span_for_bytes(i, end, &byte_to_char, &char_spans);
                        if has_neg {
                            push_text(&mut spans, "零下", span);
                        }
                        push_number_str(&mut spans, &s[num_start..num_end], false, span);
                        push_text(&mut spans, "摄氏度", span);
                        i = end;
                        continue;
                    }
                    if let Some(unit_len) = after
                        .strip_prefix("°F")
                        .or_else(|| after.strip_prefix("°f"))
                        .map(|r| after.len() - r.len())
                    {
                        let end = num_end + unit_len;
                        let span = span_for_bytes(i, end, &byte_to_char, &char_spans);
                        if has_neg {
                            push_text(&mut spans, "零下", span);
                        }
                        push_number_str(&mut spans, &s[num_start..num_end], false, span);
                        push_text(&mut spans, "华氏度", span);
                        i = end;
                        continue;
                    }

                    if after.starts_with('%') {
                        let end = num_end + 1;
                        let span = span_for_bytes(i, end, &byte_to_char, &char_spans);
                        if has_neg {
                            push_text(&mut spans, "负", span);
                        }
                        push_text(&mut spans, "百分之", span);
                        push_number_str(&mut spans, &s[num_start..num_end], false, span);
                        i = end;
                        continue;
                    }

                    if !has_neg && !has_dot {
                        if b.get(num_end) == Some(&b':') && is_ascii_digit_at(b, num_end + 1) {
                            let rhs_end = scan_digits(b, num_end + 1);
                            if !is_ascii_digit_at(b, rhs_end) && b.get(rhs_end) != Some(&b':') {
                                let span = span_for_bytes(i, rhs_end, &byte_to_char, &char_spans);
                                push_number_str(&mut spans, &s[num_start..num_end], false, span);
                                push_text(&mut spans, "比", span);
                                push_number_str(&mut spans, &s[num_end + 1..rhs_end], false, span);
                                i = rhs_end;
                                continue;
                            }
                        }
                        if b.get(num_end) == Some(&b'/') && is_ascii_digit_at(b, num_end + 1) {
                            let rhs_end = scan_digits(b, num_end + 1);
                            if !is_ascii_digit_at(b, rhs_end) && b.get(rhs_end) != Some(&b'/') {
                                // A/B -> B分之A
                                let span = span_for_bytes(i, rhs_end, &byte_to_char, &char_spans);
                                push_number_str(&mut spans, &s[num_end + 1..rhs_end], false, span);
                                push_text(&mut spans, "分之", span);
                                push_number_str(&mut spans, &s[num_start..num_end], false, span);
                                i = rhs_end;
                                continue;
                            }
                        }
                    }

                    if let Some((unit_end, unit_zh)) = try_match_unit(&s, num_end) {
                        let span = span_for_bytes(i, unit_end, &byte_to_char, &char_spans);
                        if has_neg {
                            push_text(&mut spans, "负", span);
                        }
                        push_number_str(&mut spans, &s[num_start..num_end], false, span);
                        push_text(&mut spans, unit_zh, span);
                        i = unit_end;
                        continue;
                    }

                    if !has_neg && !has_dot && num_end - num_start == 4 && after.starts_with('年') {
                        if let Ok(yr) = s[num_start..num_end].parse::<u32>() {
                            if (1000..=2999).contains(&yr) {
                                let span =
                                    span_for_bytes(num_start, num_end, &byte_to_char, &char_spans);
                                spans.push(NormSpan::FixedHanzi {
                                    text: digits_to_hanzi(&s[num_start..num_end], true),
                                    no_sandhi: true,
                                    yao_for_one: false,
                                    span,
                                });
                                i = num_end; // leave '年' for normal text processing
                                continue;
                            }
                        }
                    }

                    let span = span_for_bytes(i, num_end, &byte_to_char, &char_spans);
                    if has_neg {
                        push_text(&mut spans, "负", span);
                    }
                    push_number_str(&mut spans, &s[num_start..num_end], false, span);
                    i = num_end;
                    continue;
                }
            }
        }

        if b[i].is_ascii_alphabetic() {
            let mut j = i + 1;
            while j < len {
                if b[j].is_ascii_alphanumeric() {
                    j += 1;
                } else if b[j] == b'-'
                    && j + 1 < len
                    && b[j + 1].is_ascii_alphanumeric()
                {
                    j += 1;
                } else {
                    break;
                }
            }
            let tok = &s[i..j];
            let syls = english::phonemize_latin_token(tok);
            if !syls.is_empty() {
                let span = span_for_bytes(i, j, &byte_to_char, &char_spans);
                spans.push(NormSpan::PrePhonemized {
                    surface: tok.to_string(),
                    syllables: syls,
                    span,
                });
            }
            i = j;
            continue;
        }

        let rest = &s[i..];
        if rest.starts_with("……") {
            let end = i + "……".len();
            let span = span_for_bytes(i, end, &byte_to_char, &char_spans);
            push_punct(&mut spans, PunctKind::Ellipsis, span);
            i = end;
            continue;
        }
        if rest.starts_with("...") {
            let end = i + 3;
            let span = span_for_bytes(i, end, &byte_to_char, &char_spans);
            push_punct(&mut spans, PunctKind::Ellipsis, span);
            i = end;
            continue;
        }
        if rest.starts_with("——") {
            let end = i + "——".len();
            let span = span_for_bytes(i, end, &byte_to_char, &char_spans);
            push_punct(&mut spans, PunctKind::Dash, span);
            i = end;
            continue;
        }
        if rest.starts_with("--") {
            let end = i + 2;
            let span = span_for_bytes(i, end, &byte_to_char, &char_spans);
            push_punct(&mut spans, PunctKind::Dash, span);
            i = end;
            continue;
        }

        let ch = rest.chars().next().unwrap();
        let ch_len = ch.len_utf8();
        let span = span_for_bytes(i, i + ch_len, &byte_to_char, &char_spans);
        match ch {
            '…' => push_punct(&mut spans, PunctKind::Ellipsis, span),
            '—' | '–' => push_punct(&mut spans, PunctKind::Dash, span),
            '。' | '.' => push_punct(&mut spans, PunctKind::Period, span),
            '，' | ',' => push_punct(&mut spans, PunctKind::Comma, span),
            '？' | '?' => push_punct(&mut spans, PunctKind::Question, span),
            '！' | '!' => push_punct(&mut spans, PunctKind::Exclam, span),
            '；' | ';' | '：' | ':' | '、' => push_punct(&mut spans, PunctKind::Pause, span),
            c if is_hanzi(c) => {
                let mut buf = [0u8; 4];
                push_text(&mut spans, c.encode_utf8(&mut buf), span);
            }
            // Whitespace, quotes, brackets, emojis, symbols -> skipped cleanly (no <unk>)
            _ => {}
        }
        i += ch_len;
    }

    spans
}

#[cfg(test)]
mod tests {
    use super::*;

    fn to_text(spans: &[NormSpan]) -> String {
        let mut out = String::new();
        for sp in spans {
            match sp {
                NormSpan::Text { text, .. } => out.push_str(text),
                NormSpan::FixedHanzi { text, .. } => out.push_str(text),
                NormSpan::PrePhonemized { surface, .. } => {
                    out.push('[');
                    out.push_str(surface);
                    out.push(']');
                }
                NormSpan::Punct { kind, .. } => out.push(match kind {
                    PunctKind::Comma => ',',
                    PunctKind::Period => '.',
                    PunctKind::Question => '?',
                    PunctKind::Exclam => '!',
                    PunctKind::Dash => '—',
                    PunctKind::Ellipsis => '…',
                    PunctKind::Pause => ';',
                }),
            }
        }
        out
    }

    #[test]
    fn tn_priority_order() {
        let cc = OpenCcT2S::load_embedded();
        assert_eq!(to_text(&normalize("2026-12-28", &cc)), "二〇二六年十二月二十八日");
        assert_eq!(to_text(&normalize("2026/11/23", &cc)), "二〇二六年十一月二十三日");
        assert_eq!(to_text(&normalize("14:30:05", &cc)), "十四点三十分零五秒");
        assert_eq!(to_text(&normalize("09:05", &cc)), "九点零五分");
        assert_eq!(to_text(&normalize("3:2", &cc)), "三比二");
        assert_eq!(to_text(&normalize("3/4", &cc)), "四分之三");
        assert_eq!(to_text(&normalize("-5.5℃", &cc)), "零下五点五摄氏度");
        assert_eq!(to_text(&normalize("36.5°C", &cc)), "三十六点五摄氏度");
        assert_eq!(to_text(&normalize("¥199.50", &cc)), "一百九十九点五元");
        assert_eq!(to_text(&normalize("-¥50", &cc)), "负五十元");
        assert_eq!(to_text(&normalize("$9.9", &cc)), "九点九美元");
        assert_eq!(to_text(&normalize("€100", &cc)), "一百欧元");
        assert_eq!(to_text(&normalize("100%", &cc)), "百分之一百");
        assert_eq!(to_text(&normalize("-12.5%", &cc)), "负百分之十二点五");
        assert_eq!(to_text(&normalize("50km", &cc)), "五十千米");
        assert_eq!(to_text(&normalize("100km/h", &cc)), "一百千米每小时");
        assert_eq!(to_text(&normalize("3.5GHz", &cc)), "三点五吉赫兹");
        assert_eq!(to_text(&normalize("512MB", &cc)), "五百一十二兆字节");
        assert_eq!(to_text(&normalize("10000", &cc)), "一万");
        assert_eq!(to_text(&normalize("100000000", &cc)), "一亿");
        assert_eq!(to_text(&normalize("-42", &cc)), "负四十二");
        assert_eq!(to_text(&normalize("3.14", &cc)), "三点一四");
        assert_eq!(to_text(&normalize("１２３％", &cc)), "百分之一百二十三");
        assert_eq!(to_text(&normalize("打开App和Wi-Fi", &cc)), "打开[App]和[Wi-Fi]");
        assert_eq!(to_text(&normalize("支持5G网络", &cc)), "支持[5G]网络");

        let phone = normalize("13800138000", &cc);
        assert_eq!(
            phone,
            vec![NormSpan::FixedHanzi {
                text: "一三八零零一三八零零零".to_string(),
                no_sandhi: true,
                yao_for_one: true,
                span: TextSpan {
                    char_start: 0,
                    char_end: 11,
                    utf16_start: 0,
                    utf16_end: 11,
                },
            }]
        );
    }

    #[test]
    fn tn_regression_edge_cases() {
        let cc = OpenCcT2S::load_embedded();

        assert_eq!(to_text(&normalize("14:00:05", &cc)), "十四点零分零五秒");
        assert_eq!(to_text(&normalize("14:30:00", &cc)), "十四点三十分零秒");
        assert_eq!(to_text(&normalize("14:00:00", &cc)), "十四点零分零秒");
        assert_eq!(to_text(&normalize("14:00", &cc)), "十四点整");

        assert_eq!(to_text(&normalize("5g", &cc)), "五克");
        assert_eq!(to_text(&normalize("3g", &cc)), "三克");
        assert_eq!(to_text(&normalize("4g", &cc)), "四克");
        assert_eq!(to_text(&normalize("6g", &cc)), "六克");
        assert_eq!(to_text(&normalize("5G", &cc)), "[5G]");
        assert_eq!(to_text(&normalize("4G", &cc)), "[4G]");

        assert_eq!(
            normalize("13800138000.", &cc),
            vec![
                NormSpan::FixedHanzi {
                    text: "一三八零零一三八零零零".to_string(),
                    no_sandhi: true,
                    yao_for_one: true,
                    span: TextSpan {
                        char_start: 0,
                        char_end: 11,
                        utf16_start: 0,
                        utf16_end: 11,
                    },
                },
                NormSpan::Punct {
                    kind: PunctKind::Period,
                    span: TextSpan {
                        char_start: 11,
                        char_end: 12,
                        utf16_start: 11,
                        utf16_end: 12,
                    },
                },
            ]
        );
        assert_eq!(to_text(&normalize("1234567%", &cc)), "百分之一百二十三万四千五百六十七");
        assert_eq!(to_text(&normalize("1234567km", &cc)), "一百二十三万四千五百六十七千米");
        assert_eq!(to_text(&normalize("1234567℃", &cc)), "一百二十三万四千五百六十七摄氏度");
        assert_eq!(to_text(&normalize("1234567:2", &cc)), "一百二十三万四千五百六十七比二");
        assert_eq!(to_text(&normalize("1234567/2", &cc)), "二分之一百二十三万四千五百六十七");
        assert_eq!(to_text(&normalize("1234567年", &cc)), "一百二十三万四千五百六十七年");

        assert_eq!(int_to_hanzi(10_000_000_000_000_000), "一万兆");
        assert_eq!(int_to_hanzi(10_000_000_000_000_001), "一万兆零一");
        assert!(!int_to_hanzi(u64::MAX).is_empty());
        assert_eq!(to_text(&normalize("10000000000000000", &cc)), "一万兆");
    }
}
