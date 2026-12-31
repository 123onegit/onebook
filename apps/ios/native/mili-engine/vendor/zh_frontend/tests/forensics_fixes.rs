use zh_frontend::{align_durations, TimedSegment, ZhFrontend};

fn py(fe: &ZhFrontend, text: &str) -> Vec<String> {
    fe.frontend(text).pinyin
}

fn assert_subseq(got: &[String], want: &[&str], text: &str) {
    let want_s: Vec<String> = want.iter().map(|s| s.to_string()).collect();
    let found = got.windows(want_s.len()).any(|w| w == want_s.as_slice());
    assert!(
        found,
        "for {text:?}: expected subsequence {want:?} inside {got:?}"
    );
}

fn verify_text_spans(fe: &ZhFrontend, text: &str, expected_segments: &[&str]) {
    let out = fe.frontend(text);
    assert_eq!(out.symbol_spans.len(), out.symbols.len());
    let durations = vec![2usize; out.symbols.len()];
    let segs: Vec<TimedSegment> = align_durations(text, &out.symbol_spans, &durations, 24_000, 240)
        .expect("align_durations must succeed");

    let chars: Vec<char> = text.chars().collect();
    for seg in &segs {
        let exp_u16_start: usize = chars[..seg.char_start].iter().map(|c| c.len_utf16()).sum();
        let exp_u16_end: usize = chars[..seg.char_end].iter().map(|c| c.len_utf16()).sum();
        assert_eq!(seg.utf16_start, exp_u16_start, "utf16_start mismatch in {text:?}");
        assert_eq!(seg.utf16_end, exp_u16_end, "utf16_end mismatch in {text:?}");
        let sliced: String = chars[seg.char_start..seg.char_end].iter().collect();
        assert_eq!(seg.text, sliced, "sliced text mismatch in {text:?}");
    }
    let got_texts: Vec<&str> = segs.iter().map(|s| s.text.as_str()).collect();
    assert_eq!(got_texts, expected_segments, "segment texts mismatch for {text:?}");
}

#[test]
fn bug1_shenme_always_shen2_me5() {
    let fe = ZhFrontend::new();
    for (text, want) in [
        ("金刚经说什么", &["shuo1", "shen2", "me5"][..]),
        ("你在说什么", &["shuo1", "shen2", "me5"]),
        ("你在做什么", &["zuo4", "shen2", "me5"]),
        ("这可什么意思", &["ke3", "shen2", "me5"]),
        ("什么事情", &["shen2", "me5"]),
    ] {
        assert_subseq(&py(&fe, text), want, text);
    }
}

#[test]
fn bug2_hua_non_surname_compounds_read_hua2() {
    let fe = ZhFrontend::new();
    for (text, want) in [
        ("华丽", &["hua2", "li4"][..]),
        ("精致华丽", &["hua2", "li4"]),
        ("华贵", &["hua2", "gui4"]),
        ("华为手机", &["hua2", "wei2"]),
        ("华裔", &["hua2", "yi4"]),
        // Lexicon-locked hua4 proper nouns must remain hua4
        ("华山", &["hua4", "shan1"]),
        ("华佗", &["hua4", "tuo2"]),
        ("华罗庚", &["hua4", "luo2", "geng1"]),
    ] {
        assert_subseq(&py(&fe, text), want, text);
    }
}

#[test]
fn bug3_wei_zhi_and_cheng_x_wei_vs_preposition_wei4() {
    let fe = ZhFrontend::new();
    // Copular / predicative `为` -> wei2
    for (text, want) in [
        ("股市为之萎缩", &["wei2", "zhi1"][..]),
        ("为之动容", &["wei2", "zhi1"]),
        ("都称这位护士为侠女", &["hu4", "shi5", "wei2", "xia2"]),
        ("大家称他为老师", &["cheng1", "ta1", "wei2", "lao3"]),
        ("被称为天才", &["cheng1", "wei2", "tian1"]),
        ("称之为奇迹", &["cheng1", "zhi1", "wei2"]),
        ("作为榜样", &["zuo4", "wei2"]),
        ("成为朋友", &["cheng2", "wei2"]),
    ] {
        assert_subseq(&py(&fe, text), want, text);
    }
    // Counter-examples: prepositional / causal `为` -> wei4
    for (text, want) in [
        ("为了明天", &["wei4", "le5"][..]),
        ("因为下雨", &["yin1", "wei4"]),
        ("为什么", &["wei4", "shen2", "me5"]),
    ] {
        assert_subseq(&py(&fe, text), want, text);
    }
}

#[test]
fn bug4_jiangjiang_reads_jiang1_jiang1() {
    let fe = ZhFrontend::new();
    for (text, want) in [
        ("将将到期", &["jiang1", "jiang1", "dao4", "qi1"][..]),
        ("将将好", &["jiang1", "jiang1", "hao3"]),
        ("将将够用", &["jiang1", "jiang1", "gou4"]),
    ] {
        assert_subseq(&py(&fe, text), want, text);
    }
}

#[test]
fn bug5_numeral_zhi_classifier_vs_adverb_zhi3() {
    let fe = ZhFrontend::new();
    // Classifier `只` -> zhi1 (with yi4 zhi1 sandhi for 一只)
    for (text, want) in [
        ("六只小猫", &["liu4", "zhi1"][..]),
        ("三只小猪", &["san1", "zhi1"]),
        ("一只小鸟", &["yi4", "zhi1"]),
        ("两只老虎", &["liang3", "zhi1"]),
        ("十只蝴蝶", &["shi2", "zhi1"]),
        ("几只蜜蜂", &["ji3", "zhi1"]),
        ("这只小狗", &["zhe4", "zhi1"]),
        ("每只熊猫", &["mei3", "zhi1"]),
        ("多少只羊", &["duo1", "shao3", "zhi1"]),
    ] {
        assert_subseq(&py(&fe, text), want, text);
    }
    // Counter-examples: adverb `只` -> zhi3 (or zhi2 before tone 3 via 3-3 sandhi)
    assert_subseq(&py(&fe, "只有一个人"), &["zhi2", "you3"], "只有一个人");
    assert_subseq(&py(&fe, "只要努力"), &["zhi3", "yao4"], "只要努力");
    assert_subseq(&py(&fe, "只能这样"), &["zhi3", "neng2"], "只能这样");
    assert_subseq(&py(&fe, "只是路过"), &["zhi3", "shi4"], "只是路过");
}

#[test]
fn bug6_de_le_verb_vs_complement_de5() {
    let fe = ZhFrontend::new();
    // Verb `得` + aspectual `了` -> de2 le5
    for (text, want) in [
        ("老牛得了脑瘤", &["de2", "le5", "nao3", "liu2"][..]),
        ("他得了冠军", &["de2", "le5", "guan4", "jun1"]),
        ("我得了感冒", &["de2", "le5", "gan3", "mao4"]),
        ("得了第一名", &["de2", "le5", "di4", "yi1"]),
    ] {
        assert_subseq(&py(&fe, text), want, text);
    }
    // Counter-examples: potential/degree complement `得` -> de5
    assert_subseq(&py(&fe, "跑得了"), &["pao3", "de5"], "跑得了");
    assert_subseq(&py(&fe, "来得及"), &["lai2", "de5", "ji2"], "来得及");
    assert_subseq(&py(&fe, "吃得下"), &["chi1", "de5", "xia4"], "吃得下");
    assert_subseq(&py(&fe, "好得很"), &["hao3", "de5", "hen3"], "好得很");
    assert_subseq(&py(&fe, "不得了"), &["bu4", "de2", "liao3"], "不得了");
}

#[test]
fn bug7_verb_bei1_vs_noun_and_recite_bei4() {
    let fe = ZhFrontend::new();
    // Carry-on-back verb `背` -> bei1
    for (text, want) in [
        ("背水杯", &["bei1", "shui3", "bei1"][..]),
        ("背书包", &["bei1", "shu1", "bao1"]),
        ("小明背书包", &["bei1", "shu1", "bao1"]),
        ("孩子背水杯", &["bei1", "shui3", "bei1"]),
        ("背着书包", &["bei1", "zhe5", "shu1", "bao1"]),
        ("背起行囊", &["bei1", "qi3"]),
        ("背上书包", &["bei1", "shang4", "shu1", "bao1"]),
    ] {
        assert_subseq(&py(&fe, text), want, text);
    }
    // Counter-examples: `bei4`
    for (text, want) in [
        ("背诵课文", &["bei4", "song4"][..]),
        ("背后有人", &["bei4", "hou4"]),
        ("历史背景", &["bei4", "jing3"]),
        ("后背发凉", &["hou4", "bei4"]),
        ("违背原则", &["wei2", "bei4"]),
        ("他的背影", &["bei4", "ying3"]),
        ("趴在背上", &["zai4", "bei4", "shang4"]),
        ("背水一战", &["bei4", "shui3"]),
    ] {
        assert_subseq(&py(&fe, text), want, text);
    }
}

#[test]
fn bug8_repeated_particles_de_and_le_vs_real_words() {
    let fe = ZhFrontend::new();
    // Emphatic repeated particles stay de5 / le5
    assert_eq!(py(&fe, "的的的"), vec!["de5", "de5", "de5"]);
    assert_subseq(
        &py(&fe, "最喜欢的的的的的的是"),
        &["de5", "de5", "de5", "de5", "de5", "de5"],
        "最喜欢的的的的的的是",
    );
    assert_eq!(py(&fe, "了了了"), vec!["le5", "le5", "le5"]);
    assert_subseq(
        &py(&fe, "被称赞了了了了了了了"),
        &["le5", "le5", "le5", "le5", "le5", "le5", "le5"],
        "被称赞了了了了了了了",
    );
    // Counter-examples: real lexical words preserved
    assert_subseq(&py(&fe, "目的明确"), &["mu4", "di4"], "目的明确");
    assert_subseq(&py(&fe, "的确如此"), &["di2", "que4"], "的确如此");
    assert_subseq(&py(&fe, "了解情况"), &["liao2", "jie3"], "了解情况");
    assert_subseq(&py(&fe, "了结此事"), &["liao3", "jie2"], "了结此事");
    assert_subseq(&py(&fe, "简单明了"), &["ming2", "liao3"], "简单明了");
    assert_subseq(&py(&fe, "受不了"), &["shou4", "bu5", "liao3"], "受不了");
    assert_subseq(&py(&fe, "不得了"), &["bu4", "de2", "liao3"], "不得了");
}

#[test]
fn bug9_fullwidth_latin_spans_and_alphanumeric_yi_sandhi() {
    let fe = ZhFrontend::new();
    // `一` after Latin letter/code stays yi1 (no tone sandhi)
    assert_subseq(&py(&fe, "Ｃ一驾驶证"), &["xi1", "yi1", "jia4", "shi3", "zheng4"], "Ｃ一驾驶证");
    assert_subseq(&py(&fe, "C一驾驶证"), &["xi1", "yi1", "jia4", "shi3", "zheng4"], "C一驾驶证");
    assert_subseq(&py(&fe, "C1驾驶证"), &["xi1", "yi1", "jia4", "shi3", "zheng4"], "C1驾驶证");
    assert_subseq(&py(&fe, "A一区"), &["ei1", "yi1", "qu1"], "A一区");
    assert_subseq(&py(&fe, "ａ一"), &["ei1", "yi1"], "ａ一");
    assert_subseq(&py(&fe, "Ｆ四"), &["ai4", "fu5", "si4"], "Ｆ四");

    // Counter-examples: normal `一` sandhi still works
    assert_subseq(&py(&fe, "一个苹果"), &["yi2", "ge5"], "一个苹果");
    assert_subseq(&py(&fe, "打开App一个小时"), &["yi2", "ge5"], "打开App一个小时");

    // Exact TextSpan char/UTF-16 slicing on full-width Latin
    verify_text_spans(&fe, "Ｃ一驾驶证", &["Ｃ", "一", "驾", "驶", "证"]);
    verify_text_spans(&fe, "Ｆ四", &["Ｆ", "四"]);
    verify_text_spans(&fe, "偶像团体Ｆ四", &["偶", "像", "团", "体", "Ｆ", "四"]);
}
