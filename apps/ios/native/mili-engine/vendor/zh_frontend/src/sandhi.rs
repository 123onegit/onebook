//! Clause-scoped, strictly ordered Mandarin tone sandhi engine:
//! 1. `一` sandhi (with full-context ordinal/weekday/date/digit/compound-numeral exemptions)
//! 2. `不` sandhi (reads post-`一`-sandhi next tone; handles `A不A` and `V不C` neutral tone)
//! 3. AA reduplication neutral tone (with numeral exemption so `三三两两` is preserved)
//! 4. Word-aware 3-3 sandhi (intra-word branching first, then cross-word prosodic feet)

use jieba_rs::Jieba;

use crate::g2p::{ClauseItem, WordUnit};
use crate::lexicon::Lexicon;

#[derive(Clone, Copy)]
struct FlatRef {
    w_idx: usize,
    t_idx: usize,
    ch: char,
    tone: u8,
    lexical_tone: u8,
    no_sandhi: bool,
    is_pre: bool,
}

fn flatten_clause(words: &[WordUnit]) -> Vec<FlatRef> {
    let mut flat = Vec::new();
    for (w_idx, w) in words.iter().enumerate() {
        for (t_idx, tok) in w.tokens.iter().enumerate() {
            flat.push(FlatRef {
                w_idx,
                t_idx,
                ch: tok.ch,
                tone: tok.syl.tone,
                lexical_tone: tok.lexical_tone,
                no_sandhi: tok.no_sandhi,
                is_pre: w.is_pre_phonemized,
            });
        }
    }
    flat
}

fn is_numeral_char(ch: char) -> bool {
    matches!(
        ch,
        '零' | '〇' | '一' | '二' | '两' | '三' | '四' | '五' | '六' | '七' | '八' | '九' | '十' | '百' | '千' | '万' | '亿' | '兆'
    )
}

/// Pass 1: `一` sandhi (FIRST).
fn apply_yi_sandhi(words: &mut [WordUnit]) {
    let flat = flatten_clause(words);
    let n = flat.len();
    let mut updates: Vec<(usize, usize, u8)> = Vec::new();

    for i in 0..n {
        let cur = flat[i];
        if cur.ch != '一' || cur.no_sandhi || cur.is_pre {
            continue;
        }
        if words[cur.w_idx].tokens[cur.t_idx].syl.base_pinyin != "yi" {
            continue;
        }

        let prev1 = if i >= 1 { Some(flat[i - 1].ch) } else { None };
        let prev2 = if i >= 2 { Some(flat[i - 2].ch) } else { None };
        let next1 = if i + 1 < n { Some(flat[i + 1]) } else { None };

        // 1. Compound numeral internal/trailing `一` exemption (`一百一十`, `二十一`, `一百零一`, `一二三`)
        if let Some(p1) = prev1 {
            if matches!(
                p1,
                '零' | '〇' | '十' | '百' | '千' | '万' | '亿' | '二' | '三' | '四' | '五' | '六' | '七' | '八' | '九'
            ) {
                updates.push((cur.w_idx, cur.t_idx, 1));
                continue;
            }
        }
        if next1.is_some_and(|nx| nx.ch == '二') {
            updates.push((cur.w_idx, cur.t_idx, 1));
            continue;
        }

        // 2. Ordinal / weekday / lexical-one / Latin-code exemptions checked by FULL preceding context
        let prev_is_latin_code = i >= 1 && flat[i - 1].is_pre && {
            let surf = words[flat[i - 1].w_idx].surface.as_str();
            (surf.len() == 1 && surf.bytes().all(|b| b.is_ascii_alphabetic()))
                || (surf.len() == 2
                    && surf
                        .bytes()
                        .all(|b| b.is_ascii_uppercase() || b.is_ascii_digit())
                    && surf.bytes().any(|b| b.is_ascii_uppercase()))
        };
        if prev_is_latin_code {
            updates.push((cur.w_idx, cur.t_idx, 1));
            continue;
        }
        let is_percent_zhi = matches!((prev2, prev1), (Some('分'), Some('之')));
        let exempt_prev = matches!(
            prev1,
            Some('第' | '初' | '周' | '唯' | '惟' | '统' | '单' | '专' | '万' | '其' | '纯' | '归')
        ) || (prev1 == Some('之') && !is_percent_zhi)
            || matches!(
                (prev2, prev1),
                (Some('星'), Some('期'))
                    | (Some('礼'), Some('拜'))
                    | (Some('二'), Some('〇'))
                    | (Some('二'), Some('零'))
                    | (Some('一'), Some('九'))
            );
        if exempt_prev {
            updates.push((cur.w_idx, cur.t_idx, 1));
            continue;
        }

        // Calendar / ordinal noun following `一` (`一月`, `一日`, `一号`, `一楼`, `一班`, `一组`, `一级`, `一队`, `一室`, `一排`).
        // `第一章`/`第一卷`/`第一期` are already exempted above by `prev1 == Some('第')`, while bare
        // `一章`/`一卷`/`一期` are quantifiers and undergo standard `一` sandhi.
        if let Some(nx) = next1 {
            if matches!(
                nx.ch,
                '月' | '日' | '号' | '楼' | '班' | '组' | '级' | '队' | '室' | '排'
            ) {
                updates.push((cur.w_idx, cur.t_idx, 1));
                continue;
            }
        }

        // `A一A` verb reduplication (`看一看`, `走一走`, `试一试`) -> tone 5,
        // guarded against `一X一X` repetition (`一天一天`) and cross-word boundaries (`数量 | 一 | 量`).
        if let (Some(p1), Some(nx)) = (prev1, next1) {
            let p1_starts_word = flat[i - 1].t_idx == 0;
            let nx_ends_word = nx.t_idx + 1 == words[nx.w_idx].tokens.len();
            if prev2 != Some('一')
                && p1_starts_word
                && nx_ends_word
                && p1 == nx.ch
                && !is_numeral_char(p1)
                && p1 != '\0'
            {
                updates.push((cur.w_idx, cur.t_idx, 5));
                continue;
            }
        }

        // 4. Clause-final `一` -> tone 1
        let Some(nx) = next1 else {
            updates.push((cur.w_idx, cur.t_idx, 1));
            continue;
        };

        // 5. Standard `一` sandhi: before tone 4 (or neutral-tone char whose lexical tone is 4 like `个/下/块/件/次/阵/会`) -> tone 2; else tone 4
        let next_is_t4 = nx.tone == 4
            || (nx.tone == 5
                && (nx.lexical_tone == 4
                    || matches!(nx.ch, '个' | '下' | '块' | '件' | '次' | '阵' | '会')));
        let new_tone = if next_is_t4 { 2 } else { 4 };
        updates.push((cur.w_idx, cur.t_idx, new_tone));
    }

    for (w_idx, t_idx, new_tone) in updates {
        words[w_idx].tokens[t_idx].syl.tone = new_tone;
    }
}

/// Curated set of common Mandarin `V不C` potential complements where `不` takes neutral tone 5.
fn is_v_bu_c_complement(prev_ch: char, next_ch: char, prev_pos: &str) -> bool {
    const COMMON_VBC: &[(&str,)] = &[
        ("看不见",), ("听不见",), ("找不到",), ("买不到",), ("来不及",), ("对不起",),
        ("受不了",), ("吃不下",), ("拿不动",), ("记不住",), ("睡不着",), ("舍不得",),
        ("说不定",), ("听不懂",), ("看不起",), ("买不起",), ("过不去",), ("分不清",),
        ("想不通",), ("打不开",), ("离不开",), ("赶不上",), ("数不清",), ("吃不完",),
        ("做不到",), ("说不出",), ("走不动",), ("站不住",), ("坐不下",), ("放不下",),
        ("顾不上",), ("靠不住",), ("怪不得",), ("了不起",), ("差不多",), ("忍不住",),
        ("禁不住",), ("算不上",), ("谈不上",), ("用不着",), ("犯不着",), ("划不来",),
        ("合不来",), ("看不清",), ("听不清",), ("想不到",), ("猜不到",), ("办不到",),
        ("达不到",), ("得不到",), ("学不会",), ("忘不了",), ("免不了",), ("少不了",),
        ("跑不了",), ("逃不了",), ("干不了",), ("走不了",), ("起不来",), ("出不来",),
        ("进不去",), ("回不去",), ("过不来",), ("拿不准",), ("说不准",), ("吃不准",),
        ("看不明",), ("吃不饱",), ("睡不醒",), ("叫不醒",), ("停不下",), ("放不开",),
        ("想不开",), ("看不惯",), ("听不惯",), ("吃不惯",), ("住不惯",), ("受不住",),
        ("撑不住",), ("顶不住",), ("挡不住",), ("拦不住",), ("留不住",), ("藏不住",),
        ("抓不住",), ("拉不住",), ("稳不住",), ("保不住",), ("管不住",),
        ("配不上",), ("跟不上",), ("比不上",), ("用不上",), ("派不上",), ("指不上",),
        ("帮不上",), ("吃不消",), ("忙不过",), ("说不过",), ("看不过",), ("信不过",),
        ("想不起",), ("记不起",), ("提不起",), ("抬不起",), ("惹不起",), ("输不起",),
        ("伤不起",), ("等不及",), ("躲不及",), ("避不及",), ("吃不起",), ("住不起",),
    ];
    let mut triple = String::with_capacity(9);
    triple.push(prev_ch);
    triple.push('不');
    triple.push(next_ch);
    if COMMON_VBC.iter().any(|&(s,)| s == triple) {
        return true;
    }
    // Productive rule: verb + `不` + directional/resultative complement (when prev is a verb, not pronoun/adverb)
    matches!(prev_pos, "v" | "vg")
        && !matches!(prev_ch, '是' | '有' | '在' | '会' | '能' | '要' | '想' | '敢' | '愿' | '应' | '该')
        && matches!(
            next_ch,
            '了' | '得' | '起' | '及' | '见' | '到' | '住' | '着' | '下' | '上' | '出' | '进' | '回' | '过' | '来' | '去' | '开' | '动' | '懂' | '清' | '完' | '定' | '通' | '准' | '掉' | '成' | '惯'
        )
}

/// Pass 2: `不` sandhi (reads post-`一`-sandhi next tone).
fn apply_bu_sandhi(words: &mut [WordUnit]) {
    let flat = flatten_clause(words);
    let n = flat.len();
    let mut updates: Vec<(usize, usize, u8)> = Vec::new();

    for i in 0..n {
        let cur = flat[i];
        if cur.ch != '不' || cur.no_sandhi || cur.is_pre {
            continue;
        }
        if words[cur.w_idx].tokens[cur.t_idx].syl.base_pinyin != "bu" {
            continue;
        }

        let prev = if i >= 1 { Some(flat[i - 1]) } else { None };
        let next = if i + 1 < n { Some(flat[i + 1]) } else { None };

        // 1. `A不A` polar question (`是不是`, `好不好`, `行不行`, `去不去`, `能不能`) -> tone 5
        if let (Some(p), Some(nx)) = (prev, next) {
            if p.ch == nx.ch && p.ch != '\0' && !is_numeral_char(p.ch) {
                updates.push((cur.w_idx, cur.t_idx, 5));
                continue;
            }
            // 2. `V不C` potential complement (`看不见`, `来不及`, `对不起`, `受不了`, ...) -> tone 5
            let prev_pos = words[p.w_idx].pos.as_str();
            if is_v_bu_c_complement(p.ch, nx.ch, prev_pos) {
                updates.push((cur.w_idx, cur.t_idx, 5));
                continue;
            }
        }

        // 3. Standard `不` sandhi against POST-`一`-sandhi next tone!
        //    `不一般`: `一` became `yi4`, so `不` becomes `bu2` -> `bu2 yi4 ban1`!
        //    `不一样`: `一` became `yi2`, so `不` stays `bu4` -> `bu4 yi2 yang4`!
        let new_tone = match next {
            Some(nx) if nx.tone == 4 => 2,
            _ => 4,
        };
        updates.push((cur.w_idx, cur.t_idx, new_tone));
    }

    for (w_idx, t_idx, new_tone) in updates {
        words[w_idx].tokens[t_idx].syl.tone = new_tone;
    }
}

/// Prefix modifiers that strongly induce right-branching `(A + (BC)) -> 3+2+3` in 3-char tone-3 compounds
/// (e.g., `纸老虎`, `小雨伞`, `老领导`, `很美好`, `小老虎`, `买雨伞`).
fn is_right_branching_prefix(ch: char) -> bool {
    matches!(
        ch,
        '纸' | '小' | '老' | '冷' | '假' | '女' | '男' | '很' | '也' | '只' | '挺' | '好' | '买' | '打' | '找' | '给' | '请' | '想' | '有' | '每' | '某' | '哪' | '几' | '两' | '半'
    )
}

/// Decide whether a 3-char all-tone-3 word `ABC` is right-branching `(A+(BC))` -> `3+2+3`
/// vs left-branching `((AB)+C)` -> `2+2+3`.
fn is_right_branching_333(chars: &[char], jieba: &Jieba, lexicon: &Lexicon) -> bool {
    debug_assert_eq!(chars.len(), 3);
    let ab: String = chars[0..2].iter().collect();
    let bc: String = chars[1..3].iter().collect();

    let ab_known = jieba.has_word(&ab) || lexicon.has_phrase(&ab);
    let bc_known = jieba.has_word(&bc) || lexicon.has_phrase(&bc);

    // Clear structural disambiguation:
    // `展览馆`: AB=`展览` (known), BC=`览馆` (not known) -> left-branching (false -> 2+2+3)
    // `纸老虎`: AB=`纸老` (not known), BC=`老虎` (known) -> right-branching (true -> 3+2+3)
    // `小雨伞`: AB=`小雨` (known), BC=`雨伞` (known), prefix `小` -> right-branching (true -> 3+2+3)
    // `老领导`: AB=`老领` (not known), BC=`领导` (known) -> right-branching (true -> 3+2+3)
    // `保险柜`: AB=`保险` (known), BC=`险柜` (not known) -> left-branching (false -> 2+2+3)
    // `五百五`: numeral -> left-branching (2+2+3)
    if is_numeral_char(chars[0]) && is_numeral_char(chars[1]) {
        return false;
    }
    if bc_known && !ab_known {
        return true;
    }
    if ab_known && !bc_known {
        return false;
    }
    // Both known or neither known: check prefix modifier (`小雨伞`, `买雨伞`, `很美好`, `小老虎`)
    if bc_known && is_right_branching_prefix(chars[0]) {
        return true;
    }
    false
}

/// Pass 3: Word-aware 3-3 tone sandhi (intra-word first, then cross-word prosodic feet).
fn apply_tone3_sandhi(words: &mut [WordUnit], jieba: &Jieba, lexicon: &Lexicon) {
    let n = words.len();
    let mut handled = vec![false; n];

    // Step 3.0: Metrical foot re-bracketing for stranded `[1] + [2] + [1]` all-tone-3 sequences
    // (e.g. `我 | 买好 | 酒` -> binary prosodic feet `[我买][好酒]` -> `2+3+2+3`).
    let mut idx0 = 0usize;
    while idx0 + 2 < n {
        let is_all3 = |w: &WordUnit, len: usize| {
            !w.is_pre_phonemized
                && w.tokens.len() == len
                && w.tokens.iter().all(|t| !t.no_sandhi && t.syl.tone == 3)
        };
        if !handled[idx0]
            && !handled[idx0 + 1]
            && !handled[idx0 + 2]
            && is_all3(&words[idx0], 1)
            && is_all3(&words[idx0 + 1], 2)
            && is_all3(&words[idx0 + 2], 1)
        {
            words[idx0].tokens[0].syl.tone = 2;
            words[idx0 + 1].tokens[1].syl.tone = 2;
            handled[idx0] = true;
            handled[idx0 + 1] = true;
            handled[idx0 + 2] = true;
            idx0 += 3;
        } else {
            idx0 += 1;
        }
    }

    // Intra-word 3-3 sandhi
    for (wi, w) in words.iter_mut().enumerate() {
        if handled[wi] || w.is_pre_phonemized || w.tokens.len() < 2 {
            continue;
        }
        let m = w.tokens.len();
        if m == 2 {
            if !w.tokens[0].no_sandhi
                && !w.tokens[1].no_sandhi
                && w.tokens[0].syl.tone == 3
                && w.tokens[1].syl.tone == 3
            {
                w.tokens[0].syl.tone = 2;
            }
        } else if m == 3 {
            let all3 = w
                .tokens
                .iter()
                .all(|t| !t.no_sandhi && t.syl.tone == 3);
            if all3 {
                let chars: Vec<char> = w.tokens.iter().map(|t| t.ch).collect();
                if is_right_branching_333(&chars, jieba, lexicon) {
                    w.tokens[1].syl.tone = 2;
                } else {
                    w.tokens[0].syl.tone = 2;
                    w.tokens[1].syl.tone = 2;
                }
            } else {
                for k in 0..2 {
                    if !w.tokens[k].no_sandhi
                        && !w.tokens[k + 1].no_sandhi
                        && w.tokens[k].syl.tone == 3
                        && w.tokens[k + 1].syl.tone == 3
                    {
                        w.tokens[k].syl.tone = 2;
                    }
                }
            }
        } else {
            // Length >= 4 intra-word: resolve each contiguous tone-3 run without leaving adjacent 3s.
            let mut start = 0usize;
            while start < m {
                if w.tokens[start].no_sandhi || w.tokens[start].syl.tone != 3 {
                    start += 1;
                    continue;
                }
                let mut end = start + 1;
                while end < m && !w.tokens[end].no_sandhi && w.tokens[end].syl.tone == 3 {
                    end += 1;
                }
                let run_len = end - start;
                if run_len == 2 {
                    w.tokens[start].syl.tone = 2;
                } else if run_len == 3 {
                    let chars = [
                        w.tokens[start].ch,
                        w.tokens[start + 1].ch,
                        w.tokens[start + 2].ch,
                    ];
                    if is_right_branching_333(&chars, jieba, lexicon) {
                        w.tokens[start + 1].syl.tone = 2;
                    } else {
                        w.tokens[start].syl.tone = 2;
                        w.tokens[start + 1].syl.tone = 2;
                    }
                } else if run_len >= 4 {
                    let mut k = start;
                    while k < end {
                        let rem = end - k;
                        if rem == 3 {
                            w.tokens[k].syl.tone = 2;
                            w.tokens[k + 1].syl.tone = 2;
                            break;
                        } else if rem >= 2 {
                            w.tokens[k].syl.tone = 2;
                            k += 2;
                        } else {
                            break;
                        }
                    }
                }
                start = end;
            }
        }
    }

    // Cross-word 3-3 sandhi: group maximal monosyllabic tone-3 runs into binary prosodic feet.
    let mut i = 0usize;
    while i < n {
        let is_mono3 = |idx: usize| {
            let w = &words[idx];
            !handled[idx]
                && !w.is_pre_phonemized
                && w.tokens.len() == 1
                && !w.tokens[0].no_sandhi
                && w.tokens[0].syl.tone == 3
        };
        if !is_mono3(i) {
            i += 1;
            continue;
        }
        let mut j = i;
        while j < n && is_mono3(j) {
            j += 1;
        }
        let run_len = j - i;
        if run_len == 2 {
            words[i].tokens[0].syl.tone = 2;
        } else if run_len == 3 {
            let chars = [
                words[i].tokens[0].ch,
                words[i + 1].tokens[0].ch,
                words[i + 2].tokens[0].ch,
            ];
            if is_right_branching_333(&chars, jieba, lexicon)
                || matches!(chars[0], '我' | '你' | '也' | '只' | '很' | '总' | '好' | '买')
            {
                words[i + 1].tokens[0].syl.tone = 2;
            } else {
                words[i].tokens[0].syl.tone = 2;
                words[i + 1].tokens[0].syl.tone = 2;
            }
        } else if run_len >= 4 {
            let mut k = i;
            while k < j {
                let rem = j - k;
                if rem == 3 {
                    words[k].tokens[0].syl.tone = 2;
                    words[k + 1].tokens[0].syl.tone = 2;
                    break;
                } else if rem >= 2 {
                    words[k].tokens[0].syl.tone = 2;
                    k += 2;
                } else {
                    break;
                }
            }
        }
        i = j;
    }

    // Resolve remaining adjacent cross-word `...3 | 3...` boundaries (e.g. `展览 | 馆`).
    for idx in 0..n.saturating_sub(1) {
        if words[idx].is_pre_phonemized || words[idx + 1].is_pre_phonemized {
            continue;
        }
        if words[idx].tokens.is_empty() || words[idx + 1].tokens.is_empty() {
            continue;
        }
        let last_a = words[idx].tokens.last().unwrap();
        let first_b = &words[idx + 1].tokens[0];
        if !last_a.no_sandhi && !first_b.no_sandhi && last_a.syl.tone == 3 && first_b.syl.tone == 3
        {
            words[idx].tokens.last_mut().unwrap().syl.tone = 2;
        }
    }
}

/// Pass 3: AA reduplication neutral tone (runs before 3-3 sandhi so `想想`/`走走` yield `3+5`).
fn apply_aa_reduplication(words: &mut [WordUnit]) {
    for w in words.iter_mut() {
        if w.is_pre_phonemized || w.tokens.len() != 2 {
            continue;
        }
        if w.tokens[0].is_locked_phrase() || w.tokens[1].is_locked_phrase() {
            continue;
        }
        if w.tokens[0].no_sandhi || w.tokens[1].no_sandhi {
            continue;
        }
        let c0 = w.tokens[0].ch;
        let c1 = w.tokens[1].ch;
        if c0 == c1 && !is_numeral_char(c0) && matches!(w.pos.as_str(), "v" | "n") {
            w.tokens[1].syl.tone = 5;
        }
    }
}

/// Apply all ordered tone sandhi rules independently to each punctuation-delimited clause.
pub fn apply_clause_sandhi(items: &mut [ClauseItem], jieba: &Jieba, lexicon: &Lexicon) {
    let mut clause_indices: Vec<usize> = Vec::new();
    let len = items.len();

    let flush_clause = |indices: &mut Vec<usize>, items: &mut [ClauseItem]| {
        if indices.is_empty() {
            return;
        }
        let mut clause_words: Vec<WordUnit> = Vec::with_capacity(indices.len());
        for &idx in indices.iter() {
            if let ClauseItem::Word(w) = &mut items[idx] {
                clause_words.push(std::mem::replace(
                    w,
                    WordUnit {
                        surface: String::new(),
                        pos: String::new(),
                        tokens: Vec::new(),
                        is_pre_phonemized: false,
                    },
                ));
            }
        }

        // Strict ordering: 1. 一 -> 2. 不 -> 3. AA reduplication -> 4. Word-aware 3-3
        apply_yi_sandhi(&mut clause_words);
        apply_bu_sandhi(&mut clause_words);
        apply_aa_reduplication(&mut clause_words);
        apply_tone3_sandhi(&mut clause_words, jieba, lexicon);

        for (&idx, w) in indices.iter().zip(clause_words.into_iter()) {
            items[idx] = ClauseItem::Word(w);
        }
        indices.clear();
    };

    for i in 0..len {
        match items[i] {
            ClauseItem::Word(_) => clause_indices.push(i),
            ClauseItem::Punct(_, _) => flush_clause(&mut clause_indices, items),
        }
    }
    flush_clause(&mut clause_indices, items);
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::g2p::{CharToken, ResolutionSource};
    use crate::symbols::parse_pinyin;

    fn make_word(chars_and_py: &[(char, &str)], pos: &str) -> WordUnit {
        let surface: String = chars_and_py.iter().map(|&(c, _)| c).collect();
        let tokens = chars_and_py
            .iter()
            .enumerate()
            .map(|(i, &(ch, py))| {
                let syl = parse_pinyin(py).unwrap();
                CharToken {
                    ch,
                    lexical_tone: syl.tone,
                    syl,
                    no_sandhi: false,
                    is_erhua: false,
                    source: ResolutionSource::SingleCharFallback,
                    char_pos: i,
                    span: None,
                }
            })
            .collect();
        WordUnit {
            surface,
            pos: pos.to_string(),
            tokens,
            is_pre_phonemized: false,
        }
    }

    #[test]
    fn four_char_word_3334_leaves_no_adjacent_tone3() {
        let jieba = Jieba::empty();
        let lexicon = Lexicon::load_embedded();
        let mut items = vec![ClauseItem::Word(make_word(
            &[('展', "zhan3"), ('览', "lan3"), ('馆', "guan3"), ('内', "nei4")],
            "n",
        ))];
        apply_clause_sandhi(&mut items, &jieba, &lexicon);
        let ClauseItem::Word(w) = &items[0] else {
            unreachable!()
        };
        let tones: Vec<u8> = w.tokens.iter().map(|t| t.syl.tone).collect();
        assert_eq!(tones, vec![2, 2, 3, 4]);
    }

    #[test]
    fn four_char_word_3333_uses_binary_feet() {
        let jieba = Jieba::empty();
        let lexicon = Lexicon::load_embedded();
        let mut items = vec![ClauseItem::Word(make_word(
            &[('甲', "jia3"), ('乙', "yi3"), ('丙', "bing3"), ('丁', "ding3")],
            "n",
        ))];
        apply_clause_sandhi(&mut items, &jieba, &lexicon);
        let ClauseItem::Word(w) = &items[0] else {
            unreachable!()
        };
        let tones: Vec<u8> = w.tokens.iter().map(|t| t.syl.tone).collect();
        assert_eq!(tones, vec![2, 3, 2, 3]);
    }
}
