//! Curated Mandarin pronunciation table for English tech/daily acronyms, loanwords, and A-Z letters.
//! Every entry maps strictly to valid `zh-l1-1` syllables (zero `<unk>`, zero silent drops).

use crate::symbols::{parse_pinyin, ParsedSyllable};

/// Mandarin letter readings for A..=Z (all valid 72-symbol syllables).
pub fn letter_syllables(ch: char) -> Option<&'static [&'static str]> {
    let s: &'static [&'static str] = match ch.to_ascii_uppercase() {
        'A' => &["ei1"],
        'B' => &["bi4"],
        'C' => &["xi1"],
        'D' => &["di4"],
        'E' => &["yi4"],
        'F' => &["ai4", "fu5"],
        'G' => &["ji4"],
        'H' => &["ai4", "chi5"],
        'I' => &["ai4"],
        'J' => &["zhei4"],
        'K' => &["kei4"],
        'L' => &["ai4", "lu5"],
        'M' => &["ai4", "mu5"],
        'N' => &["en1"],
        'O' => &["ou1"],
        'P' => &["pi4"],
        'Q' => &["qiu1"],
        'R' => &["a4", "er5"],
        'S' => &["ai4", "si5"],
        'T' => &["ti4"],
        'U' => &["you1"],
        'V' => &["wei1"],
        'W' => &["da2", "bu5", "liu4"],
        'X' => &["ai4", "ke5", "si5"],
        'Y' => &["wai4"],
        'Z' => &["zei4"],
        _ => return None,
    };
    Some(s)
}

/// Case-sensitive entries where lowercase collides with measurement units (e.g. `5G` vs `5g` grams).
pub static CASE_SENSITIVE_LEXICON: &[(&str, &[&str])] = &[
    ("3G", &["san1", "ji4"]),
    ("4G", &["si4", "ji4"]),
    ("5G", &["wu3", "ji4"]),
    ("6G", &["liu4", "ji4"]),
];

/// Curated loanwords, tech terms, and acronyms (matched case-insensitively on normalized key).
pub static LEXICON: &[(&str, &[&str])] = &[
    ("app", &["ai4", "pu5"]),
    ("ai", &["ei1", "ai4"]),
    ("ios", &["ai4", "ou1", "ai4", "si5"]),
    ("wi-fi", &["wai1", "fai1"]),
    ("wifi", &["wai1", "fai1"]),
    ("cpu", &["xi1", "pi4", "you1"]),
    ("gpu", &["ji4", "pi4", "you1"]),
    ("npu", &["en1", "pi4", "you1"]),
    ("tpu", &["ti4", "pi4", "you1"]),
    ("api", &["ei1", "pi4", "ai4"]),
    ("sdk", &["ai4", "si5", "di4", "kei4"]),
    ("url", &["you1", "a4", "er5", "ai4", "lu5"]),
    ("http", &["ai4", "chi5", "ti4", "ti4", "pi4"]),
    ("https", &["ai4", "chi5", "ti4", "ti4", "pi4", "ai4", "si5"]),
    ("usb", &["you1", "ai4", "si5", "bi4"]),
    ("pdf", &["pi4", "di4", "ai4", "fu5"]),
    ("vip", &["wei1", "ai4", "pi4"]),
    ("ceo", &["xi1", "yi4", "ou1"]),
    ("cto", &["xi1", "ti4", "ou1"]),
    ("cfo", &["xi1", "ai4", "fu5", "ou1"]),
    ("coo", &["xi1", "ou1", "ou1"]),
    ("gps", &["ji4", "pi4", "ai4", "si5"]),
    ("vpn", &["wei1", "pi4", "en1"]),
    ("html", &["ai4", "chi5", "ti4", "ai4", "mu5", "ai4", "lu5"]),
    ("css", &["xi1", "ai4", "si5", "ai4", "si5"]),
    ("json", &["zhei4", "sen1"]),
    ("sql", &["ai4", "si5", "qiu1", "ai4", "lu5"]),
    ("cli", &["xi1", "ai4", "lu5", "ai4"]),
    ("gui", &["ji4", "you1", "ai4"]),
    ("tts", &["ti4", "ti4", "ai4", "si5"]),
    ("asr", &["ei1", "ai4", "si5", "a4", "er5"]),
    ("llm", &["ai4", "lu5", "ai4", "lu5", "ai4", "mu5"]),
    ("nlp", &["en1", "ai4", "lu5", "pi4"]),
    ("ok", &["ou1", "kei4"]),
    ("id", &["ai4", "di4"]),
    ("ip", &["ai4", "pi4"]),
    ("it", &["ai4", "ti4"]),
    ("pc", &["pi4", "xi1"]),
    ("tv", &["ti4", "wei1"]),
    ("mp3", &["ai4", "mu5", "pi4", "san1"]),
    ("mp4", &["ai4", "mu5", "pi4", "si4"]),
    ("2d", &["er4", "di4"]),
    ("3d", &["san1", "di4"]),
    ("4k", &["si4", "kei4"]),
    ("8k", &["ba1", "kei4"]),
    ("iphone", &["ai4", "feng1"]),
    ("ipad", &["ai4", "pai4", "de5"]),
    ("mac", &["mai4", "ke4"]),
    ("macos", &["mai4", "ke4", "ou1", "ai4", "si5"]),
    ("android", &["an1", "zhuo2"]),
    ("linux", &["li4", "na4", "ke4", "si1"]),
    ("windows", &["wen1", "dou4", "si1"]),
    ("python", &["pai1", "sen1"]),
    ("rust", &["la1", "si1", "te4"]),
    ("flutter", &["fu2", "la1", "te4"]),
    ("gguf", &["ji4", "ji4", "you1", "ai4", "fu5"]),
    ("onnx", &["ou1", "en1", "en1", "ai4", "ke5", "si5"]),
    ("bluetooth", &["lan2", "ya2"]),
    ("github", &["ji2", "te4", "ha1", "bu4"]),
    ("google", &["gu3", "ge1"]),
    ("apple", &["ping2", "guo3"]),
    ("openai", &["ou1", "pen1", "ei1", "ai4"]),
    ("chatgpt", &["cha2", "te4", "ji4", "pi4", "ti4"]),
    ("wechat", &["wei1", "xin4"]),
    ("docker", &["dao1", "ke4"]),
    ("ram", &["a4", "er5", "ei1", "ai4", "mu5"]),
    ("rom", &["a4", "er5", "ou1", "ai4", "mu5"]),
    ("ssd", &["ai4", "si5", "ai4", "si5", "di4"]),
    ("led", &["ai4", "lu5", "yi4", "di4"]),
    ("oled", &["ou1", "ai4", "lu5", "yi4", "di4"]),
    ("lcd", &["ai4", "lu5", "xi1", "di4"]),
    ("hdmi", &["ai4", "chi5", "di4", "ai4", "mu5", "ai4"]),
    ("nfc", &["en1", "ai4", "fu5", "xi1"]),
    ("qr", &["qiu1", "a4", "er5"]),
    ("sim", &["ai4", "si5", "ai4", "ai4", "mu5"]),
    ("sms", &["ai4", "si5", "ai4", "mu5", "ai4", "si5"]),
    ("atm", &["ei1", "ti4", "ai4", "mu5"]),
    ("gdp", &["ji4", "di4", "pi4"]),
    ("kpi", &["kei4", "pi4", "ai4"]),
    ("roi", &["a4", "er5", "ou1", "ai4"]),
    ("pr", &["pi4", "a4", "er5"]),
    ("hr", &["ai4", "chi5", "a4", "er5"]),
    ("pm", &["pi4", "ai4", "mu5"]),
    ("qa", &["qiu1", "ei1"]),
    ("ui", &["you1", "ai4"]),
    ("ux", &["you1", "ai4", "ke5", "si5"]),
    ("vr", &["wei1", "a4", "er5"]),
    ("ar", &["ei1", "a4", "er5"]),
    ("xr", &["ai4", "ke5", "si5", "a4", "er5"]),
    ("iot", &["ai4", "ou1", "ti4"]),
    ("saas", &["sa4", "si1"]),
    ("faq", &["ai4", "fu5", "ei1", "qiu1"]),
    ("diy", &["di4", "ai4", "wai4"]),
    ("nba", &["en1", "bi4", "ei1"]),
    ("cctv", &["xi1", "xi1", "ti4", "wei1"]),
    ("ufo", &["you1", "ai4", "fu5", "ou1"]),
    ("dna", &["di4", "en1", "ei1"]),
    ("rna", &["a4", "er5", "en1", "ei1"]),
    ("ct", &["xi1", "ti4"]),
    ("mri", &["ai4", "mu5", "a4", "er5", "ai4"]),
    ("icu", &["ai4", "xi1", "you1"]),
    ("ppt", &["pi4", "pi4", "ti4"]),
    ("word", &["wo4", "de5"]),
    ("excel", &["yi4", "ke4", "sai4", "er3"]),
    ("email", &["yi1", "mei4", "er3"]),
    ("hello", &["ha1", "lou2"]),
    ("hi", &["hai1"]),
    ("bye", &["bai4"]),
    ("yes", &["ye4", "si1"]),
    ("no", &["nou4"]),
    ("test", &["tai4", "si1", "te4"]),
    ("demo", &["dai4", "mou4"]),
    ("beta", &["bei4", "ta3"]),
    ("alpha", &["a1", "er3", "fa3"]),
    ("pro", &["pu3", "luo2"]),
    ("max", &["mai4", "ke4", "si1"]),
    ("mini", &["mi2", "ni3"]),
    ("plus", &["pu3", "la1", "si1"]),
    ("ultra", &["ao4", "te4", "la1"]),
];

fn digit_pinyin(d: char) -> Option<&'static str> {
    Some(match d {
        '0' => "ling2",
        '1' => "yi1",
        '2' => "er4",
        '3' => "san1",
        '4' => "si4",
        '5' => "wu3",
        '6' => "liu4",
        '7' => "qi1",
        '8' => "ba1",
        '9' => "jiu3",
        _ => return None,
    })
}

fn parse_entry(syls: &[&str]) -> Option<Vec<ParsedSyllable>> {
    let mut out = Vec::with_capacity(syls.len());
    for &s in syls {
        if let Some(p) = parse_pinyin(s) {
            out.push(p);
        }
    }
    if out.is_empty() {
        None
    } else {
        Some(out)
    }
}

pub fn lookup_exact(token: &str) -> Option<Vec<ParsedSyllable>> {
    for &(entry, syls) in CASE_SENSITIVE_LEXICON {
        if entry == token {
            return parse_entry(syls);
        }
    }
    let key = token.to_ascii_lowercase();
    for &(entry, syls) in LEXICON {
        if entry == key {
            return parse_entry(syls);
        }
    }
    None
}

/// Look up an English token in the curated dictionary, or fall back to letter-by-letter
/// (plus digit) Mandarin reading so ASCII tokens are never silently dropped or `<unk>`.
pub fn phonemize_latin_token(token: &str) -> Vec<ParsedSyllable> {
    if let Some(syls) = lookup_exact(token) {
        return syls;
    }
    if token.contains('-') {
        let mut out = Vec::new();
        for part in token.split('-').filter(|p| !p.is_empty()) {
            out.extend(phonemize_latin_token(part));
        }
        if !out.is_empty() {
            return out;
        }
    }
    let mut out = Vec::new();
    for ch in token.chars() {
        if let Some(syls) = letter_syllables(ch) {
            for &s in syls {
                if let Some(p) = parse_pinyin(s) {
                    out.push(p);
                }
            }
        } else if let Some(ds) = digit_pinyin(ch) {
            if let Some(p) = parse_pinyin(ds) {
                out.push(p);
            }
        }
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::symbols::is_final;

    #[test]
    fn all_english_entries_parse_cleanly() {
        for ch in 'A'..='Z' {
            let syls = letter_syllables(ch).unwrap();
            assert!(!syls.is_empty());
            for &s in syls {
                let p = parse_pinyin(s).unwrap_or_else(|| panic!("bad letter {ch} -> {s}"));
                assert!(is_final(p.final_id));
            }
        }
        for &(word, syls) in CASE_SENSITIVE_LEXICON.iter().chain(LEXICON.iter()) {
            assert!(!syls.is_empty(), "empty entry {word}");
            for &s in syls {
                let p = parse_pinyin(s).unwrap_or_else(|| panic!("bad word {word} -> {s}"));
                assert!(is_final(p.final_id));
            }
        }
    }

    #[test]
    fn telecom_g_is_case_sensitive() {
        assert!(lookup_exact("5G").is_some());
        assert!(lookup_exact("4G").is_some());
        assert!(lookup_exact("3G").is_some());
        assert!(lookup_exact("6G").is_some());
        assert!(lookup_exact("5g").is_none());
        assert!(lookup_exact("4g").is_none());
    }

    #[test]
    fn key_acronyms_resolve() {
        for tok in ["App", "AI", "iOS", "Wi-Fi", "CPU", "API", "5G", "USB", "PDF"] {
            let syls = phonemize_latin_token(tok);
            assert!(!syls.is_empty(), "{tok} produced empty syllables");
        }
    }
}
