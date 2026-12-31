//! Mandarin Grapheme-to-Phoneme (G2P) with `jieba-rs` segmentation/POS tagging,
//! packed `phrase-pinyin-data` longest-match resolution, POS-aware polyphone/particle
//! disambiguation, and curated lexical erhua detection.

use jieba_rs::Jieba;

use crate::erhua;
use crate::lexicon::Lexicon;
use crate::symbols::{parse_pinyin, ParsedSyllable, SYM_ER};
use crate::tn::{NormSpan, PunctKind};
use crate::TextSpan;

/// Provenance of a token's pre-sandhi reading before optional neural disambiguation.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ResolutionSource {
    /// Default single-character dictionary reading (ambiguous for polyphones).
    SingleCharFallback,
    /// Multi-character phrase match from the embedded phrase lexicon.
    LexiconPhrase,
    /// Structural, POS, or curated erhua disambiguation rule in `g2p`.
    ContextRule,
    /// Fixed normalized span (digits, dates, telephone `yao1`, pre-phonemized English).
    FixedSpan,
}

#[derive(Debug, Clone)]
pub struct CharToken {
    pub ch: char,
    pub syl: ParsedSyllable,
    /// Original pre-sandhi lexical tone (used by `一` sandhi on neutral-tone words like `一个`).
    pub lexical_tone: u8,
    /// True for digits/dates/phones/ordinals/compound inner `一` exempt from tone sandhi.
    pub no_sandhi: bool,
    /// True iff this `儿` is a lexical erhua suffix (emits `("er", 5)` in zh-l1-1 and `"r5"` in CPP).
    pub is_erhua: bool,
    /// Provenance of the current reading before optional neural disambiguation.
    pub source: ResolutionSource,
    /// Original char index when aligning back to a raw sentence (used by `predict_char_pinyin_cpp`).
    pub char_pos: usize,
    /// Original-input span covering the source text that produced this token.
    pub span: Option<TextSpan>,
}

impl CharToken {
    #[inline]
    pub fn is_locked_phrase(&self) -> bool {
        matches!(
            self.source,
            ResolutionSource::LexiconPhrase | ResolutionSource::FixedSpan
        )
    }
}

#[derive(Debug, Clone)]
pub struct WordUnit {
    pub surface: String,
    pub pos: String,
    pub tokens: Vec<CharToken>,
    pub is_pre_phonemized: bool,
}

#[derive(Debug, Clone)]
pub enum ClauseItem {
    Word(WordUnit),
    Punct(PunctKind, TextSpan),
}

fn default_syllable(ch: char, lexicon: &Lexicon) -> Option<ParsedSyllable> {
    lexicon.lookup_char(ch).map(|e| e.to_parsed())
}

fn is_hanzi_char(ch: char) -> bool {
    let cp = ch as u32;
    (0x4E00..=0x9FFF).contains(&cp)
        || (0x3400..=0x4DBF).contains(&cp)
        || (0x20000..=0x2FA1F).contains(&cp)
        || cp == 0x3007
}

fn make_erhua_syllable() -> ParsedSyllable {
    ParsedSyllable {
        initial: None,
        final_id: SYM_ER,
        tone: 5,
        base_pinyin: "er".to_string(),
    }
}

/// Apply phrase lexicon overrides + POS-aware disambiguation + curated erhua to a `Vec<WordUnit>`
/// produced from a single contiguous text run.
fn resolve_hanzi_words(words: &mut [WordUnit], lexicon: &Lexicon) {
    let num_words = words.len();
    if num_words == 0 {
        return;
    }

    // 1. Cross-word phrase matching strictly on jieba word boundaries (combining 2..=4 adjacent words, max 8 chars).
    // This recovers multi-word phrases that jieba splits (e.g. `一行|人`, `一行|字`, `数|不清`, `丢三|落四`, `一点|儿`).
    let mut wi = 0usize;
    while wi < num_words {
        let mut matched_span = 0usize;
        let max_k = 4.min(num_words - wi);
        for k in (2..=max_k).rev() {
            let total_chars: usize = words[wi..wi + k].iter().map(|w| w.tokens.len()).sum();
            if total_chars > 8 || total_chars < 2 {
                continue;
            }
            if words[wi..wi + k]
                .iter()
                .any(|w| w.is_pre_phonemized || w.tokens.is_empty())
            {
                continue;
            }
            let combined: String = words[wi..wi + k]
                .iter()
                .map(|w| w.surface.as_str())
                .collect();
            if let Some(entries) = lexicon.lookup_phrase(&combined) {
                if entries.len() == total_chars {
                    let mut ei = 0usize;
                    for w in &mut words[wi..wi + k] {
                        for tok in &mut w.tokens {
                            let parsed = entries[ei].to_parsed();
                            tok.lexical_tone = parsed.tone;
                            tok.syl = parsed;
                            tok.source = ResolutionSource::LexiconPhrase;
                            ei += 1;
                        }
                    }
                    matched_span = k;
                    break;
                }
            }
        }
        if matched_span > 0 {
            wi += matched_span;
        } else {
            wi += 1;
        }
    }

    // 2. Intra-word exact phrase match and sub-phrase longest match for multi-char words
    for w in words.iter_mut() {
        if w.is_pre_phonemized || w.tokens.len() < 2 {
            continue;
        }
        if w.tokens.iter().all(|t| t.is_locked_phrase()) {
            continue;
        }
        if let Some(entries) = lexicon.lookup_phrase(&w.surface) {
            if entries.len() == w.tokens.len() {
                for (tok, entry) in w.tokens.iter_mut().zip(entries.into_iter()) {
                    let parsed = entry.to_parsed();
                    tok.lexical_tone = parsed.tone;
                    tok.syl = parsed;
                    tok.source = ResolutionSource::LexiconPhrase;
                }
                continue;
            }
        }
        // Longest sub-phrase match inside words of length >= 3 (e.g. `地藏寺`, `银行卡`)
        let tlen = w.tokens.len();
        if tlen >= 3 {
            let chars: Vec<char> = w.tokens.iter().map(|t| t.ch).collect();
            let mut ci = 0usize;
            while ci < tlen {
                if w.tokens[ci].is_locked_phrase() {
                    ci += 1;
                    continue;
                }
                let max_sub = (tlen - ci).min(lexicon.max_phrase_chars).min(6);
                let mut found = 0usize;
                for sub_len in (2..=max_sub).rev() {
                    if sub_len == tlen {
                        continue;
                    }
                    if w.tokens[ci..ci + sub_len].iter().any(|t| t.is_locked_phrase()) {
                        continue;
                    }
                    let sub: String = chars[ci..ci + sub_len].iter().collect();
                    if let Some(entries) = lexicon.lookup_phrase(&sub) {
                        if entries.len() == sub_len {
                            for k in 0..sub_len {
                                let parsed = entries[k].to_parsed();
                                w.tokens[ci + k].lexical_tone = parsed.tone;
                                w.tokens[ci + k].syl = parsed;
                                w.tokens[ci + k].source = ResolutionSource::LexiconPhrase;
                            }
                            found = sub_len;
                            break;
                        }
                    }
                }
                ci += if found > 0 { found } else { 1 };
            }
        }
    }

    // 3. General Mandarin POS-aware polyphone & particle disambiguation
    //    (only touches tokens NOT locked by a lexical phrase match).
    apply_pos_polyphone_rules(words);

    // `A一A` verb reduplication consistency (`数一数`, `量一量`, `切一切`),
    // guarded against locked phrases (`数量一量`) and `一X一X` repetition (`那一个一个`).
    {
        let mut flat_pos: Vec<(usize, usize, char)> = Vec::new();
        for (wi, w) in words.iter().enumerate() {
            if w.is_pre_phonemized {
                continue;
            }
            for (ti, tok) in w.tokens.iter().enumerate() {
                flat_pos.push((wi, ti, tok.ch));
            }
        }
        for k in 1..flat_pos.len().saturating_sub(1) {
            if flat_pos[k].2 == '一' && flat_pos[k - 1].2 == flat_pos[k + 1].2 {
                if k >= 2 && flat_pos[k - 2].2 == '一' {
                    continue;
                }
                let (w0, t0, ch) = flat_pos[k - 1];
                let (w1, t1, _) = flat_pos[k];
                let (w2, t2, _) = flat_pos[k + 1];
                // Reject cross-word coincidences where either `A` is part of a larger word (e.g. `数量 | 一 | 量`).
                if t0 != 0 || t2 + 1 != words[w2].tokens.len() {
                    continue;
                }
                let l0 = words[w0].tokens[t0].is_locked_phrase();
                let l1 = words[w1].tokens[t1].is_locked_phrase();
                let l2 = words[w2].tokens[t2].is_locked_phrase();
                // Skip if either `A` is locked to an external adjacent phrase rather than `A一`/`一A`/`A一A`.
                if (l0 || l2) && !l1 {
                    continue;
                }
                let verb_override = match ch {
                    '数' => Some("shu3"),
                    '量' => Some("liang2"),
                    '切' => Some("qie1"),
                    '划' => Some("hua2"),
                    '弹' => Some("tan2"),
                    '背' => Some("bei1"),
                    '盛' => Some("cheng2"),
                    '调' => Some("tiao2"),
                    _ => None,
                };
                if let Some(py) = verb_override {
                    set_pinyin(&mut words[w0].tokens[t0], py);
                    set_pinyin(&mut words[w2].tokens[t2], py);
                } else if !(l0 && l2) {
                    let syl0 = words[w0].tokens[t0].syl.clone();
                    let lex0 = words[w0].tokens[t0].lexical_tone;
                    words[w2].tokens[t2].syl = syl0;
                    words[w2].tokens[t2].lexical_tone = lex0;
                    words[w2].tokens[t2].source = ResolutionSource::ContextRule;
                }
            }
        }
    }

    // 4. Curated lexical erhua detection across the flattened char sequence of this run.
    let mut flat_chars: Vec<char> = Vec::new();
    let mut flat_map: Vec<(usize, usize)> = Vec::new();
    for (w_idx, w) in words.iter().enumerate() {
        if w.is_pre_phonemized {
            continue;
        }
        for (t_idx, tok) in w.tokens.iter().enumerate() {
            flat_chars.push(tok.ch);
            flat_map.push((w_idx, t_idx));
        }
    }
    for (fi, &ch) in flat_chars.iter().enumerate() {
        if ch == '儿' && erhua::is_erhua_at(&flat_chars, fi) {
            let (w_idx, t_idx) = flat_map[fi];
            let tok = &mut words[w_idx].tokens[t_idx];
            tok.is_erhua = true;
            tok.syl = make_erhua_syllable();
            tok.lexical_tone = 5;
            tok.source = ResolutionSource::ContextRule;
        }
    }
}

fn set_pinyin(tok: &mut CharToken, py: &str) {
    if let Some(parsed) = parse_pinyin(py) {
        tok.lexical_tone = parsed.tone;
        tok.syl = parsed;
        tok.source = ResolutionSource::ContextRule;
    }
}

fn is_numeral_or_det(surface: &str, pos: &str) -> bool {
    if matches!(pos, "m" | "mq") {
        return true;
    }
    matches!(
        surface,
        "一" | "二"
            | "两"
            | "三"
            | "四"
            | "五"
            | "六"
            | "七"
            | "八"
            | "九"
            | "十"
            | "几"
            | "这"
            | "那"
            | "每"
            | "半"
            | "多"
            | "数"
            | "多少"
            | "百"
            | "千"
            | "万"
    )
}

fn is_line_row_noun(surface: &str) -> bool {
    let first = surface.chars().next().unwrap_or('\0');
    matches!(
        first,
        '字' | '诗' | '词' | '句' | '文' | '书' | '泪' | '树' | '柳' | '雁' | '白' | '代' | '数' | '表' | '列' | '话' | '小' | '大' | '红' | '黑' | '墨'
    ) || matches!(surface, "代码" | "文字" | "数据" | "数字" | "表格" | "列表" | "眼泪" | "热泪" | "白鹭" | "大雁" | "杨柳")
}

fn is_bei_carry_next(next_surface: &str) -> bool {
    matches!(
        next_surface,
        "着" | "起" | "起来" | "上" | "下" | "下来" | "回" | "回来" | "回去" | "走" | "进"
            | "出" | "过" | "过去" | "过来" | "动" | "不动" | "得动" | "包" | "书包" | "水杯"
            | "水壶" | "背包" | "行李" | "行囊" | "包袱" | "东西" | "孩子" | "娃" | "小孩"
            | "宝宝" | "老人" | "锅" | "黑锅" | "枪" | "剑" | "琴" | "柴" | "筐" | "篓"
            | "袋" | "箱" | "债" | "重担"
    ) || next_surface.ends_with('包')
        || next_surface.ends_with('杯')
        || next_surface.ends_with('壶')
        || next_surface.ends_with('筐')
        || next_surface.ends_with('篓')
        || next_surface.ends_with('箱')
        || next_surface.ends_with('袋')
}

/// Pure Mandarin grammar / POS disambiguation rules for common polyphones and structural particles.
fn apply_pos_polyphone_rules(words: &mut [WordUnit]) {
    let n = words.len();
    let meta: Vec<(String, String)> = words
        .iter()
        .map(|w| (w.surface.clone(), w.pos.clone()))
        .collect();

    for i in 0..n {
        if words[i].is_pre_phonemized || words[i].tokens.is_empty() {
            continue;
        }
        let pos = meta[i].1.as_str();
        let prev_surface = if i > 0 { meta[i - 1].0.as_str() } else { "" };
        let prev_pos = if i > 0 { meta[i - 1].1.as_str() } else { "" };
        let next_surface = if i + 1 < n { meta[i + 1].0.as_str() } else { "" };
        let next_pos = if i + 1 < n { meta[i + 1].1.as_str() } else { "" };

        if words[i].tokens.len() == 1 {
            let tok = &mut words[i].tokens[0];
            if tok.is_locked_phrase() {
                continue;
            }
            match tok.ch {
                '地' => {
                    if pos == "uv"
                        || (matches!(prev_pos, "a" | "ad" | "d" | "z" | "i" | "b")
                            && matches!(next_pos, "v" | "vn" | "vg" | "a" | "d" | "p"))
                    {
                        set_pinyin(tok, "de5");
                    }
                }
                '得' => {
                    let is_modal_context = (i == 0
                        || matches!(
                            prev_pos,
                            "r" | "n" | "nr" | "ns" | "nt" | "nz" | "t" | "d" | "c"
                        ))
                        && matches!(
                            next_surface,
                            "赶紧"
                                | "马上"
                                | "立刻"
                                | "先"
                                | "快"
                                | "快点"
                                | "重新"
                                | "好好"
                                | "多"
                                | "早点"
                                | "抓紧"
                                | "亲自"
                                | "自己"
                                | "去"
                                | "来"
                                | "等"
                                | "看"
                                | "看看"
                                | "想"
                                | "想想"
                                | "说"
                                | "做"
                                | "走"
                                | "跑"
                                | "买"
                                | "学"
                                | "写"
                                | "找"
                                | "问"
                                | "用"
                                | "吃"
                                | "喝"
                                | "睡"
                                | "穿"
                                | "带"
                                | "算"
                                | "花"
                                | "要"
                                | "把"
                                | "给"
                                | "让"
                                | "靠"
                        ) || next_surface.starts_with("好好")
                            || next_surface.starts_with("赶紧")
                            || next_surface.starts_with("马上")
                            || next_surface.starts_with("快点")
                            || next_surface.starts_with("早点");
                    if is_modal_context {
                        set_pinyin(tok, "dei3");
                    } else if next_surface == "了" {
                        // `V + 得 + 了` potential complement (`跑得了`, `吃得了`, `忘得了`) keeps `de5`;
                        // otherwise `得了` (`得了脑瘤`, `得了冠军`, `得了感冒`) is verb `de2` + `le5`.
                        let is_v_de_liao = matches!(prev_pos, "v" | "vn" | "vg" | "a")
                            && !matches!(
                                prev_surface,
                                "是" | "有" | "会" | "能" | "要" | "可以" | "可能" | "应该" | "必须"
                            );
                        if is_v_de_liao {
                            set_pinyin(tok, "de5");
                        }
                    } else if pos == "ud"
                        || (matches!(prev_pos, "v" | "vn" | "vg" | "a" | "d")
                            && matches!(next_pos, "a" | "ad" | "d" | "v" | "z" | "r" | "m" | "b")
                            && !matches!(next_surface, "到" | "失" | "分" | "奖" | "主" | "力" | "意" | "体" | "当" | "罪" | "益" | "胜" | "手" | "名" | "利"))
                    {
                        set_pinyin(tok, "de5");
                    }
                }
                '过' => {
                    if matches!(pos, "ug" | "u" | "ul")
                        || (matches!(prev_pos, "v" | "vn" | "vg" | "a")
                            && !matches!(next_surface, "去" | "来" | "年" | "程" | "度" | "分" | "头" | "关" | "节" | "渡" | "滤"))
                    {
                        set_pinyin(tok, "guo5");
                    }
                }
                '行' => {
                    if next_surface == "人" || next_surface.starts_with('人') {
                        set_pinyin(tok, "xing2");
                    } else if pos == "q"
                        || (is_numeral_or_det(prev_surface, prev_pos) && is_line_row_noun(next_surface))
                    {
                        set_pinyin(tok, "hang2");
                    }
                }
                '长' => {
                    if matches!(pos, "a" | "ad" | "an" | "d") {
                        set_pinyin(tok, "chang2");
                    } else if matches!(pos, "v" | "n" | "nr") {
                        set_pinyin(tok, "zhang3");
                    }
                }
                '重' => {
                    if pos == "d" {
                        set_pinyin(tok, "chong2");
                    }
                }
                '还' => {
                    if pos == "v" {
                        set_pinyin(tok, "huan2");
                    }
                }
                '为' => {
                    let is_cheng_x_wei = !matches!(next_surface, "了" | "什么" | "何" | "啥")
                        && (i.saturating_sub(5)..i).any(|k| {
                            let s = meta[k].0.as_str();
                            matches!(s, "称" | "称呼" | "视" | "奉" | "尊" | "誉" | "封" | "以")
                                || s.ends_with('称')
                        });
                    if next_surface == "之" || is_cheng_x_wei || matches!(pos, "v" | "vn") {
                        set_pinyin(tok, "wei2");
                    } else if pos == "p" {
                        set_pinyin(tok, "wei4");
                    }
                }
                '只' => {
                    if pos == "q" || is_numeral_or_det(prev_surface, prev_pos) {
                        set_pinyin(tok, "zhi1");
                    }
                }
                '种' => {
                    if pos == "v" {
                        set_pinyin(tok, "zhong4");
                    }
                }
                '数' => {
                    if pos == "v" {
                        set_pinyin(tok, "shu3");
                    }
                }
                '教' => {
                    if pos == "v" {
                        set_pinyin(tok, "jiao1");
                    }
                }
                '处' => {
                    if pos == "v" {
                        set_pinyin(tok, "chu3");
                    }
                }
                '中' => {
                    if pos == "v" {
                        set_pinyin(tok, "zhong4");
                    }
                }
                '似' => {
                    if next_surface != "的" {
                        set_pinyin(tok, "si4");
                    }
                }
                '干' => {
                    if pos == "a" {
                        set_pinyin(tok, "gan1");
                    }
                }
                '弹' => {
                    if pos == "v" {
                        set_pinyin(tok, "tan2");
                    }
                }
                '量' => {
                    if pos == "v" {
                        set_pinyin(tok, "liang2");
                    }
                }
                '切' => {
                    if pos == "v" {
                        set_pinyin(tok, "qie1");
                    }
                }
                '乐' => {
                    if matches!(next_surface, "器" | "队" | "团" | "曲" | "谱" | "章" | "声" | "手" | "师") {
                        set_pinyin(tok, "yue4");
                    }
                }
                '发' => {
                    if matches!(prev_surface, "头" | "白" | "黑" | "长" | "短" | "卷" | "秀" | "金" | "理" | "剪" | "染" | "烫") {
                        set_pinyin(tok, "fa4");
                    }
                }
                '都' => {
                    if matches!(pos, "n" | "ns") && matches!(prev_surface, "首" | "古" | "国" | "建" | "迁" | "定" | "帝" | "京" | "大") {
                        set_pinyin(tok, "du1");
                    }
                }
                '间' => {
                    if pos == "q" || pos == "f" {
                        set_pinyin(tok, "jian1");
                    }
                }
                '空' => {
                    if matches!(prev_surface, "有" | "没" | "抽" | "腾" | "留")
                        && matches!(next_surface, "" | "儿" | "去" | "来" | "吗" | "呢" | "了")
                    {
                        set_pinyin(tok, "kong4");
                    }
                }
                '背' => {
                    if is_bei_carry_next(next_surface)
                        && !matches!(prev_surface, "后" | "手" | "脚" | "脊" | "违")
                    {
                        set_pinyin(tok, "bei1");
                    }
                }
                '觉' => {
                    if prev_surface == "睡" {
                        set_pinyin(tok, "jiao4");
                    }
                }
                '差' => {
                    if pos == "a" || matches!(next_surface, "不多" | "一点" | "一点儿" | "点" | "点儿" | "远") {
                        set_pinyin(tok, "cha4");
                    }
                }
                '好' => {
                    if matches!(pos, "a" | "d") {
                        set_pinyin(tok, "hao3");
                    }
                }
                '看' => {
                    if pos == "v" {
                        set_pinyin(tok, "kan4");
                    }
                }
                '朝' => {
                    if matches!(pos, "p" | "v") {
                        set_pinyin(tok, "chao2");
                    }
                }
                '将' => {
                    if matches!(pos, "d" | "p") {
                        set_pinyin(tok, "jiang1");
                    }
                }
                '当' => {
                    if matches!(pos, "p" | "t") {
                        set_pinyin(tok, "dang1");
                    }
                }
                '应' => {
                    if pos == "v" && matches!(next_surface, "该" | "当" | "运") {
                        set_pinyin(tok, "ying1");
                    }
                }
                '系' => {
                    if matches!(next_surface, "鞋带" | "领带" | "扣子" | "安全带" | "上" | "好" | "紧") {
                        set_pinyin(tok, "ji4");
                    }
                }
                '载' => {
                    if is_numeral_or_det(prev_surface, prev_pos) && prev_surface != "一" {
                        set_pinyin(tok, "zai3");
                    }
                }
                '正' => {
                    if next_surface == "月" {
                        set_pinyin(tok, "zheng1");
                    }
                }
                '盛' => {
                    if pos == "v" && matches!(next_surface, "饭" | "汤" | "水" | "满" | "一碗" | "出来") {
                        set_pinyin(tok, "cheng2");
                    }
                }
                '结' => {
                    if pos == "v" && matches!(next_surface, "果子" | "穗" | "籽" | "瓜") {
                        set_pinyin(tok, "jie1");
                    }
                }
                '调' => {
                    if pos == "v" && matches!(next_surface, "味" | "料" | "色" | "匀" | "好" | "高" | "低" | "大" | "小") {
                        set_pinyin(tok, "tiao2");
                    }
                }
                '少' => {
                    if matches!(pos, "a" | "d") {
                        set_pinyin(tok, "shao3");
                    }
                }
                '划' => {
                    if pos == "v" && matches!(next_surface, "船" | "水" | "桨" | "破" | "伤" | "开" | "过") {
                        set_pinyin(tok, "hua2");
                    }
                }
                '吗' | '呢' | '吧' | '啊' | '啦' | '嘛' | '呀' => {
                    if pos == "y" || i + 1 == n {
                        tok.syl.tone = 5;
                        tok.lexical_tone = 5;
                        tok.source = ResolutionSource::ContextRule;
                    }
                }
                '曾' => {
                    if pos == "nr" {
                        set_pinyin(tok, "zeng1");
                    } else if pos == "d" || matches!(next_pos, "v" | "p" | "d" | "vn") {
                        set_pinyin(tok, "ceng2");
                    }
                }
                '卷' => {
                    if pos == "q"
                        || pos == "n"
                        || is_numeral_or_det(prev_surface, prev_pos)
                        || is_numeral_or_det(next_surface, next_pos)
                    {
                        set_pinyin(tok, "juan4");
                    }
                }
                // Mandarin surname (百家姓) readings when tagged as person name (`nr`).
                '单' if pos == "nr" => set_pinyin(tok, "shan4"),
                '解' if pos == "nr" => set_pinyin(tok, "xie4"),
                '仇' if pos == "nr" => set_pinyin(tok, "qiu2"),
                '查' if pos == "nr" => set_pinyin(tok, "zha1"),
                '区' if pos == "nr" => set_pinyin(tok, "ou1"),
                '朴' if pos == "nr" => set_pinyin(tok, "piao2"),
                '任' if pos == "nr" => set_pinyin(tok, "ren2"),
                '盖' if pos == "nr" => set_pinyin(tok, "ge3"),
                '纪' if pos == "nr" => set_pinyin(tok, "ji3"),
                '宁' if pos == "nr" => set_pinyin(tok, "ning4"),
                '缪' if pos == "nr" => set_pinyin(tok, "miao4"),
                '肖' if pos == "nr" => set_pinyin(tok, "xiao1"),
                '翟' if pos == "nr" => set_pinyin(tok, "zhai2"),
                '覃' if pos == "nr" => set_pinyin(tok, "qin2"),
                '隗' if pos == "nr" => set_pinyin(tok, "wei3"),
                _ => {}
            }
        } else {
            // Multi-char person-name (`nr`) initial surname reading (百家姓) when unlocked
            if pos == "nr" && !words[i].tokens[0].is_locked_phrase() {
                let first_tok = &mut words[i].tokens[0];
                match first_tok.ch {
                    '曾' => set_pinyin(first_tok, "zeng1"),
                    '单' => set_pinyin(first_tok, "shan4"),
                    '解' => set_pinyin(first_tok, "xie4"),
                    '仇' => set_pinyin(first_tok, "qiu2"),
                    '查' => set_pinyin(first_tok, "zha1"),
                    '区' => set_pinyin(first_tok, "ou1"),
                    '朴' => set_pinyin(first_tok, "piao2"),
                    '任' => set_pinyin(first_tok, "ren2"),
                    '盖' => set_pinyin(first_tok, "ge3"),
                    '纪' => set_pinyin(first_tok, "ji3"),
                    '宁' => set_pinyin(first_tok, "ning4"),
                    '缪' => set_pinyin(first_tok, "miao4"),
                    '肖' => set_pinyin(first_tok, "xiao1"),
                    '翟' => set_pinyin(first_tok, "zhai2"),
                    '覃' => set_pinyin(first_tok, "qin2"),
                    '隗' => set_pinyin(first_tok, "wei3"),
                    _ => {}
                }
            }
            // Multi-char words NOT fully covered by phrase lexicon: handle common suffix/prefix patterns
            // e.g. `一行` followed by `人` vs `字` when jieba glued `一行` together
            if words[i].surface == "一行" {
                if next_surface.starts_with('人') {
                    set_pinyin(&mut words[i].tokens[1], "xing2");
                } else if is_line_row_noun(next_surface) {
                    set_pinyin(&mut words[i].tokens[1], "hang2");
                }
            }
            if words[i].surface == "背上" && !words[i].tokens[0].is_locked_phrase() {
                let locative_prev = matches!(
                    prev_surface,
                    "在" | "从" | "往" | "向" | "趴" | "骑" | "躺" | "靠" | "后" | "手" | "脚"
                        | "脊" | "马" | "牛" | "椅" | "刀" | "鱼" | "龟" | "山" | "屋" | "的"
                );
                let takes_obj = next_surface == "了"
                    || matches!(next_pos, "n" | "nr" | "nz" | "m" | "mq" | "q" | "r");
                if !locative_prev && takes_obj {
                    set_pinyin(&mut words[i].tokens[0], "bei1");
                }
            }
            if words[i].surface == "还给" && i + 2 < n {
                let has_return_cue = matches!(
                    prev_surface,
                    "把" | "要" | "没" | "没有" | "别" | "得" | "记得" | "应该" | "必须" | "准备" | "打算"
                ) || (i.saturating_sub(4)..i).any(|k| meta[k].0 == "把");
                let next_is_recipient =
                    matches!(next_pos, "n" | "nr" | "ns" | "nt" | "nz" | "r" | "ng");
                let has_following_verb = (i + 2..n.min(i + 6))
                    .any(|k| matches!(meta[k].1.as_str(), "v" | "vn" | "vd" | "vg"));
                if !has_return_cue && next_is_recipient && has_following_verb {
                    set_pinyin(&mut words[i].tokens[0], "hai2");
                }
            }
            // Check unlocked `地`/`得`/`过`/`了`/`着` at end of a multi-char non-locked word
            // (e.g. `去过`, `看过`, `吃过`, `慢慢地` when jieba glues them into one word!)
            let wlen = words[i].tokens.len();
            let last_tok = &words[i].tokens[wlen - 1];
            if !last_tok.is_locked_phrase() {
                match last_tok.ch {
                    '地' => {
                        // Reduplicated AA地 / AABB地 adverbial (e.g., `慢慢地`, `悄悄地`, `高高兴兴地`)
                        let chars: Vec<char> = words[i].tokens.iter().map(|t| t.ch).collect();
                        let is_redup = (wlen == 3 && chars[0] == chars[1])
                            || (wlen == 5 && chars[0] == chars[1] && chars[2] == chars[3]);
                        if is_redup || matches!(pos, "d" | "ad" | "z" | "uv") {
                            set_pinyin(&mut words[i].tokens[wlen - 1], "de5");
                        }
                    }
                    '过' => {
                        // Verb + aspectual `过` glued by jieba (e.g. `去过`, `看过`, `吃过`, `说过`, `来过`, `见过`, `走过`, `做过`, `听过`, `学过`)
                        // Exclude lexical compounds (`经过`, `超过`, `通过`, `不过`, `错过`, `度过`, `渡过`, `难过`, `好过`, `罪过`, `改过`, `功过`, `有过`, `略过`, `跳过`, `闪过`, `掠过`, `绕过`, `穿过`, `越过`, `跨过`, `迈过`, `漫过`, `胜过`, `莫过`, `再过`, `刚过`, `年过`)
                        let first_ch = words[i].tokens[0].ch;
                        if wlen == 2
                            && matches!(pos, "v" | "d")
                            && matches!(
                                first_ch,
                                '去' | '来' | '看' | '听' | '说' | '吃' | '喝' | '做' | '见' | '学' | '写' | '读' | '玩' | '住' | '用' | '买' | '卖' | '问' | '讲' | '唱' | '跳' | '画' | '洗' | '穿' | '戴' | '坐' | '站' | '睡' | '哭' | '笑' | '爱' | '恨' | '想' | '找' | '拿' | '送' | '借' | '帮' | '教' | '练' | '考' | '试' | '打' | '踢' | '游' | '跑' | '飞' | '开' | '关' | '修' | '种' | '养' | '拍' | '录' | '演'
                            )
                        {
                            set_pinyin(&mut words[i].tokens[wlen - 1], "guo5");
                        }
                    }
                    '卷' => {
                        // Ordinal/numeral volume suffix glued by jieba (e.g. `第一卷`, `第四卷`, `上卷`, `下卷`, `全卷`)
                        let prev_ch = words[i].tokens[wlen - 2].ch;
                        if matches!(
                            prev_ch,
                            '一' | '二' | '三' | '四' | '五' | '六' | '七' | '八' | '九' | '十' | '上' | '中' | '下' | '全' | '首' | '末' | '前' | '后' | '本' | '该' | '此' | '每' | '各' | '多' | '数'
                        ) {
                            set_pinyin(&mut words[i].tokens[wlen - 1], "juan4");
                        }
                    }
                    '只' => {
                        // Classifier `只` glued to a numeral/determiner by jieba (`六只`, `三只`, `两只`, `十只`, `每只`, `这只`, `多少只`)
                        let prev_ch = words[i].tokens[wlen - 2].ch;
                        if matches!(pos, "m" | "mq" | "q")
                            || matches!(
                                prev_ch,
                                '一' | '二' | '两' | '三' | '四' | '五' | '六' | '七' | '八' | '九'
                                    | '十' | '百' | '千' | '万' | '亿' | '几' | '多' | '每' | '这'
                                    | '那' | '半' | '数' | '单' | '双' | '另' | '某' | '哪' | '各'
                                    | '整' | '满'
                            )
                            || words[i].surface.ends_with("多少只")
                        {
                            set_pinyin(&mut words[i].tokens[wlen - 1], "zhi1");
                        }
                    }
                    '背' => {
                        // Carry verb `背` glued to the preceding subject by jieba HMM (e.g. `小明背 | 书包`)
                        let prev_ch = words[i].tokens[wlen - 2].ch;
                        if is_bei_carry_next(next_surface)
                            && !matches!(
                                prev_ch,
                                '后' | '手' | '脚' | '脊' | '违' | '驼' | '椅' | '刀' | '马' | '牛'
                                    | '山' | '屋'
                            )
                        {
                            set_pinyin(&mut words[i].tokens[wlen - 1], "bei1");
                        }
                    }
                    _ => {}
                }
            }
            // Also check `卷` followed by numeral inside a multi-char word (e.g. `卷一`, `卷四`)
            if words[i].tokens[0].ch == '卷' && !words[i].tokens[0].is_locked_phrase() {
                let next_ch = words[i].tokens[1].ch;
                if matches!(
                    next_ch,
                    '一' | '二' | '三' | '四' | '五' | '六' | '七' | '八' | '九' | '十' | '上' | '中' | '下' | '首' | '末'
                ) {
                    set_pinyin(&mut words[i].tokens[0], "juan4");
                }
            }
            // Classifier `只` glued to following noun after a numeral/quantifier (e.g. `多少 | 只羊`)
            if words[i].tokens[0].ch == '只'
                && !words[i].tokens[0].is_locked_phrase()
                && !matches!(pos, "c" | "d" | "v" | "p" | "r")
                && is_numeral_or_det(prev_surface, prev_pos)
            {
                set_pinyin(&mut words[i].tokens[0], "zhi1");
            }
            // Non-final `啦` in reduplication/compounds (e.g. `啦啦操`, `啦啦队`) is full `la1`, not modal `la5`
            for k in 0..wlen {
                if words[i].tokens[k].ch == '啦'
                    && !words[i].tokens[k].is_locked_phrase()
                    && (k + 1 < wlen || (k > 0 && words[i].tokens[k - 1].ch == '啦'))
                {
                    set_pinyin(&mut words[i].tokens[k], "la1");
                }
            }
            // Also check 3-char `V得C` where `得` is middle char (e.g., `跑得快`, `写得好`, `看得见`)
            if words[i].surface == "不得了" && !words[i].tokens[2].is_locked_phrase() {
                set_pinyin(&mut words[i].tokens[2], "liao3");
            } else if wlen == 3
                && words[i].tokens[1].ch == '得'
                && !words[i].tokens[1].is_locked_phrase()
                && !matches!(
                    words[i].surface.as_str(),
                    "舍不得" | "巴不得" | "怪不得" | "了不得" | "恨不得" | "不得不" | "不得了"
                )
            {
                set_pinyin(&mut words[i].tokens[1], "de5");
            }
        }
    }
}

/// Convert normalized `NormSpan`s into `Vec<ClauseItem>` ready for clause-scoped sandhi.
pub fn g2p_spans(spans: &[NormSpan], jieba: &Jieba, lexicon: &Lexicon) -> Vec<ClauseItem> {
    let mut items: Vec<ClauseItem> = Vec::new();
    let mut char_cursor = 0usize;

    for span in spans {
        match span {
            NormSpan::Punct { kind, span } => {
                items.push(ClauseItem::Punct(*kind, *span));
            }
            NormSpan::PrePhonemized {
                surface,
                syllables,
                span,
            } => {
                let tokens: Vec<CharToken> = syllables
                    .iter()
                    .map(|syl| CharToken {
                        ch: '\0',
                        syl: syl.clone(),
                        lexical_tone: syl.tone,
                        no_sandhi: true,
                        is_erhua: false,
                        source: ResolutionSource::FixedSpan,
                        char_pos: char_cursor,
                        span: Some(*span),
                    })
                    .collect();
                char_cursor += surface.chars().count();
                items.push(ClauseItem::Word(WordUnit {
                    surface: surface.clone(),
                    pos: "eng".to_string(),
                    tokens,
                    is_pre_phonemized: true,
                }));
            }
            NormSpan::FixedHanzi {
                text,
                no_sandhi,
                yao_for_one,
                span,
            } => {
                let mut tokens = Vec::new();
                let mut surface = String::with_capacity(text.len());
                for ch in text.chars() {
                    let syl = if *yao_for_one && ch == '一' {
                        parse_pinyin("yao1").unwrap()
                    } else if let Some(s) = default_syllable(ch, lexicon) {
                        s
                    } else {
                        char_cursor += 1;
                        continue;
                    };
                    surface.push(ch);
                    tokens.push(CharToken {
                        ch,
                        lexical_tone: syl.tone,
                        syl,
                        no_sandhi: *no_sandhi,
                        is_erhua: false,
                        source: ResolutionSource::FixedSpan,
                        char_pos: char_cursor,
                        span: Some(*span),
                    });
                    char_cursor += 1;
                }
                if !tokens.is_empty() {
                    items.push(ClauseItem::Word(WordUnit {
                        surface,
                        pos: "m".to_string(),
                        tokens,
                        is_pre_phonemized: false,
                    }));
                }
            }
            NormSpan::Text { text, char_spans } => {
                let tags = jieba.tag(text, true);
                let mut words: Vec<WordUnit> = Vec::with_capacity(tags.len());
                let mut local_char_idx = 0usize;
                for t in tags {
                    let mut tokens = Vec::new();
                    let mut surface = String::with_capacity(t.word.len());
                    for ch in t.word.chars() {
                        let tok_span = char_spans.get(local_char_idx).copied();
                        local_char_idx += 1;
                        if let Some(syl) = default_syllable(ch, lexicon) {
                            surface.push(ch);
                            tokens.push(CharToken {
                                ch,
                                lexical_tone: syl.tone,
                                syl,
                                no_sandhi: false,
                                is_erhua: false,
                                source: ResolutionSource::SingleCharFallback,
                                char_pos: char_cursor,
                                span: tok_span,
                            });
                        }
                        char_cursor += 1;
                    }
                    if !tokens.is_empty() {
                        words.push(WordUnit {
                            surface,
                            pos: t.tag.to_string(),
                            tokens,
                            is_pre_phonemized: false,
                        });
                    }
                }
                resolve_hanzi_words(&mut words, lexicon);
                for w in words {
                    items.push(ClauseItem::Word(w));
                }
            }
        }
    }

    items
}

/// Predict the pre-sandhi lexical CPP pinyin for the character at `char_idx` in `clean_sent`.
/// Uses the exact same jieba + lexicon + POS + erhua G2P pipeline while preserving 1:1 char indices.
pub fn predict_char_cpp(
    clean_sent: &str,
    char_idx: usize,
    jieba: &Jieba,
    lexicon: &Lexicon,
) -> String {
    let tags = jieba.tag(clean_sent, true);
    let mut words: Vec<WordUnit> = Vec::new();
    let mut cur_char = 0usize;

    // Split into contiguous Hanzi runs so cross-word phrase lookup never bridges punctuation
    let mut run_words: Vec<WordUnit> = Vec::new();

    for t in tags {
        let w_chars: Vec<char> = t.word.chars().collect();
        let all_hanzi = !w_chars.is_empty() && w_chars.iter().all(|&c| is_hanzi_char(c));
        if all_hanzi {
            let mut tokens = Vec::with_capacity(w_chars.len());
            for &ch in &w_chars {
                let syl = default_syllable(ch, lexicon)
                    .unwrap_or_else(|| parse_pinyin("e5").unwrap());
                tokens.push(CharToken {
                    ch,
                    lexical_tone: syl.tone,
                    syl,
                    no_sandhi: false,
                    is_erhua: false,
                    source: ResolutionSource::SingleCharFallback,
                    char_pos: cur_char,
                    span: None,
                });
                cur_char += 1;
            }
            run_words.push(WordUnit {
                surface: t.word.to_string(),
                pos: t.tag.to_string(),
                tokens,
                is_pre_phonemized: false,
            });
        } else {
            if !run_words.is_empty() {
                resolve_hanzi_words(&mut run_words, lexicon);
                words.append(&mut run_words);
            }
            // Still track any isolated Hanzi mixed into a non-Hanzi token
            for &ch in &w_chars {
                if is_hanzi_char(ch) {
                    if let Some(syl) = default_syllable(ch, lexicon) {
                        words.push(WordUnit {
                            surface: ch.to_string(),
                            pos: t.tag.to_string(),
                            tokens: vec![CharToken {
                                ch,
                                lexical_tone: syl.tone,
                                syl,
                                no_sandhi: false,
                                is_erhua: false,
                                source: ResolutionSource::SingleCharFallback,
                                char_pos: cur_char,
                                span: None,
                            }],
                            is_pre_phonemized: false,
                        });
                    }
                }
                cur_char += 1;
            }
        }
    }
    if !run_words.is_empty() {
        resolve_hanzi_words(&mut run_words, lexicon);
        words.append(&mut run_words);
    }

    for w in &words {
        for tok in &w.tokens {
            if tok.char_pos == char_idx {
                if tok.is_erhua {
                    return "r5".to_string();
                }
                return tok.syl.to_cpp_pinyin();
            }
        }
    }

    if let Some(ch) = clean_sent.chars().nth(char_idx) {
        if let Some(syl) = default_syllable(ch, lexicon) {
            return syl.to_cpp_pinyin();
        }
    }
    String::new()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn dropped_unknown_hanzi_keeps_surface_synced_with_tokens() {
        let mut jieba = Jieba::empty();
        let lexicon = Lexicon::load_embedded();
        // U+2F9F9 is in CJK Compatibility Ideographs Supplement (is_hanzi=true) and absent from lexicon.
        let unmapped = '\u{2F9F9}';
        assert!(lexicon.lookup_char(unmapped).is_none());

        let word = format!("中{unmapped}国");
        jieba.add_word(&word, Some(100), Some("n"));
        let char_spans = vec![
            TextSpan {
                char_start: 0,
                char_end: 1,
                utf16_start: 0,
                utf16_end: 1,
            },
            TextSpan {
                char_start: 1,
                char_end: 2,
                utf16_start: 1,
                utf16_end: 3,
            },
            TextSpan {
                char_start: 2,
                char_end: 3,
                utf16_start: 3,
                utf16_end: 4,
            },
        ];
        let spans = vec![NormSpan::Text {
            text: word,
            char_spans,
        }];
        let items = g2p_spans(&spans, &jieba, &lexicon);
        assert_eq!(items.len(), 1);
        let ClauseItem::Word(w) = &items[0] else {
            panic!("expected Word");
        };
        assert_eq!(w.surface, "中国");
        assert_eq!(w.surface.chars().count(), w.tokens.len());
    }
}
