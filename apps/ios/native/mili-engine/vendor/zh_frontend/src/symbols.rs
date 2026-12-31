//! Exact `zh-l1-1` 72-symbol Mandarin phonetic inventory and pinyin parser.

pub const PITCH_VALUES: u8 = 6;
pub const SYMBOL_COUNT: usize = 72;

pub const SYM_PAD: u8 = 0;
pub const SYM_BOS: u8 = 1;
pub const SYM_EOS: u8 = 2;
pub const SYM_SP: u8 = 3;
pub const SYM_UNK: u8 = 4;

pub const SYM_BREAK_1: u8 = 5;
pub const SYM_BREAK_2: u8 = 6;
pub const SYM_COMMA: u8 = 7;
pub const SYM_PERIOD: u8 = 8;
pub const SYM_QUESTION: u8 = 9;
pub const SYM_EXCLAM: u8 = 10;
pub const SYM_DASH: u8 = 11;
pub const SYM_ELLIPSIS: u8 = 12;

pub const INITIAL_START: u8 = 13;
pub const INITIAL_END: u8 = 33;
pub const FINAL_START: u8 = 34;
pub const FINAL_END: u8 = 71;
pub const SYM_ER: u8 = 69;

pub const NO_INITIAL: u8 = 0xFF;

/// Exact 72-symbol `zh-l1-1` inventory:
/// - 0..=4:   5 specials (`<pad>`, `<bos>`, `<eos>`, `<sp>`, `<unk>`)
/// - 5..=12:  8 punctuation & prosodic breaks (`#1`, `#2`, `,`, `.`, `?`, `!`, `—`, `…`)
/// - 13..=33: 21 initials
/// - 34..=71: 38 finals (including `er`, `ir`, `iz`)
pub const SYMBOLS: [&str; SYMBOL_COUNT] = [
    "<pad>", "<bos>", "<eos>", "<sp>", "<unk>",
    "#1", "#2", ",", ".", "?", "!", "—", "…",
    "b", "p", "m", "f", "d", "t", "n", "l", "g", "k", "h", "j", "q", "x", "zh", "ch", "sh", "r",
    "z", "c", "s",
    "a", "o", "e", "i", "u", "ü", "ai", "ei", "ao", "ou", "ia", "ie", "iao", "iu", "ua", "uo",
    "uai", "ui", "üe", "an", "en", "ang", "eng", "ong", "ian", "in", "iang", "ing", "iong", "uan",
    "un", "uang", "ueng", "üan", "ün", "er", "ir", "iz",
];

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ParsedSyllable {
    pub initial: Option<u8>,
    pub final_id: u8,
    pub tone: u8,
    /// Canonical numbered pinyin without sandhi/symbol-encoding quirks (e.g. `nu:3`, `lu:4`, `le5`, `xing2`).
    pub base_pinyin: String,
}

impl ParsedSyllable {
    pub fn with_tone(&self, new_tone: u8) -> Self {
        Self {
            initial: self.initial,
            final_id: self.final_id,
            tone: new_tone,
            base_pinyin: self.base_pinyin.clone(),
        }
    }

    /// Return numbered pinyin in CPP format (`u:` for `lü/nü/lüe/nüe`, `u` for `ju/qu/xu/yu`, tone `1..=5`).
    pub fn to_cpp_pinyin(&self) -> String {
        format!("{}{}", self.base_pinyin, self.tone)
    }
}

pub fn symbol_id(sym: &str) -> Option<u8> {
    SYMBOLS.iter().position(|&s| s == sym).map(|i| i as u8)
}

pub fn symbol_str(id: u8) -> &'static str {
    SYMBOLS[id as usize]
}

pub fn is_non_phone(id: u8) -> bool {
    id < INITIAL_START
}

pub fn is_initial(id: u8) -> bool {
    (INITIAL_START..=INITIAL_END).contains(&id)
}

pub fn is_final(id: u8) -> bool {
    (FINAL_START..=FINAL_END).contains(&id)
}

fn find_initial(s: &str) -> Option<u8> {
    for id in INITIAL_START..=INITIAL_END {
        if SYMBOLS[id as usize] == s {
            return Some(id);
        }
    }
    None
}

fn find_final(s: &str) -> Option<u8> {
    for id in FINAL_START..=FINAL_END {
        if SYMBOLS[id as usize] == s {
            return Some(id);
        }
    }
    None
}

/// Convert a numbered pinyin string (e.g. `"lv4"`, `"lu:4"`, `"nu:e4"`, `"zhi1"`, `"yu2"`, `"le5"`, `"hm2"`)
/// into a validated `ParsedSyllable` inside the exact 72-symbol `zh-l1-1` inventory.
pub fn parse_pinyin(input: &str) -> Option<ParsedSyllable> {
    let trimmed = input.trim().to_ascii_lowercase();
    if trimmed.is_empty() {
        return None;
    }

    let (raw_body, tone) = match trimmed.as_bytes().last().copied() {
        Some(b'1'..=b'5') => {
            let t = trimmed.as_bytes()[trimmed.len() - 1] - b'0';
            (&trimmed[..trimmed.len() - 1], t)
        }
        Some(b'0') => (&trimmed[..trimmed.len() - 1], 5),
        _ => (trimmed.as_str(), 5),
    };

    if raw_body.is_empty() {
        return None;
    }

    let norm = raw_body.replace("u:", "ü").replace('v', "ü");
    parse_normalized_base(&norm, tone)
}

/// Parse a base syllable (lowercase, `ü` already normalized, no trailing tone digit) + tone `1..=5`.
pub fn parse_normalized_base(raw: &str, tone: u8) -> Option<ParsedSyllable> {
    let tone = if (1..=5).contains(&tone) { tone } else { 5 };

    // Rare interjections & non-standard dictionary spellings
    match raw {
        "ê" => {
            return Some(ParsedSyllable {
                initial: None,
                final_id: find_final("e")?,
                tone,
                base_pinyin: "e".to_string(),
            });
        }
        "hm" => {
            return Some(ParsedSyllable {
                initial: find_initial("h"),
                final_id: find_final("eng")?,
                tone,
                base_pinyin: "hm".to_string(),
            });
        }
        "hng" => {
            return Some(ParsedSyllable {
                initial: find_initial("h"),
                final_id: find_final("eng")?,
                tone,
                base_pinyin: "hng".to_string(),
            });
        }
        "m" => {
            return Some(ParsedSyllable {
                initial: find_initial("m"),
                final_id: find_final("o")?,
                tone,
                base_pinyin: "m".to_string(),
            });
        }
        "n" => {
            return Some(ParsedSyllable {
                initial: None,
                final_id: find_final("en")?,
                tone,
                base_pinyin: "n".to_string(),
            });
        }
        "ng" => {
            return Some(ParsedSyllable {
                initial: None,
                final_id: find_final("eng")?,
                tone,
                base_pinyin: "ng".to_string(),
            });
        }
        "wong" => {
            return Some(ParsedSyllable {
                initial: None,
                final_id: find_final("ueng")?,
                tone,
                base_pinyin: "weng".to_string(),
            });
        }
        _ => {}
    }

    let cpp_base = match raw {
        "lü" | "nü" | "lüe" | "nüe" | "lüan" | "nüan" | "lün" | "nün" => {
            raw.replace('ü', "u:")
        }
        _ => raw.replace('ü', "u"),
    };

    let (initial, fin_str): (Option<u8>, String) = if let Some(rem) = raw.strip_prefix('y') {
        let f = match rem {
            "i" | "in" | "ing" => rem.to_string(),
            "ou" => "iu".to_string(),
            "o" => "o".to_string(),
            _ if rem.starts_with('u') => format!("ü{}", &rem[1..]),
            _ if rem.starts_with('ü') => rem.to_string(),
            _ => format!("i{rem}"),
        };
        (None, f)
    } else if let Some(rem) = raw.strip_prefix('w') {
        let f = match rem {
            "u" => "u".to_string(),
            "ei" => "ui".to_string(),
            "en" => "un".to_string(),
            _ => format!("u{rem}"),
        };
        (None, f)
    } else {
        let (ini_str, rest) = if let Some(r) = raw.strip_prefix("zh") {
            ("zh", r)
        } else if let Some(r) = raw.strip_prefix("ch") {
            ("ch", r)
        } else if let Some(r) = raw.strip_prefix("sh") {
            ("sh", r)
        } else {
            let first = raw.chars().next()?;
            let mut buf = [0u8; 4];
            let s = first.encode_utf8(&mut buf);
            if find_initial(s).is_some() {
                (
                    SYMBOLS[find_initial(s).unwrap() as usize],
                    &raw[first.len_utf8()..],
                )
            } else {
                ("", raw)
            }
        };

        let ini_id = if ini_str.is_empty() {
            None
        } else {
            find_initial(ini_str)
        };

        let mut f = if matches!(ini_str, "j" | "q" | "x") && rest.starts_with('u') {
            format!("ü{}", &rest[1..])
        } else if matches!(ini_str, "zh" | "ch" | "sh" | "r") && rest == "i" {
            "ir".to_string()
        } else if matches!(ini_str, "z" | "c" | "s") && rest == "i" {
            "iz".to_string()
        } else {
            rest.to_string()
        };

        f = match f.as_str() {
            "iou" => "iu".to_string(),
            "uei" => "ui".to_string(),
            "uen" => "un".to_string(),
            "io" => "o".to_string(),
            _ => f,
        };

        (ini_id, f)
    };

    let final_id = find_final(&fin_str)?;
    Some(ParsedSyllable {
        initial,
        final_id,
        tone,
        base_pinyin: cpp_base,
    })
}

/// Format a `ParsedSyllable` as numbered CPP pinyin (e.g. `"nu:3"`).
pub fn to_cpp_pinyin(syl: &ParsedSyllable) -> String {
    syl.to_cpp_pinyin()
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::collections::HashSet;

    #[test]
    fn exact_72_unique_symbols() {
        assert_eq!(SYMBOLS.len(), 72);
        let uniq: HashSet<&str> = SYMBOLS.iter().copied().collect();
        assert_eq!(uniq.len(), 72);
        assert_eq!(symbol_id("<pad>"), Some(0));
        assert_eq!(symbol_id("#1"), Some(5));
        assert_eq!(symbol_id("b"), Some(13));
        assert_eq!(symbol_id("s"), Some(33));
        assert_eq!(symbol_id("a"), Some(34));
        assert_eq!(symbol_id("er"), Some(69));
        assert_eq!(symbol_id("ir"), Some(70));
        assert_eq!(symbol_id("iz"), Some(71));
        assert_eq!(PITCH_VALUES, 6);
    }

    #[test]
    fn phonology_normalization() {
        let zhi = parse_pinyin("zhi1").unwrap();
        assert_eq!(zhi.initial.map(symbol_str), Some("zh"));
        assert_eq!(symbol_str(zhi.final_id), "ir");
        assert_eq!(zhi.tone, 1);

        let zi = parse_pinyin("zi5").unwrap();
        assert_eq!(zi.initial.map(symbol_str), Some("z"));
        assert_eq!(symbol_str(zi.final_id), "iz");
        assert_eq!(zi.tone, 5);

        let yu = parse_pinyin("yu2").unwrap();
        assert_eq!(yu.initial, None);
        assert_eq!(symbol_str(yu.final_id), "ü");
        assert_eq!(yu.to_cpp_pinyin(), "yu2");

        let yue = parse_pinyin("yue4").unwrap();
        assert_eq!(yue.initial, None);
        assert_eq!(symbol_str(yue.final_id), "üe");
        assert_eq!(yue.to_cpp_pinyin(), "yue4");

        let wu = parse_pinyin("wu3").unwrap();
        assert_eq!(wu.initial, None);
        assert_eq!(symbol_str(wu.final_id), "u");

        let yi = parse_pinyin("yi1").unwrap();
        assert_eq!(yi.initial, None);
        assert_eq!(symbol_str(yi.final_id), "i");

        let ju = parse_pinyin("ju4").unwrap();
        assert_eq!(ju.initial.map(symbol_str), Some("j"));
        assert_eq!(symbol_str(ju.final_id), "ü");
        assert_eq!(ju.to_cpp_pinyin(), "ju4");

        let lv = parse_pinyin("lv4").unwrap();
        assert_eq!(lv.initial.map(symbol_str), Some("l"));
        assert_eq!(symbol_str(lv.final_id), "ü");
        assert_eq!(lv.to_cpp_pinyin(), "lu:4");

        let nue = parse_pinyin("nu:e4").unwrap();
        assert_eq!(nue.initial.map(symbol_str), Some("n"));
        assert_eq!(symbol_str(nue.final_id), "üe");
        assert_eq!(nue.to_cpp_pinyin(), "nu:e4");

        for s in ["hm2", "hng4", "m2", "n4", "ng4", "ê4"] {
            let p = parse_pinyin(s).expect(s);
            assert!(is_final(p.final_id));
        }

        for (raw, expected_fin, expected_cpp) in [
            ("yü4", "ü", "yu4"),
            ("yv4", "ü", "yu4"),
            ("yüe4", "üe", "yue4"),
            ("yve4", "üe", "yue4"),
            ("yüan2", "üan", "yuan2"),
            ("yvn2", "ün", "yun2"),
        ] {
            let p = parse_pinyin(raw).unwrap_or_else(|| panic!("failed to parse {raw}"));
            assert_eq!(p.initial, None);
            assert_eq!(symbol_str(p.final_id), expected_fin);
            assert_eq!(p.to_cpp_pinyin(), expected_cpp);
        }
    }
}
