//! 500-case adversarial Mandarin edge test suite + `zh-l1-1` invariants + CLI `--batch-jsonl` 0% skew test.

use std::io::Write;
use std::process::{Command, Stdio};

use zh_frontend::symbols::{
    is_final, is_initial, is_non_phone, symbol_id, PITCH_VALUES, SYMBOLS, SYMBOL_COUNT,
};
use zh_frontend::{align_durations, FrontendOutput, ZhFrontend};

fn assert_zh_l1_1_invariants(input: &str, out: &FrontendOutput) {
    assert_eq!(
        out.symbols.len(),
        out.tones.len(),
        "symbols/tones length mismatch for {input:?}"
    );
    assert_eq!(
        out.symbols.len(),
        out.symbol_spans.len(),
        "symbols/symbol_spans length mismatch for {input:?}"
    );
    if out.symbols.is_empty() {
        assert!(out.pinyin.is_empty(), "empty symbols but non-empty pinyin for {input:?}");
        return;
    }
    assert_eq!(out.symbols.first().map(|s| s.as_str()), Some("<bos>"), "missing <bos> for {input:?}");
    assert_eq!(out.symbols.last().map(|s| s.as_str()), Some("<eos>"), "missing <eos> for {input:?}");
    assert_eq!(out.tones[0], 0);
    assert_eq!(*out.tones.last().unwrap(), 0);

    let mut final_count = 0usize;
    for ((sym, &tone), span) in out
        .symbols
        .iter()
        .zip(out.tones.iter())
        .zip(out.symbol_spans.iter())
    {
        let id = symbol_id(sym).unwrap_or_else(|| panic!("unknown symbol {sym:?} in {input:?}"));
        assert_ne!(sym, "<unk>", "unexpected <unk> in {input:?}");
        if matches!(sym.as_str(), "<bos>" | "<eos>" | "#1" | "#2") {
            assert_eq!(*span, None, "non-spoken symbol {sym:?} must have None span in {input:?}");
        } else {
            assert!(span.is_some(), "spoken symbol {sym:?} must have Some span in {input:?}");
        }
        if is_non_phone(id) || is_initial(id) {
            assert_eq!(
                tone, 0,
                "non-phone/initial {sym:?} must have tone 0 (got {tone}) in {input:?}"
            );
        } else {
            assert!(is_final(id), "expected final for {sym:?} in {input:?}");
            assert!(
                (1..=5).contains(&tone),
                "final {sym:?} must have tone 1..=5 (got {tone}) in {input:?}"
            );
            final_count += 1;
        }
    }
    assert_eq!(
        final_count,
        out.pinyin.len(),
        "final count ({final_count}) != pinyin len ({}) for {input:?}: {:?} vs {:?}",
        out.pinyin.len(),
        out.symbols,
        out.pinyin
    );

    let durations = vec![2usize; out.symbols.len()];
    let segments = align_durations(input, &out.symbol_spans, &durations, 24_000, 240)
        .unwrap_or_else(|e| panic!("align_durations failed for {input:?}: {e}"));
    let total_ms = (durations.iter().sum::<usize>() * 10) as u32;
    for (idx, seg) in segments.iter().enumerate() {
        assert!(seg.start_ms <= seg.end_ms, "non-monotonic segment {idx} for {input:?}");
        assert!(seg.end_ms <= total_ms, "segment {idx} exceeds total_ms for {input:?}");
        if idx > 0 {
            assert!(
                segments[idx - 1].end_ms <= seg.start_ms,
                "overlapping segments for {input:?}"
            );
        }
    }
}

struct Suite<'a> {
    fe: &'a ZhFrontend,
    passed: usize,
    failures: Vec<String>,
}

impl<'a> Suite<'a> {
    fn new(fe: &'a ZhFrontend) -> Self {
        Self {
            fe,
            passed: 0,
            failures: Vec::new(),
        }
    }

    fn check_pinyin(&mut self, category: &str, input: &str, expected: &[&str]) {
        let out = self.fe.frontend(input);
        assert_zh_l1_1_invariants(input, &out);
        let exp: Vec<String> = expected.iter().map(|s| s.to_string()).collect();
        if out.pinyin == exp {
            self.passed += 1;
        } else {
            self.failures.push(format!(
                "[{category}] {input:?}: expected {exp:?}, got {:?}",
                out.pinyin
            ));
        }
    }

    fn check_pinyin_contains(&mut self, category: &str, input: &str, sub: &[&str]) {
        let out = self.fe.frontend(input);
        assert_zh_l1_1_invariants(input, &out);
        let sub_s: Vec<String> = sub.iter().map(|s| s.to_string()).collect();
        let found = out.pinyin.windows(sub_s.len()).any(|w| w == sub_s.as_slice());
        if found {
            self.passed += 1;
        } else {
            self.failures.push(format!(
                "[{category}] {input:?}: expected subsequence {sub_s:?} in {:?}",
                out.pinyin
            ));
        }
    }

    fn check_non_empty_no_unk(&mut self, category: &str, input: &str) {
        let out = self.fe.frontend(input);
        assert_zh_l1_1_invariants(input, &out);
        if !out.symbols.is_empty() && !out.pinyin.is_empty() {
            self.passed += 1;
        } else {
            self.failures
                .push(format!("[{category}] {input:?}: expected non-empty output"));
        }
    }
}

#[test]
fn adversarial_500_mandarin_suite() {
    let fe = ZhFrontend::new();
    assert_eq!(SYMBOL_COUNT, 72);
    assert_eq!(SYMBOLS.len(), 72);
    assert_eq!(PITCH_VALUES, 6);

    let mut suite = Suite::new(&fe);

    // =========================================================================
    // Category 1: Polyphones (80 cases)
    // =========================================================================
    let cat1: &[(&str, &[&str])] = &[
        ("一行人", &["yi4", "xing2", "ren2"]),
        ("一行字", &["yi4", "hang2", "zi4"]),
        ("一行诗", &["yi4", "hang2", "shi1"]),
        ("一行树", &["yi4", "hang2", "shu4"]),
        ("一行泪", &["yi4", "hang2", "lei4"]),
        ("两行字", &["liang3", "hang2", "zi4"]),
        ("三行字", &["san1", "hang2", "zi4"]),
        ("银行", &["yin2", "hang2"]),
        ("行走", &["xing2", "zou3"]),
        ("入行", &["ru4", "hang2"]),
        ("重来", &["chong2", "lai2"]),
        ("重量", &["zhong4", "liang4"]),
        ("重复", &["chong2", "fu4"]),
        ("重要", &["zhong4", "yao4"]),
        ("成长", &["cheng2", "zhang3"]),
        ("长短", &["chang2", "duan3"]),
        ("长期", &["chang2", "qi1"]),
        ("校长", &["xiao4", "zhang3"]),
        ("还书", &["huan2", "shu1"]),
        ("还是", &["hai2", "shi4"]),
        ("还钱", &["huan2", "qian2"]),
        ("还有", &["hai2", "you3"]),
        ("发现", &["fa1", "xian4"]),
        ("头发", &["tou2", "fa4"]),
        ("发生", &["fa1", "sheng1"]),
        ("理发", &["li3", "fa4"]),
        ("数量", &["shu4", "liang4"]),
        ("数不清", &["shu3", "bu5", "qing1"]),
        ("数学", &["shu4", "xue2"]),
        ("数一数", &["shu3", "yi5", "shu3"]),
        ("音乐", &["yin1", "yue4"]),
        ("快乐", &["kuai4", "le4"]),
        ("乐器", &["yue4", "qi4"]),
        ("欢乐", &["huan1", "le4"]),
        ("都城", &["du1", "cheng2"]),
        ("都是", &["dou1", "shi4"]),
        ("首都", &["shou3", "du1"]),
        ("都有", &["dou1", "you3"]),
        ("朝阳", &["zhao1", "yang2"]),
        ("朝代", &["chao2", "dai4"]),
        ("地道", &["di4", "dao4"]),
        ("地藏", &["di4", "zang4"]),
        ("大夫", &["dai4", "fu5"]),
        ("丈夫", &["zhang4", "fu5"]),
        ("便宜", &["pian2", "yi5"]),
        ("方便", &["fang1", "bian4"]),
        ("会计", &["kuai4", "ji4"]),
        ("开会", &["kai1", "hui4"]),
        ("弹琴", &["tan2", "qin2"]),
        ("子弹", &["zi3", "dan4"]),
        ("导弹", &["dao3", "dan4"]),
        ("干活", &["gan4", "huo2"]),
        ("干净", &["gan1", "jing4"]),
        ("干燥", &["gan1", "zao4"]),
        ("率领", &["shuai4", "ling3"]),
        ("效率", &["xiao4", "lu:4"]),
        ("落叶", &["luo4", "ye4"]),
        ("丢三落四", &["diu1", "san1", "la4", "si4"]),
        ("调整", &["tiao2", "zheng3"]),
        ("空调", &["kong1", "tiao2"]),
        ("调动", &["diao4", "dong4"]),
        ("参与", &["can1", "yu4"]),
        ("人参", &["ren2", "shen1"]),
        ("差别", &["cha1", "bie2"]),
        ("出差", &["chu1", "chai1"]),
        ("处理", &["chu2", "li3"]),
        ("到处", &["dao4", "chu4"]),
        ("中间", &["zhong1", "jian1"]),
        ("中奖", &["zhong4", "jiang3"]),
        ("种类", &["zhong3", "lei4"]),
        ("种树", &["zhong4", "shu4"]),
        ("转身", &["zhuan3", "shen1"]),
        ("转动", &["zhuan4", "dong4"]),
        ("只有", &["zhi2", "you3"]),
        ("一只", &["yi4", "zhi1"]),
        ("教书", &["jiao1", "shu1"]),
        ("教育", &["jiao4", "yu4"]),
        ("睡觉", &["shui4", "jiao4"]),
        ("觉得", &["jue2", "de5"]),
        ("划船", &["hua2", "chuan2"]),
    ];
    for &(inp, exp) in cat1 {
        suite.check_pinyin("polyphone", inp, exp);
    }

    // =========================================================================
    // Category 2: Neutral tone vs NON-neutral lexical words (70 cases)
    // =========================================================================
    let cat2: &[(&str, &[&str])] = &[
        // Non-neutral lexical words (NEVER corrupted to tone 5!)
        ("获得", &["huo4", "de2"]),
        ("得到", &["de2", "dao4"]),
        ("土地", &["tu3", "di4"]),
        ("了解", &["liao2", "jie3"]),
        ("着火", &["zhao2", "huo3"]),
        ("过去", &["guo4", "qu4"]),
        ("头发", &["tou2", "fa4"]),
        ("电子", &["dian4", "zi3"]),
        ("原子", &["yuan2", "zi3"]),
        ("哪里", &["na2", "li3"]),
        ("目的", &["mu4", "di4"]),
        ("的确", &["di2", "que4"]),
        ("的士", &["di1", "shi4"]),
        ("着迷", &["zhao2", "mi2"]),
        ("沉着", &["chen2", "zhuo2"]),
        ("过年", &["guo4", "nian2"]),
        ("过程", &["guo4", "cheng2"]),
        ("种子", &["zhong2", "zi3"]),
        ("女子", &["nu:2", "zi3"]),
        ("分子", &["fen1", "zi3"]),
        ("粒子", &["li4", "zi3"]),
        ("头脑", &["tou2", "nao3"]),
        ("头痛", &["tou2", "tong4"]),
        ("抬头", &["tai2", "tou2"]),
        ("呢喃", &["ni2", "nan2"]),
        ("酒吧", &["jiu3", "ba1"]),
        ("吗啡", &["ma3", "fei1"]),
        ("取得", &["qu3", "de2"]),
        ("地球", &["di4", "qiu2"]),
        ("地图", &["di4", "tu2"]),
        ("了结", &["liao3", "jie2"]),
        ("着急", &["zhao2", "ji2"]),
        ("着重", &["zhuo2", "zhong4"]),
        ("超过", &["chao1", "guo4"]),
        ("经过", &["jing1", "guo4"]),
        // True neutral-tone words & particles
        ("东西", &["dong1", "xi5"]),
        ("妈妈", &["ma1", "ma5"]),
        ("喜欢", &["xi3", "huan5"]),
        ("桌子", &["zhuo1", "zi5"]),
        ("朋友", &["peng2", "you5"]),
        ("我的", &["wo3", "de5"]),
        ("去了", &["qu4", "le5"]),
        ("看着", &["kan4", "zhe5"]),
        ("好吗", &["hao3", "ma5"]),
        ("我们", &["wo3", "men5"]),
        ("你们", &["ni3", "men5"]),
        ("他们", &["ta1", "men5"]),
        ("椅子", &["yi3", "zi5"]),
        ("孩子", &["hai2", "zi5"]),
        ("石头", &["shi2", "tou5"]),
        ("木头", &["mu4", "tou5"]),
        ("慢慢地", &["man4", "man4", "de5"]),
        ("跑得快", &["pao3", "de5", "kuai4"]),
        ("好吧", &["hao3", "ba5"]),
        ("行呢", &["xing2", "ne5"]),
        ("走啦", &["zou3", "la5"]),
        ("去过", &["qu4", "guo5"]),
        ("爸爸", &["ba4", "ba5"]),
        ("哥哥", &["ge1", "ge5"]),
        ("姐姐", &["jie3", "jie5"]),
        ("弟弟", &["di4", "di5"]),
        ("妹妹", &["mei4", "mei5"]),
        ("时候", &["shi2", "hou5"]),
        ("明白", &["ming2", "bai5"]),
        ("清楚", &["qing1", "chu5"]),
        ("事情", &["shi4", "qing5"]),
        ("眼睛", &["yan3", "jing5"]),
        ("衣服", &["yi1", "fu5"]),
        ("枕头", &["zhen3", "tou5"]),
        // AA numeral exemption (second 三 MUST NOT neutralize!)
        ("三三两两", &["san1", "san1", "liang2", "liang3"]),
    ];
    for &(inp, exp) in cat2 {
        suite.check_pinyin("neutral", inp, exp);
    }

    // =========================================================================
    // Category 3: `一` sandhi + ALL exemptions (60 cases)
    // =========================================================================
    let cat3: &[(&str, &[&str])] = &[
        // Exemptions
        ("礼拜一", &["li3", "bai4", "yi1"]),
        ("礼拜一去", &["li3", "bai4", "yi1", "qu4"]),
        ("星期一", &["xing1", "qi1", "yi1"]),
        ("星期一去", &["xing1", "qi1", "yi1", "qu4"]),
        ("周一", &["zhou1", "yi1"]),
        ("周一见", &["zhou1", "yi1", "jian4"]),
        ("第一", &["di4", "yi1"]),
        ("第一名", &["di4", "yi1", "ming2"]),
        ("初一", &["chu1", "yi1"]),
        ("初一去", &["chu1", "yi1", "qu4"]),
        ("一月", &["yi1", "yue4"]),
        ("一日", &["yi1", "ri4"]),
        ("一号", &["yi1", "hao4"]),
        ("一楼", &["yi1", "lou2"]),
        ("一班", &["yi1", "ban1"]),
        ("一级", &["yi1", "ji2"]),
        ("一组", &["yi1", "zu3"]),
        ("一队", &["yi1", "dui4"]),
        ("一室", &["yi1", "shi4"]),
        ("一排", &["yi1", "pai2"]),
        ("一百一十", &["yi4", "bai3", "yi1", "shi2"]),
        ("二十一", &["er4", "shi2", "yi1"]),
        ("一百零一", &["yi4", "bai3", "ling2", "yi1"]),
        ("三十一", &["san1", "shi2", "yi1"]),
        ("十一", &["shi2", "yi1"]),
        ("一千一百", &["yi4", "qian1", "yi1", "bai3"]),
        ("一二三", &["yi1", "er4", "san1"]),
        ("唯一", &["wei2", "yi1"]),
        ("统一", &["tong3", "yi1"]),
        ("单一", &["dan1", "yi1"]),
        ("专一", &["zhuan1", "yi1"]),
        ("万一", &["wan4", "yi1"]),
        ("之一", &["zhi1", "yi1"]),
        ("其一", &["qi2", "yi1"]),
        ("13800138000", &["yao1", "san1", "ba1", "ling2", "ling2", "yao1", "san1", "ba1", "ling2", "ling2", "ling2"]),
        ("2026-01-01", &["er4", "ling2", "er4", "liu4", "nian2", "yi1", "yue4", "yi1", "ri4"]),
        // A一A neutral tone 5
        ("看一看", &["kan4", "yi5", "kan4"]),
        ("走一走", &["zou3", "yi5", "zou3"]),
        ("试一试", &["shi4", "yi5", "shi4"]),
        ("想一想", &["xiang3", "yi5", "xiang3"]),
        ("问一问", &["wen4", "yi5", "wen4"]),
        ("笑一笑", &["xiao4", "yi5", "xiao4"]),
        ("听一听", &["ting1", "yi5", "ting1"]),
        ("说一说", &["shuo1", "yi5", "shuo1"]),
        // Before tone 4 -> yi2
        ("一定", &["yi2", "ding4"]),
        ("一个", &["yi2", "ge5"]),
        ("一下", &["yi2", "xia4"]),
        ("一样", &["yi2", "yang4"]),
        ("一万", &["yi2", "wan4"]),
        ("一切", &["yi2", "qie4"]),
        ("一共", &["yi2", "gong4"]),
        ("一次", &["yi2", "ci4"]),
        ("一件", &["yi2", "jian4"]),
        // Before tone 1/2/3 -> yi4
        ("一天", &["yi4", "tian1"]),
        ("一年", &["yi4", "nian2"]),
        ("一起", &["yi4", "qi3"]),
        ("一百", &["yi4", "bai3"]),
        ("一千", &["yi4", "qian1"]),
        ("一般", &["yi4", "ban1"]),
        ("一直", &["yi4", "zhi2"]),
    ];
    for &(inp, exp) in cat3 {
        suite.check_pinyin("yi_sandhi", inp, exp);
    }

    // =========================================================================
    // Category 4: `不` sandhi ordered AFTER `一` sandhi (60 cases)
    // =========================================================================
    let cat4: &[(&str, &[&str])] = &[
        // Ordered AFTER `一` sandhi!
        ("不一般", &["bu2", "yi4", "ban1"]),
        ("不一样", &["bu4", "yi2", "yang4"]),
        ("不一定", &["bu4", "yi2", "ding4"]),
        ("不一起", &["bu2", "yi4", "qi3"]),
        ("不一直", &["bu2", "yi4", "zhi2"]),
        ("不一个", &["bu4", "yi2", "ge5"]),
        ("不一致", &["bu4", "yi2", "zhi4"]),
        // A不A -> bu5
        ("是不是", &["shi4", "bu5", "shi4"]),
        ("好不好", &["hao3", "bu5", "hao3"]),
        ("行不行", &["xing2", "bu5", "xing2"]),
        ("去不去", &["qu4", "bu5", "qu4"]),
        ("能不能", &["neng2", "bu5", "neng2"]),
        ("要不要", &["yao4", "bu5", "yao4"]),
        ("对不对", &["dui4", "bu5", "dui4"]),
        ("懂不懂", &["dong3", "bu5", "dong3"]),
        ("来不来", &["lai2", "bu5", "lai2"]),
        ("大不大", &["da4", "bu5", "da4"]),
        ("多不多", &["duo1", "bu5", "duo1"]),
        ("高不高", &["gao1", "bu5", "gao1"]),
        // V不C -> bu5
        ("看不见", &["kan4", "bu5", "jian4"]),
        ("听不见", &["ting1", "bu5", "jian4"]),
        ("找不到", &["zhao3", "bu5", "dao4"]),
        ("买不到", &["mai3", "bu5", "dao4"]),
        ("来不及", &["lai2", "bu5", "ji2"]),
        ("对不起", &["dui4", "bu5", "qi3"]),
        ("受不了", &["shou4", "bu5", "liao3"]),
        ("吃不下", &["chi1", "bu5", "xia4"]),
        ("拿不动", &["na2", "bu5", "dong4"]),
        ("记不住", &["ji4", "bu5", "zhu4"]),
        ("睡不着", &["shui4", "bu5", "zhao2"]),
        ("舍不得", &["she3", "bu5", "de5"]),
        ("说不定", &["shuo1", "bu5", "ding4"]),
        ("听不懂", &["ting1", "bu5", "dong3"]),
        ("看不起", &["kan4", "bu5", "qi3"]),
        ("买不起", &["mai3", "bu5", "qi3"]),
        ("过不去", &["guo4", "bu5", "qu4"]),
        ("分不清", &["fen1", "bu5", "qing1"]),
        ("想不通", &["xiang3", "bu5", "tong1"]),
        ("打不开", &["da3", "bu5", "kai1"]),
        ("离不开", &["li2", "bu5", "kai1"]),
        ("赶不上", &["gan3", "bu5", "shang4"]),
        ("吃不完", &["chi1", "bu5", "wan2"]),
        ("做不到", &["zuo4", "bu5", "dao4"]),
        ("说不出", &["shuo1", "bu5", "chu1"]),
        ("走不动", &["zou3", "bu5", "dong4"]),
        ("站不住", &["zhan4", "bu5", "zhu4"]),
        ("放不下", &["fang4", "bu5", "xia4"]),
        ("靠不住", &["kao4", "bu5", "zhu4"]),
        ("忘不了", &["wang4", "bu5", "liao3"]),
        // Before tone 4 -> bu2
        ("不错", &["bu2", "cuo4"]),
        ("不对", &["bu2", "dui4"]),
        ("不去", &["bu2", "qu4"]),
        ("不要", &["bu2", "yao4"]),
        ("不会", &["bu2", "hui4"]),
        // Before tone 1/2/3 -> bu4
        ("不好", &["bu4", "hao3"]),
        ("不行", &["bu4", "xing2"]),
        ("不多", &["bu4", "duo1"]),
        ("不来", &["bu4", "lai2"]),
        ("不能", &["bu4", "neng2"]),
        ("不想", &["bu4", "xiang3"]),
    ];
    for &(inp, exp) in cat4 {
        suite.check_pinyin("bu_sandhi", inp, exp);
    }

    // =========================================================================
    // Category 5: Word-aware 3-3 tone sandhi (50 cases)
    // =========================================================================
    let cat5: &[(&str, &[&str])] = &[
        ("你好", &["ni2", "hao3"]),
        ("展览馆", &["zhan2", "lan2", "guan3"]),
        ("纸老虎", &["zhi3", "lao2", "hu3"]),
        ("我买好酒", &["wo2", "mai3", "hao2", "jiu3"]),
        ("很好", &["hen2", "hao3"]),
        ("很美好", &["hen3", "mei2", "hao3"]),
        ("小雨伞", &["xiao3", "yu2", "san3"]),
        ("水果", &["shui2", "guo3"]),
        ("可以", &["ke2", "yi3"]),
        ("所以", &["suo2", "yi3"]),
        ("总统府", &["zong2", "tong2", "fu3"]),
        ("手写体", &["shou2", "xie2", "ti3"]),
        ("洗脸水", &["xi2", "lian2", "shui3"]),
        ("管理所", &["guan2", "li2", "suo3"]),
        ("演讲稿", &["yan2", "jiang2", "gao3"]),
        ("保险柜", &["bao2", "xian3", "gui4"]),
        ("草稿纸", &["cao2", "gao2", "zhi3"]),
        ("老领导", &["lao3", "ling2", "dao3"]),
        ("小老虎", &["xiao3", "lao2", "hu3"]),
        ("买雨伞", &["mai3", "yu2", "san3"]),
        ("五百五", &["wu2", "bai2", "wu3"]),
        ("九百九", &["jiu2", "bai2", "jiu3"]),
        ("你好，我也好", &["ni2", "hao3", "wo3", "ye2", "hao3"]),
        ("早点", &["zao2", "dian3"]),
        ("理想", &["li2", "xiang3"]),
        ("勇敢", &["yong2", "gan3"]),
        ("永远", &["yong2", "yuan3"]),
        ("影响", &["ying2", "xiang3"]),
        ("语法", &["yu2", "fa3"]),
        ("海岛", &["hai2", "dao3"]),
        ("手表", &["shou2", "biao3"]),
        ("雨伞", &["yu2", "san3"]),
        ("老虎", &["lao2", "hu3"]),
        ("领导", &["ling2", "dao3"]),
        ("美好", &["mei2", "hao3"]),
        ("展览", &["zhan2", "lan3"]),
        ("总统", &["zong2", "tong3"]),
        ("洗脸", &["xi2", "lian3"]),
        ("管理", &["guan2", "li3"]),
        ("演讲", &["yan2", "jiang3"]),
        ("保险", &["bao2", "xian3"]),
        ("草稿", &["cao2", "gao3"]),
        ("小马", &["xiao2", "ma3"]),
        ("老马", &["lao2", "ma3"]),
        ("买米", &["mai2", "mi3"]),
        ("我很好", &["wo3", "hen2", "hao3"]),
        ("你也好", &["ni3", "ye2", "hao3"]),
        ("很好，可以", &["hen2", "hao3", "ke2", "yi3"]),
        ("水果，草稿纸", &["shui2", "guo3", "cao2", "gao2", "zhi3"]),
        ("小雨伞，展览馆", &["xiao3", "yu2", "san3", "zhan2", "lan2", "guan3"]),
    ];
    for &(inp, exp) in cat5 {
        suite.check_pinyin("sandhi_33", inp, exp);
    }

    // =========================================================================
    // Category 6: Erhua vs NON-erhua (50 cases)
    // =========================================================================
    let cat6_erhua: &[(&str, &[&str])] = &[
        ("一点儿", &["yi4", "dian3", "er5"]),
        ("花儿", &["hua1", "er5"]),
        ("玩儿", &["wan2", "er5"]),
        ("哪儿", &["na3", "er5"]),
        ("这儿", &["zhe4", "er5"]),
        ("那儿", &["na4", "er5"]),
        ("事儿", &["shi4", "er5"]),
        ("门儿", &["men2", "er5"]),
        ("一会儿", &["yi2", "hui4", "er5"]),
        ("小孩儿", &["xiao3", "hai2", "er5"]),
        ("鸟儿", &["niao3", "er5"]),
        ("歌儿", &["ge1", "er5"]),
        ("画儿", &["hua4", "er5"]),
        ("味儿", &["wei4", "er5"]),
        ("劲儿", &["jin4", "er5"]),
        ("聊天儿", &["liao2", "tian1", "er5"]),
        ("慢慢儿", &["man4", "man4", "er5"]),
        ("一块儿", &["yi2", "kuai4", "er5"]),
        ("没门儿", &["mei2", "men2", "er5"]),
        ("有空儿", &["you3", "kong4", "er5"]),
        ("宝贝儿", &["bao3", "bei4", "er5"]),
        ("大伙儿", &["da4", "huo3", "er5"]),
        ("老头儿", &["lao3", "tou2", "er5"]),
        ("胡同儿", &["hu2", "tong4", "er5"]),
        ("拐弯儿", &["guai3", "wan1", "er5"]),
        ("差点儿", &["cha4", "dian3", "er5"]),
        ("有点儿", &["you2", "dian3", "er5"]),
        ("快点儿", &["kuai4", "dian3", "er5"]),
        ("这边儿", &["zhe4", "bian1", "er5"]),
        ("那边儿", &["na4", "bian1", "er5"]),
    ];
    for &(inp, exp) in cat6_erhua {
        let out = fe.frontend(inp);
        assert_zh_l1_1_invariants(inp, &out);
        let exp_s: Vec<String> = exp.iter().map(|s| s.to_string()).collect();
        let has_er5_sym = out.symbols.len() >= 2
            && out.symbols[out.symbols.len() - 2] == "er"
            && out.tones[out.tones.len() - 2] == 5;
        if out.pinyin == exp_s && has_er5_sym {
            suite.passed += 1;
        } else {
            suite.failures.push(format!(
                "[erhua] {inp:?}: expected {exp_s:?} + (er,5), got pinyin={:?} syms={:?} tones={:?}",
                out.pinyin, out.symbols, out.tones
            ));
        }
    }

    let cat6_non_erhua: &[(&str, &[&str])] = &[
        ("儿童", &["er2", "tong2"]),
        ("女儿", &["nu:3", "er2"]),
        ("儿子", &["er2", "zi5"]),
        ("孤儿", &["gu1", "er2"]),
        ("胎儿", &["tai1", "er2"]),
        ("婴儿", &["ying1", "er2"]),
        ("幼儿", &["you4", "er2"]),
        ("少儿", &["shao4", "er2"]),
        ("健儿", &["jian4", "er2"]),
        ("男儿", &["nan2", "er2"]),
        ("儿女", &["er2", "nu:3"]),
        ("儿歌", &["er2", "ge1"]),
        ("儿科", &["er2", "ke1"]),
        ("儿戏", &["er2", "xi4"]),
        ("宠儿", &["chong3", "er2"]),
        ("育儿", &["yu4", "er2"]),
        ("儿童节", &["er2", "tong2", "jie2"]),
        ("孤儿院", &["gu1", "er2", "yuan4"]),
        ("幼儿园", &["you4", "er2", "yuan2"]),
        ("托儿所", &["tuo1", "er2", "suo3"]),
    ];
    for &(inp, exp) in cat6_non_erhua {
        suite.check_pinyin("non_erhua", inp, exp);
    }

    // =========================================================================
    // Category 7: Text Normalization, English, & Traditional Chinese (80 cases)
    // =========================================================================
    let cat7_exact: &[(&str, &[&str])] = &[
        // Dates (5)
        ("2026-12-28", &["er4", "ling2", "er4", "liu4", "nian2", "shi2", "er4", "yue4", "er4", "shi2", "ba1", "ri4"]),
        ("2026/11/23", &["er4", "ling2", "er4", "liu4", "nian2", "shi2", "yi1", "yue4", "er4", "shi2", "san1", "ri4"]),
        ("2026-01-05", &["er4", "ling2", "er4", "liu4", "nian2", "yi1", "yue4", "wu3", "ri4"]),
        ("2026.05.01", &["er4", "ling2", "er4", "liu4", "nian2", "wu3", "yue4", "yi1", "ri4"]),
        ("2026年", &["er4", "ling2", "er4", "liu4", "nian2"]),
        // Clock times (6)
        ("14:30:05", &["shi2", "si4", "dian3", "san1", "shi2", "fen1", "ling2", "wu2", "miao3"]),
        ("09:05", &["jiu2", "dian3", "ling2", "wu3", "fen1"]),
        ("08:00", &["ba1", "dian2", "zheng3"]),
        ("14:30", &["shi2", "si4", "dian3", "san1", "shi2", "fen1"]),
        ("00:05", &["ling2", "dian3", "ling2", "wu3", "fen1"]),
        ("23:59", &["er4", "shi2", "san1", "dian2", "wu3", "shi2", "jiu3", "fen1"]),
        // Ratios & fractions (8)
        ("3:2", &["san1", "bi3", "er4"]),
        ("16:9", &["shi2", "liu4", "bi2", "jiu3"]),
        ("4:3", &["si4", "bi3", "san1"]),
        ("2:1", &["er4", "bi3", "yi1"]),
        ("3/4", &["si4", "fen1", "zhi1", "san1"]),
        ("1/2", &["er4", "fen1", "zhi1", "yi1"]),
        ("2/3", &["san1", "fen1", "zhi1", "er4"]),
        ("5/8", &["ba1", "fen1", "zhi1", "wu3"]),
        // Temperatures (4)
        ("-5.5℃", &["ling2", "xia4", "wu2", "dian3", "wu3", "she4", "shi4", "du4"]),
        ("36.5℃", &["san1", "shi2", "liu4", "dian3", "wu3", "she4", "shi4", "du4"]),
        ("0°C", &["ling2", "she4", "shi4", "du4"]),
        ("-10°C", &["ling2", "xia4", "shi2", "she4", "shi4", "du4"]),
        // Currency (6)
        ("¥199.50", &["yi4", "bai2", "jiu3", "shi2", "jiu2", "dian3", "wu3", "yuan2"]),
        ("￥199.50", &["yi4", "bai2", "jiu3", "shi2", "jiu2", "dian3", "wu3", "yuan2"]),
        ("$9.9", &["jiu2", "dian3", "jiu3", "mei3", "yuan2"]),
        ("€100", &["yi4", "bai3", "ou1", "yuan2"]),
        ("-¥50", &["fu4", "wu3", "shi2", "yuan2"]),
        ("£20", &["er4", "shi2", "ying1", "bang4"]),
        // Percent (4)
        ("100%", &["bai3", "fen1", "zhi1", "yi4", "bai3"]),
        ("12.5%", &["bai3", "fen1", "zhi1", "shi2", "er4", "dian3", "wu3"]),
        ("-3.2%", &["fu4", "bai3", "fen1", "zhi1", "san1", "dian3", "er4"]),
        ("-12.5%", &["fu4", "bai3", "fen1", "zhi1", "shi2", "er4", "dian3", "wu3"]),
        // Units (10)
        ("50km", &["wu3", "shi2", "qian1", "mi3"]),
        ("10kg", &["shi2", "qian1", "ke4"]),
        ("25ms", &["er4", "shi2", "wu3", "hao2", "miao3"]),
        ("3.5GHz", &["san1", "dian3", "wu3", "ji2", "he4", "zi1"]),
        ("512MB", &["wu2", "bai3", "yi1", "shi2", "er4", "zhao4", "zi4", "jie2"]),
        ("100km/h", &["yi4", "bai3", "qian1", "mi2", "mei2", "xiao3", "shi2"]),
        ("100cm", &["yi4", "bai3", "li2", "mi3"]),
        ("5mm", &["wu3", "hao2", "mi3"]),
        ("20GB", &["er4", "shi2", "ji2", "zi4", "jie2"]),
        ("500ml", &["wu2", "bai3", "hao2", "sheng1"]),
        // Phone / serial (2)
        ("010-12345678", &["ling2", "yao1", "ling2", "yao1", "er4", "san1", "si4", "wu3", "liu4", "qi1", "ba1"]),
        ("400-800-1234", &["si4", "ling2", "ling2", "ba1", "ling2", "ling2", "yao1", "er4", "san1", "si4"]),
        // Negatives, decimals, large numbers, fullwidth (7)
        ("-42", &["fu4", "si4", "shi2", "er4"]),
        ("3.14", &["san1", "dian3", "yi1", "si4"]),
        ("10000", &["yi2", "wan4"]),
        ("100000000", &["yi2", "yi4"]),
        ("101", &["yi4", "bai3", "ling2", "yi1"]),
        ("110", &["yi4", "bai3", "yi1", "shi2"]),
        ("１２３％", &["bai3", "fen1", "zhi1", "yi4", "bai3", "er4", "shi2", "san1"]),
        // Traditional Chinese (10)
        ("臺灣", &["tai2", "wan1"]),
        ("閱讀", &["yue4", "du2"]),
        ("電話", &["dian4", "hua4"]),
        ("軟體", &["ruan2", "ti3"]),
        ("電腦", &["dian4", "nao3"]),
        ("圖書館", &["tu2", "shu1", "guan3"]),
        ("繁體中文", &["fan2", "ti3", "zhong1", "wen2"]),
        ("專業", &["zhuan1", "ye4"]),
        ("一目瞭然", &["yi2", "mu4", "liao3", "ran2"]),
        ("頭髮", &["tou2", "fa4"]),
    ];
    for &(inp, exp) in cat7_exact {
        suite.check_pinyin("tn", inp, exp);
    }

    // English acronyms, loanwords, and letters (18 cases -> total Category 7 = 80)
    for tok in [
        "App", "iOS", "Wi-Fi", "AI", "CPU", "API", "GPU", "USB", "PDF", "5G", "4G", "VIP", "CEO",
        "Python", "Rust", "Flutter", "A", "Z",
    ] {
        suite.check_non_empty_no_unk("english", tok);
    }

    // =========================================================================
    // Category 8: Sentence splitter, mixed paragraphs, edge inputs & invariants (50 cases)
    // =========================================================================
    // Mixed sentences with TN + polyphones + sandhi + English (20 cases)
    let cat8_mixed: &[(&str, &[&str])] = &[
        ("打开App连接Wi-Fi", &["da3", "kai1", "ai4", "pu5", "lian2", "jie1", "wai1", "fai1"]),
        ("支持5G网络", &["zhi1", "chi2", "wu3", "ji4", "wang3", "luo4"]),
        ("他今天星期一去银行", &["xing1", "qi1", "yi1", "qu4", "yin2", "hang2"]),
        ("这本小说一共有一行人", &["yi4", "xing2", "ren2"]),
        ("纸上写了一行字", &["yi4", "hang2", "zi4"]),
        ("这个问题不一般", &["bu2", "yi4", "ban1"]),
        ("我们俩不一样", &["bu4", "yi2", "yang4"]),
        ("明天不一定下雨", &["bu4", "yi2", "ding4"]),
        ("请问你是不是老师", &["shi4", "bu5", "shi4"]),
        ("太黑了我看不见", &["kan4", "bu5", "jian4"]),
        ("我们去展览馆看展", &["zhan2", "lan2", "guan3"]),
        ("它只是一只纸老虎", &["zhi3", "lao2", "hu3"]),
        ("花园里开满花儿", &["hua1", "er5"]),
        ("儿童节快乐", &["er2", "tong2", "jie2", "kuai4", "le4"]),
        ("他获得了冠军", &["huo4", "de2"]),
        ("这片土地很肥沃", &["tu3", "di4"]),
        ("电子和原子", &["dian4", "zi3", "he2", "yuan2", "zi3"]),
        ("我买了一点儿东西", &["yi4", "dian3", "er5", "dong1", "xi5"]),
        ("今天温度-5.5℃", &["ling2", "xia4", "wu2", "dian3", "wu3", "she4", "shi4", "du4"]),
        ("手机号码13800138000", &["yao1", "san1", "ba1", "ling2", "ling2", "yao1", "san1", "ba1", "ling2", "ling2", "ling2"]),
    ];
    for &(inp, sub) in cat8_mixed {
        suite.check_pinyin_contains("mixed", inp, sub);
    }

    // Empty, whitespace, pure punctuation -> empty output (10 cases)
    for empty_inp in [
        "",
        "   ",
        "\t\n\r",
        "。。。",
        "！？，、",
        "……",
        "——",
        "“”「」",
        "()[]《》",
        ".,!?;:",
    ] {
        let out = fe.frontend(empty_inp);
        assert_zh_l1_1_invariants(empty_inp, &out);
        if out.symbols.is_empty() && out.tones.is_empty() && out.pinyin.is_empty() {
            suite.passed += 1;
        } else {
            suite
                .failures
                .push(format!("[empty] {empty_inp:?}: expected empty, got {out:?}"));
        }
    }

    // Punctuation symbol framing & breaks (10 cases)
    let punct_checks: &[(&str, &str)] = &[
        ("你好！", "!"),
        ("你好？", "?"),
        ("你好。", "."),
        ("你好，世界。", ","),
        ("等等……", "…"),
        ("等等...", "…"),
        ("北京——上海", "—"),
        ("苹果；香蕉", "#2"),
        ("第一：出发", "#2"),
        ("红、黄、蓝", "#2"),
    ];
    for &(inp, expected_sym) in punct_checks {
        let out = fe.frontend(inp);
        assert_zh_l1_1_invariants(inp, &out);
        if out.symbols.iter().any(|s| s == expected_sym) {
            suite.passed += 1;
        } else {
            suite.failures.push(format!(
                "[punct] {inp:?}: expected symbol {expected_sym:?} in {:?}",
                out.symbols
            ));
        }
    }

    // Sentence splitter cases (10 cases)
    let split_checks: &[(&str, usize, usize)] = &[
        ("你好！今天天气真好。我们去散步吧？", 100, 3),
        ("他说：“今天真开心！”然后就走了。", 100, 2),
        ("她问：「你去吗？」我点了点头。", 100, 2),
        ("等等……你确定吗？！", 100, 2),
        ("价格是3.14元。好便宜！", 100, 2),
        ("第一句。\n第二句！\n第三句？", 100, 3),
        ("Hello! How are you?", 100, 2),
        ("今天早上我们去了公园，看到了很多盛开的花朵，还有许多孩子在草地上奔跑，大家都很开心。", 20, 3),
        ("   \n\t  ", 100, 0),
        ("这是一个很短的句子", 100, 1),
    ];
    for &(inp, max_c, expected_len) in split_checks {
        let sents = fe.split_sentences(inp, max_c);
        // Also verify frontend_sentences invariants on every split chunk
        for fo in fe.frontend_sentences(inp, max_c) {
            assert_zh_l1_1_invariants(inp, &fo);
        }
        if sents.len() == expected_len {
            suite.passed += 1;
        } else {
            suite.failures.push(format!(
                "[splitter] {inp:?} (max={max_c}): expected {expected_len} chunks, got {}: {sents:?}",
                sents.len()
            ));
        }
    }

    eprintln!(
        "Adversarial Mandarin suite: {}/{} passed ({} failed)",
        suite.passed,
        suite.passed + suite.failures.len(),
        suite.failures.len()
    );
    assert!(
        suite.failures.is_empty(),
        "Adversarial suite had {} failures:\n{}",
        suite.failures.len(),
        suite.failures.join("\n")
    );
    assert_eq!(suite.passed, 500, "expected exactly 500 adversarial cases");
}

#[test]
fn cli_batch_jsonl_zero_skew() {
    let fe = ZhFrontend::new();
    let bin = env!("CARGO_BIN_EXE_zh-frontend");

    let samples = [
        "一行人走过银行门口。",
        "纸上写了一行字。",
        "这个问题不一般，和以前不一样。",
        "请问你是不是看不见？",
        "礼拜一去展览馆看纸老虎。",
        "我买好酒，你也买雨伞。",
        "花儿真香，儿童很开心。",
        "2026-12-28 14:30:05 气温-5.5℃，售价¥199.50，折扣12.5%。",
        "请拨打13800138000或010-12345678。",
        "用iOS打开App连接Wi-Fi和5G，查看PDF和API文档。",
        "臺灣圖書館的繁體中文閱讀體驗很專業。",
        "获得土地了解着火过去头发电子原子哪里。",
        "东西妈妈喜欢桌子朋友我的去了看着好吗我们。",
        "   。。。！！！   ",
        "3:2和3/4以及50km和100km/h。",
    ];

    // Feed half as raw UTF-8 lines, half as JSON {"text": ...} lines
    let mut stdin_buf = String::new();
    for (idx, &s) in samples.iter().enumerate() {
        if idx % 2 == 0 {
            stdin_buf.push_str(s);
        } else {
            stdin_buf.push_str(&serde_json::json!({ "text": s }).to_string());
        }
        stdin_buf.push('\n');
    }

    let mut child = Command::new(bin)
        .arg("--batch-jsonl")
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .spawn()
        .expect("spawn zh-frontend");

    child
        .stdin
        .take()
        .unwrap()
        .write_all(stdin_buf.as_bytes())
        .expect("write stdin");

    let output = child.wait_with_output().expect("wait zh-frontend");
    assert!(output.status.success(), "zh-frontend exited with {:?}", output.status);

    let stdout_str = String::from_utf8(output.stdout).expect("utf8 stdout");
    let lines: Vec<&str> = stdout_str.lines().collect();
    assert_eq!(lines.len(), samples.len(), "output line count mismatch");

    for (idx, (&s, &line)) in samples.iter().zip(lines.iter()).enumerate() {
        let cli_out: FrontendOutput =
            serde_json::from_str(line).unwrap_or_else(|e| panic!("bad JSON on line {idx}: {e}"));
        let lib_out = fe.frontend(s);
        assert_eq!(
            cli_out, lib_out,
            "train-inference skew detected on sample {idx} ({s:?})"
        );
    }
}
