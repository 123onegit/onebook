#![cfg(feature = "neural-yomi")]

use std::env;
use std::path::Path;

use zh_frontend::{
    align_durations, align_sentence_durations, MiliYomiZh, TextSpan, TimedSegment, ZhFrontend,
};

fn build_minimal_gguf_bytes(arch: &str, layout: u32) -> Vec<u8> {
    let mut buf = Vec::new();
    buf.extend_from_slice(&0x4655_4747u32.to_le_bytes());
    buf.extend_from_slice(&3u32.to_le_bytes());
    buf.extend_from_slice(&0u64.to_le_bytes());
    buf.extend_from_slice(&2u64.to_le_bytes());

    let push_str = |out: &mut Vec<u8>, s: &str| {
        out.extend_from_slice(&(s.len() as u64).to_le_bytes());
        out.extend_from_slice(s.as_bytes());
    };

    push_str(&mut buf, "general.architecture");
    buf.extend_from_slice(&8u32.to_le_bytes());
    push_str(&mut buf, arch);

    push_str(&mut buf, "chibi.layout");
    buf.extend_from_slice(&4u32.to_le_bytes());
    buf.extend_from_slice(&layout.to_le_bytes());

    buf
}

fn slice_by_char_and_verify_utf16(text: &str, seg: &TimedSegment) {
    let chars: Vec<char> = text.chars().collect();
    assert!(
        seg.char_start <= seg.char_end && seg.char_end <= chars.len(),
        "invalid char span {}..{} for {text:?}",
        seg.char_start,
        seg.char_end
    );
    let expected_u16_start: usize = chars[..seg.char_start].iter().map(|c| c.len_utf16()).sum();
    let expected_u16_end: usize = chars[..seg.char_end].iter().map(|c| c.len_utf16()).sum();
    assert_eq!(seg.utf16_start, expected_u16_start);
    assert_eq!(seg.utf16_end, expected_u16_end);
    let sliced: String = chars[seg.char_start..seg.char_end].iter().collect();
    assert_eq!(seg.text, sliced);
}

#[test]
fn rejects_invalid_truncated_and_wrong_layout_gguf() {
    assert!(MiliYomiZh::from_bytes(&[]).is_err());
    assert!(MiliYomiZh::from_bytes(b"not a gguf file").is_err());

    let mut trunc = Vec::new();
    trunc.extend_from_slice(&0x4655_4747u32.to_le_bytes());
    trunc.extend_from_slice(&3u32.to_le_bytes());
    trunc.extend_from_slice(&1u64.to_le_bytes());
    trunc.extend_from_slice(&10u64.to_le_bytes());
    assert!(MiliYomiZh::from_bytes(&trunc).is_err());

    let wrong_arch = build_minimal_gguf_bytes("other-model", 1);
    let err = MiliYomiZh::from_bytes(&wrong_arch).err().expect("must reject wrong arch");
    assert!(err.contains("mili-yomi-zh"), "unexpected error: {err}");

    let wrong_layout = build_minimal_gguf_bytes("mili-yomi-zh", 99);
    let err = MiliYomiZh::from_bytes(&wrong_layout).err().expect("must reject wrong layout");
    assert!(err.contains("layout"), "unexpected error: {err}");

    let missing_keys = build_minimal_gguf_bytes("mili-yomi-zh", 1);
    assert!(MiliYomiZh::from_bytes(&missing_keys).is_err());

    assert!(MiliYomiZh::from_file(Path::new("/nonexistent/mili_yomi_zh.gguf")).is_err());
}

#[test]
fn real_gguf_polyphones_sandhi_breaks_and_spans() {
    let Ok(gguf_path) = env::var("MILI_YOMI_ZH_GGUF") else {
        eprintln!("MILI_YOMI_ZH_GGUF not set; skipping real-GGUF neural_yomi integration test");
        return;
    };

    let yomi = MiliYomiZh::from_file(Path::new(&gguf_path))
        .unwrap_or_else(|e| panic!("failed to load {gguf_path}: {e}"));
    let fe = ZhFrontend::new();

    assert!(yomi.max_chars() >= 64);

    // 1. Core polyphone disambiguation pairs (both direct `predict_poly_at` and full frontend).
    // Note: CPP `POLYPHONIC_CHARS.txt` supervises `朝` only as `chao2` (0 `zhao1` examples), so we
    // verify `朝代` (`chao2`) alongside 8 full multi-reading CPP contrast pairs.
    let poly_cases: &[(&str, usize, char, &str)] = &[
        ("我去银行取钱", 3, '行', "hang2"),
        ("他在大街上行走", 5, '行', "xing2"),
        ("这个箱子的重量很沉", 5, '重', "zhong4"),
        ("请不要重复这句话", 3, '重', "chong2"),
        ("她非常喜欢听音乐", 7, '乐', "yue4"),
        ("祝你生日快乐", 5, '乐', "le4"),
        ("孩子慢慢长大了", 4, '长', "zhang3"),
        ("这条河的长度很长", 4, '长', "chang2"),
        ("这件衣服很便宜", 5, '便', "pian2"),
        ("坐地铁非常方便", 6, '便', "bian4"),
        ("我们需要调整计划", 4, '调', "tiao2"),
        ("公司决定调动岗位", 4, '调', "diao4"),
        ("他及时归还了借来的书", 4, '还', "huan2"),
        ("明天还是晴天", 2, '还', "hai2"),
        ("科学家发现了新行星", 3, '发', "fa1"),
        ("她的头发非常长", 3, '发', "fa4"),
        ("中国有很多历史朝代", 7, '朝', "chao2"),
    ];
    for &(sent, idx, expected_ch, expected) in poly_cases {
        assert_eq!(sent.chars().nth(idx), Some(expected_ch));
        let got = yomi
            .predict_poly_at(sent, idx)
            .unwrap_or_else(|| panic!("expected poly prediction at {idx} in {sent:?}"));
        assert_eq!(
            got, expected,
            "polyphone mismatch for {sent:?} at char {idx}: got {got}, expected {expected}"
        );
        let full = yomi.predict(sent);
        assert_eq!(full.pinyin.len(), sent.chars().count());
        assert_eq!(full.breaks.len(), sent.chars().count());
        assert_eq!(full.pinyin[idx].as_deref(), Some(expected));
    }

    // Erhua `r5` vs lexical `er2` handling in the neural pipeline.
    let er_tong = fe.to_zh_l1_with_neural("儿童节到了", &yomi);
    assert_eq!(er_tong.pinyin[0], "er2");
    assert_eq!(er_tong.symbols[1], "er");
    assert_eq!(er_tong.tones[1], 2);
    let na_er = "你今天想去哪儿";
    assert_eq!(yomi.predict_poly_at(na_er, 6).as_deref(), Some("r5"));
    let na_er_out = fe.to_zh_l1_with_neural(na_er, &yomi);
    assert_eq!(na_er_out.pinyin[6], "er5");

    // Non-CPP characters like `一` and `不` must stay `None` in `predict` so rule sandhi owns them.
    let yi_bu_pred = yomi.predict("不一般不一样");
    assert_eq!(yi_bu_pred.pinyin[0], None);
    assert_eq!(yi_bu_pred.pinyin[1], None);
    assert_eq!(yi_bu_pred.pinyin[3], None);
    assert_eq!(yi_bu_pred.pinyin[4], None);
    assert_eq!(fe.to_zh_l1_with_neural("不一般", &yomi).pinyin, vec!["bu2", "yi4", "ban1"]);
    assert_eq!(fe.to_zh_l1_with_neural("不一样", &yomi).pinyin, vec!["bu4", "yi2", "yang4"]);

    // 2. Tone sandhi AFTER neural disambiguation:
    //    - 3-3 sandhi on neural `zhang3` before tone 3 (`校长很忙` -> `xiao4 zhang2 hen3 mang2`).
    let xiao_zhang = "校长很忙";
    assert_eq!(yomi.predict_poly_at(xiao_zhang, 1).as_deref(), Some("zhang3"));
    let out_xz = fe.to_zh_l1_with_neural(xiao_zhang, &yomi);
    assert_eq!(
        out_xz.pinyin[1], "zhang2",
        "expected neural zhang3 before hen3 to undergo 3-3 sandhi -> zhang2, got {:?}",
        out_xz.pinyin
    );

    //    - `一` / `不` sandhi adapting to neural-resolved tone:
    //      `一样重` / `不重` (`zhong4` -> `bu2 zhong4`) vs `不重复` (`chong2` -> `bu4 chong2 fu4`),
    //      `一重山` / `一乐` (`le4` -> `yi2 le4`) vs `一行字` (`hang2` -> `yi4 hang2 zi4`).
    let bu_zhong = fe.to_zh_l1_with_neural("这个箱子不重", &yomi);
    assert_eq!(
        &bu_zhong.pinyin[4..6],
        &["bu2", "zhong4"],
        "expected 不 + zhong4 -> bu2 zhong4, got {:?}",
        bu_zhong.pinyin
    );
    let bu_chong = fe.to_zh_l1_with_neural("绝对不重复", &yomi);
    assert_eq!(
        &bu_chong.pinyin[2..4],
        &["bu4", "chong2"],
        "expected 不 + chong2 -> bu4 chong2, got {:?}",
        bu_chong.pinyin
    );
    let yi_zhong = fe.to_zh_l1_with_neural("一重一轻", &yomi);
    assert_eq!(
        &yi_zhong.pinyin[0..2],
        &["yi2", "zhong4"],
        "expected 一 + zhong4 -> yi2 zhong4, got {:?}",
        yi_zhong.pinyin
    );
    let yi_hang = fe.to_zh_l1_with_neural("写了一行字", &yomi);
    assert_eq!(
        &yi_hang.pinyin[2..4],
        &["yi4", "hang2"],
        "expected 一 + hang2 -> yi4 hang2, got {:?}",
        yi_hang.pinyin
    );

    // 3. Prosodic breaks (`#1` / `#2`) invariants on multi-phrase Mandarin text.
    let multi_phrase = "今天下午我们去城东的银行办理业务然后顺便去公园散步听音乐";
    let mp_out = fe.to_zh_l1_with_spans_and_neural(multi_phrase, &yomi);
    assert_eq!(mp_out.symbols.len(), mp_out.tones.len());
    assert_eq!(mp_out.symbols.len(), mp_out.symbol_spans.len());
    assert_eq!(mp_out.symbols.first().map(String::as_str), Some("<bos>"));
    assert_eq!(mp_out.symbols.last().map(String::as_str), Some("<eos>"));
    let has_break = mp_out
        .symbols
        .iter()
        .any(|s| s == "#1" || s == "#2");
    assert!(
        has_break,
        "expected #1 or #2 prosodic breaks in {:?}",
        mp_out.symbols
    );
    for (i, sym) in mp_out.symbols.iter().enumerate() {
        if sym == "#1" || sym == "#2" {
            assert_eq!(mp_out.tones[i], 0, "break {sym} must have tone 0");
            assert_eq!(mp_out.symbol_spans[i], None, "break {sym} must have span None");
            assert!(i > 1 && i + 1 < mp_out.symbols.len() - 1);
            let prev = mp_out.symbols[i - 1].as_str();
            let next = mp_out.symbols[i + 1].as_str();
            assert!(!matches!(prev, "#1" | "#2" | "," | "." | "?" | "!" | "—" | "…"));
            assert!(!matches!(next, "#1" | "#2" | "," | "." | "?" | "!" | "—" | "…"));
        }
    }

    // 4. Long text (> max_chars) safe chunking preserves exact char length.
    let long_text = "今天上午我去银行办理业务，中午和朋友一起吃午饭，下午听了一场非常精彩的音乐会，大家都很快乐。".repeat(4);
    assert!(long_text.chars().count() > yomi.max_chars());
    let long_pred = yomi.predict(&long_text);
    assert_eq!(long_pred.pinyin.len(), long_text.chars().count());
    assert_eq!(long_pred.breaks.len(), long_text.chars().count());

    // 5. Exact UTF-16 & char TextSpan alignment via `align_durations` and `align_sentence_durations`.
    let single = "😀2026年我去银行听音乐！";
    let single_out = fe.to_zh_l1_with_spans_and_neural(single, &yomi);
    let single_durs = vec![3usize; single_out.symbols.len()];
    let single_segs = align_durations(single, &single_out.symbol_spans, &single_durs, 24_000, 240)
        .expect("align_durations succeeds");
    assert!(single_segs.iter().any(|s| s.text == "2026"));
    assert!(single_segs.iter().any(|s| s.text == "银"));
    assert!(single_segs.iter().any(|s| s.text == "！"));
    for seg in &single_segs {
        slice_by_char_and_verify_utf16(single, seg);
    }
    // Check non-BMP emoji shifted utf16 offset by +2 while char offset shifted by +1.
    let first_seg = &single_segs[0];
    assert_eq!(first_seg.text, "2026");
    assert_eq!((first_seg.char_start, first_seg.char_end), (1, 5));
    assert_eq!((first_seg.utf16_start, first_seg.utf16_end), (2, 6));

    let multi_sent = "  😀2026年我去银行办理业务，觉得非常方便！\n下午孩子慢慢长大了，我们一起听音乐，大家都很快乐。";
    let sent_outs = fe.frontend_sentences_with_neural(multi_sent, 24, &yomi);
    assert!(sent_outs.len() >= 2);
    for fo in &sent_outs {
        for (i, sym) in fo.symbols.iter().enumerate() {
            if matches!(sym.as_str(), "<bos>" | "<eos>" | "#1" | "#2") {
                assert_eq!(fo.symbol_spans[i], None);
            } else {
                assert!(fo.symbol_spans[i].is_some());
            }
            if sym == "#1" || sym == "#2" {
                assert_eq!(fo.tones[i], 0);
                let prev = fo.symbols[i - 1].as_str();
                let next = fo.symbols[i + 1].as_str();
                assert!(!matches!(prev, "#1" | "#2" | "," | "." | "?" | "!" | "—" | "…"));
                assert!(!matches!(next, "#1" | "#2" | "," | "." | "?" | "!" | "—" | "…"));
            }
        }
    }
    let durs_per_sent: Vec<Vec<usize>> = sent_outs
        .iter()
        .map(|fo| vec![3usize; fo.symbols.len()])
        .collect();
    let pairs: Vec<(&[Option<TextSpan>], &[usize])> = sent_outs
        .iter()
        .zip(durs_per_sent.iter())
        .map(|(fo, d)| (fo.symbol_spans.as_slice(), d.as_slice()))
        .collect();
    let segs = align_sentence_durations(multi_sent, &pairs, 24_000, 240)
        .expect("align_sentence_durations succeeds");
    assert!(segs.iter().any(|s| s.text == "2026"));
    assert!(segs.iter().any(|s| s.text == "行"));
    assert!(segs.iter().any(|s| s.text == "乐"));
    assert!(segs.iter().any(|s| s.text == "。"));
    for seg in &segs {
        slice_by_char_and_verify_utf16(multi_sent, seg);
    }

    println!(
        "PASS real_gguf_polyphones_sandhi_breaks_and_spans ({gguf_path}): \
         {}/{} polyphones, 4/4 post-neural sandhi checks, multi-phrase breaks={}, \
         single_segs={}, multi_sent_segs={}",
        poly_cases.len(),
        poly_cases.len(),
        mp_out
            .symbols
            .iter()
            .filter(|s| s.as_str() == "#1" || s.as_str() == "#2")
            .count(),
        single_segs.len(),
        segs.len(),
    );
}

#[test]
fn g2p_tracks_resolution_provenance_for_lexicon_context_and_fallback() {
    use zh_frontend::g2p::{g2p_spans, ClauseItem, ResolutionSource};
    use zh_frontend::lexicon::{Lexicon, OpenCcT2S};
    use zh_frontend::tn::normalize;

    let fe = ZhFrontend::new();
    let _ = fe;
    let dict_bytes = miniz_oxide::inflate::decompress_to_vec_zlib(include_bytes!(
        "../data/jieba_dict.zlib"
    ))
    .expect("valid jieba dict");
    let mut reader = std::io::BufReader::new(std::io::Cursor::new(dict_bytes));
    let jieba = jieba_rs::Jieba::with_dict(&mut reader).expect("valid jieba");
    let lexicon = Lexicon::load_embedded();
    let opencc = OpenCcT2S::load_embedded();

    // Multi-char lexicon compound (`会计`, `大夫`, `朝阳`) -> LexiconPhrase
    let spans = normalize("会计大夫朝阳2026年", &opencc);
    let items = g2p_spans(&spans, &jieba, &lexicon);
    let mut toks = Vec::new();
    for it in &items {
        if let ClauseItem::Word(w) = it {
            for t in &w.tokens {
                toks.push((t.ch, t.syl.to_cpp_pinyin(), t.source));
            }
        }
    }
    assert_eq!(toks[0], ('会', "kuai4".to_string(), ResolutionSource::LexiconPhrase));
    assert_eq!(toks[2], ('大', "dai4".to_string(), ResolutionSource::LexiconPhrase));
    assert_eq!(toks[4], ('朝', "zhao1".to_string(), ResolutionSource::LexiconPhrase));
    // Fixed normalized year digits -> FixedSpan
    assert!(toks
        .iter()
        .any(|(c, _, s)| *c == '二' && *s == ResolutionSource::FixedSpan));

    // Structural `V+得+C` and `A一A` -> ContextRule
    let spans2 = normalize("他跑得飞快", &opencc);
    let items2 = g2p_spans(&spans2, &jieba, &lexicon);
    let de_tok = items2
        .iter()
        .filter_map(|it| match it {
            ClauseItem::Word(w) => Some(w.tokens.iter()),
            _ => None,
        })
        .flatten()
        .find(|t| t.ch == '得')
        .expect("token 得");
    assert_eq!(de_tok.syl.to_cpp_pinyin(), "de5");
    assert_eq!(de_tok.source, ResolutionSource::ContextRule);
}

#[test]
fn real_gguf_v2_colloquial_patterns_and_confidence_guard() {
    let Ok(gguf_path) = env::var("MILI_YOMI_ZH_V2_GGUF") else {
        eprintln!("MILI_YOMI_ZH_V2_GGUF not set; skipping v2 colloquial integration test");
        return;
    };
    let yomi = MiliYomiZh::from_file(Path::new(&gguf_path))
        .unwrap_or_else(|e| panic!("failed to load {gguf_path}: {e}"));
    let fe = ZhFrontend::new();

    // Verify `predict_with_conf` returns valid probabilities in (0, 1] for polyphones and 0.0 otherwise.
    let (pred, confs) = yomi.predict_with_conf("会计在算账");
    assert_eq!(pred.pinyin.len(), confs.len());
    assert!(confs[0] > 0.0 && confs[0] <= 1.0);

    // Everyday colloquial polyphone patterns (independent sentences, not copied from common.mjs).
    let cases: &[(&str, usize, &str)] = &[
        ("新来的会计工作很认真", 3, "kuai4"),
        ("老中医大夫开了副药方", 3, "dai4"),
        ("朝阳产业蓬勃发展", 0, "zhao1"),
        ("你今天为什么没有上班", 3, "wei4"),
        ("这个要求实在太过分了", 8, "fen4"),
        ("孩子太困早就睡着了", 7, "zhao2"),
        ("遇到突发情况不要着急", 8, "zhao2"),
        ("明天上午你得按时出发", 5, "dei3"),
        ("请记得把借的书还给老师", 7, "huan2"),
        ("他耐心教孩子们画画", 3, "jiao1"),
        ("大家应该互相帮助", 2, "ying1"),
        ("他爽快地答应了这个请求", 5, "ying4"),
    ];
    for &(sent, han_idx, expected) in cases {
        let out = fe.to_zh_l1_with_spans_and_neural(sent, &yomi);
        assert_eq!(
            out.pinyin[han_idx], expected,
            "colloquial mismatch for {sent:?} at han_idx {han_idx}: got {:?}, expected {expected}",
            out.pinyin
        );
    }
}
