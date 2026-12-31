use zh_frontend::{
    align_durations, align_sentence_durations, offset_spans, FrontendOutput, TextSpan,
    TimedSegment, ZhFrontend,
};

fn slice_by_char_and_verify_utf16(text: &str, seg: &TimedSegment) -> String {
    let chars: Vec<char> = text.chars().collect();
    assert!(
        seg.char_start <= seg.char_end && seg.char_end <= chars.len(),
        "invalid char span {}..{} for {text:?}",
        seg.char_start,
        seg.char_end
    );
    let expected_utf16_start: usize = chars[..seg.char_start].iter().map(|c| c.len_utf16()).sum();
    let expected_utf16_end: usize = chars[..seg.char_end].iter().map(|c| c.len_utf16()).sum();
    assert_eq!(
        seg.utf16_start, expected_utf16_start,
        "utf16_start mismatch for {:?} in {text:?}",
        seg.text
    );
    assert_eq!(
        seg.utf16_end, expected_utf16_end,
        "utf16_end mismatch for {:?} in {text:?}",
        seg.text
    );
    let sliced: String = chars[seg.char_start..seg.char_end].iter().collect();
    assert_eq!(seg.text, sliced, "segment text mismatch in {text:?}");
    sliced
}

fn assert_monotonic_and_bounded(segments: &[TimedSegment], total_audio_ms: u32) {
    for (idx, seg) in segments.iter().enumerate() {
        assert!(
            seg.start_ms <= seg.end_ms,
            "segment {idx} has start_ms {} > end_ms {}",
            seg.start_ms,
            seg.end_ms
        );
        assert!(
            seg.end_ms <= total_audio_ms,
            "segment {idx} end_ms {} exceeds total_audio_ms {total_audio_ms}",
            seg.end_ms
        );
        if idx > 0 {
            assert!(
                segments[idx - 1].end_ms <= seg.start_ms,
                "segments {prev} and {idx} overlap: {} > {}",
                segments[idx - 1].end_ms,
                seg.start_ms,
                prev = idx - 1
            );
        }
    }
}

#[test]
fn single_sentence_cjk_punctuation_and_exact_ms_math() {
    let fe = ZhFrontend::new();
    let text = "你好，世界！";
    let out = fe.frontend(text);

    assert_eq!(out.symbol_spans.len(), out.symbols.len());
    assert_eq!(out.symbol_spans[0], None);
    assert_eq!(*out.symbol_spans.last().unwrap(), None);

    for (sym, span) in out.symbols.iter().zip(out.symbol_spans.iter()) {
        if matches!(sym.as_str(), "<bos>" | "<eos>" | "#1" | "#2") {
            assert_eq!(*span, None, "non-spoken symbol {sym:?} must have None span");
        } else {
            assert!(span.is_some(), "spoken symbol {sym:?} must have Some span");
        }
    }

    let durations = vec![3usize; out.symbols.len()];
    let segments = align_durations(text, &out.symbol_spans, &durations, 24_000, 240)
        .expect("align_durations succeeds");
    let total_ms = (durations.iter().sum::<usize>() * 10) as u32;
    assert_monotonic_and_bounded(&segments, total_ms);

    let texts: Vec<&str> = segments.iter().map(|s| s.text.as_str()).collect();
    assert_eq!(texts, vec!["你", "好", "，", "世", "界", "！"]);

    assert_eq!(segments[0].start_ms, 30);
    assert_eq!(segments[0].end_ms, 90);
    assert_eq!(segments[1].start_ms, 90);
    assert_eq!(segments[1].end_ms, 150);
    assert_eq!(segments[2].start_ms, 150);
    assert_eq!(segments[2].end_ms, 180);

    for seg in &segments {
        slice_by_char_and_verify_utf16(text, seg);
    }

    assert!(align_durations(text, &out.symbol_spans, &durations[..1], 24_000, 240).is_err());
    assert!(align_durations(text, &out.symbol_spans, &durations, 0, 240).is_err());
    assert!(align_durations(text, &out.symbol_spans, &durations, 24_000, 0).is_err());

    let json = serde_json::to_string(&out).expect("serialize FrontendOutput");
    let decoded: FrontendOutput = serde_json::from_str(&json).expect("deserialize FrontendOutput");
    assert_eq!(decoded, out);

    let legacy_json = serde_json::json!({
        "symbols": out.symbols,
        "tones": out.tones,
        "pinyin": out.pinyin,
    })
    .to_string();
    let legacy: FrontendOutput =
        serde_json::from_str(&legacy_json).expect("deserialize legacy FrontendOutput");
    assert!(legacy.symbol_spans.is_empty());
}

#[test]
fn expanded_tn_tokens_merge_into_single_original_segments() {
    let fe = ZhFrontend::new();

    let text1 = "2026年12月28日下午3点半";
    let out1 = fe.frontend(text1);
    let durs1 = vec![2usize; out1.symbols.len()];
    let segs1 = align_durations(text1, &out1.symbol_spans, &durs1, 24_000, 240).unwrap();
    let texts1: Vec<&str> = segs1.iter().map(|s| s.text.as_str()).collect();
    assert_eq!(
        texts1,
        vec!["2026", "年", "12", "月", "28", "日", "下", "午", "3", "点", "半"]
    );
    for seg in &segs1 {
        slice_by_char_and_verify_utf16(text1, seg);
    }

    let text2 = "涨幅18.5%";
    let out2 = fe.frontend(text2);
    let durs2 = vec![4usize; out2.symbols.len()];
    let segs2 = align_durations(text2, &out2.symbol_spans, &durs2, 24_000, 240).unwrap();
    let texts2: Vec<&str> = segs2.iter().map(|s| s.text.as_str()).collect();
    assert_eq!(texts2, vec!["涨", "幅", "18.5%"]);
    for seg in &segs2 {
        slice_by_char_and_verify_utf16(text2, seg);
    }

    let text3 = "2026-12-28 14:30:05 售价¥199.50，距离50km，使用AI。";
    let out3 = fe.frontend(text3);
    let durs3 = vec![3usize; out3.symbols.len()];
    let segs3 = align_durations(text3, &out3.symbol_spans, &durs3, 24_000, 240).unwrap();
    let texts3: Vec<&str> = segs3.iter().map(|s| s.text.as_str()).collect();
    assert!(texts3.contains(&"2026-12-28"), "got {texts3:?}");
    assert!(texts3.contains(&"14:30:05"), "got {texts3:?}");
    assert!(texts3.contains(&"¥199.50"), "got {texts3:?}");
    assert!(texts3.contains(&"50km"), "got {texts3:?}");
    assert!(texts3.contains(&"AI"), "got {texts3:?}");
    assert_eq!(
        texts3.iter().filter(|&&t| t == "2026-12-28").count(),
        1,
        "date must be one merged segment: {texts3:?}"
    );
    assert_eq!(
        texts3.iter().filter(|&&t| t == "14:30:05").count(),
        1,
        "time must be one merged segment: {texts3:?}"
    );
    for seg in &segs3 {
        slice_by_char_and_verify_utf16(text3, seg);
    }
}

#[test]
fn traditional_chinese_opencc_preserves_original_substrings() {
    let fe = ZhFrontend::new();
    let text = "繁體中文";
    let out = fe.frontend(text);
    let durs = vec![2usize; out.symbols.len()];
    let segs = align_durations(text, &out.symbol_spans, &durs, 24_000, 240).unwrap();
    let texts: Vec<&str> = segs.iter().map(|s| s.text.as_str()).collect();
    assert_eq!(texts, vec!["繁", "體", "中", "文"]);
    for seg in &segs {
        slice_by_char_and_verify_utf16(text, seg);
    }
}

#[test]
fn emoji_non_bmp_prefix_tracks_utf16_and_char_offsets_separately() {
    let fe = ZhFrontend::new();
    let text = "😀你好！";
    let out = fe.frontend(text);
    let durs = vec![2usize; out.symbols.len()];
    let segs = align_durations(text, &out.symbol_spans, &durs, 24_000, 240).unwrap();

    assert_eq!(segs.len(), 3);
    assert_eq!(segs[0].text, "你");
    assert_eq!((segs[0].char_start, segs[0].char_end), (1, 2));
    assert_eq!((segs[0].utf16_start, segs[0].utf16_end), (2, 3));

    assert_eq!(segs[1].text, "好");
    assert_eq!((segs[1].char_start, segs[1].char_end), (2, 3));
    assert_eq!((segs[1].utf16_start, segs[1].utf16_end), (3, 4));

    assert_eq!(segs[2].text, "！");
    assert_eq!((segs[2].char_start, segs[2].char_end), (3, 4));
    assert_eq!((segs[2].utf16_start, segs[2].utf16_end), (4, 5));

    for seg in &segs {
        slice_by_char_and_verify_utf16(text, seg);
    }
}

#[test]
fn multi_sentence_paragraph_alignment_and_offset_spans() {
    let fe = ZhFrontend::new();
    let paragraph = "  😀他说：“今天涨幅18.5%！”\n然后去了公园，看到了很多盛开的花朵，还有许多孩子在草地上奔跑，大家都很开心。";
    let sent_outputs = fe.frontend_sentences(paragraph, 20);
    assert!(
        sent_outputs.len() >= 3,
        "expected >= 3 split sentences, got {}",
        sent_outputs.len()
    );

    let durs_per_sent: Vec<Vec<usize>> = sent_outputs
        .iter()
        .map(|fo| vec![3usize; fo.symbols.len()])
        .collect();
    let pairs: Vec<(&[Option<TextSpan>], &[usize])> = sent_outputs
        .iter()
        .zip(durs_per_sent.iter())
        .map(|(fo, d)| (fo.symbol_spans.as_slice(), d.as_slice()))
        .collect();

    let total_frames: usize = durs_per_sent.iter().flatten().sum();
    let total_ms = (total_frames * 10) as u32;
    let segments = align_sentence_durations(paragraph, &pairs, 24_000, 240)
        .expect("align_sentence_durations succeeds");
    assert_monotonic_and_bounded(&segments, total_ms);

    assert!(segments.iter().any(|s| s.text == "18.5%"));
    assert!(segments.iter().any(|s| s.text == "开"));
    assert!(segments.iter().any(|s| s.text == "。"));

    for seg in &segments {
        slice_by_char_and_verify_utf16(paragraph, seg);
    }

    let mut fo = fe.frontend("你好");
    let mut manual = fo.symbol_spans.clone();
    fo.offset_spans(5, 7);
    offset_spans(&mut manual, 5, 7);
    assert_eq!(fo.symbol_spans, manual);
    let first_some = fo.symbol_spans.iter().flatten().next().unwrap();
    assert_eq!(
        *first_some,
        TextSpan {
            char_start: 5,
            char_end: 6,
            utf16_start: 7,
            utf16_end: 8,
        }
    );
}
