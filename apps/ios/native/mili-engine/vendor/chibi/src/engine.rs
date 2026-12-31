use std::alloc::{Layout, alloc, dealloc};
use std::fs;
use std::mem::ManuallyDrop;
use std::path::Path;
use std::ptr::NonNull;

use chibi_tts::model::{Model as TtsModel, Options as TtsOptions};
use chibi_yomi::model::Model as YomiModel;
use chibi_yomi::words::Words;
use serde::{Deserialize, Serialize};
use unicode_normalization::UnicodeNormalization;

use crate::frontend::{
    Frontend, ModelInput, TrackedText, finished, finished_tracked, nfkc_tracked, sentences,
    sentences_tracked, shorter, shorter_tracked,
};
use crate::wav::{encode_pcm16_mono_wav, limit_peak};

struct AlignedBytes {
    ptr: NonNull<u8>,
    len: usize,
    layout: Layout,
}

unsafe impl Send for AlignedBytes {}
unsafe impl Sync for AlignedBytes {}

impl AlignedBytes {
    const ALIGN: usize = 32;

    fn from_file(path: &Path) -> Result<Self, EngineError> {
        let data = fs::read(path)
            .map_err(|e| EngineError::io(format!("failed to read {}: {e}", path.display())))?;
        Self::from_slice(&data)
    }

    fn from_slice(data: &[u8]) -> Result<Self, EngineError> {
        let alloc_size = data.len().max(1);
        let layout = Layout::from_size_align(alloc_size, Self::ALIGN)
            .map_err(|e| EngineError::io(format!("invalid allocation layout: {e}")))?;
        let raw = unsafe { alloc(layout) };
        let ptr = NonNull::new(raw)
            .ok_or_else(|| EngineError::io(format!("out of memory allocating {alloc_size} bytes")))?;
        if !data.is_empty() {
            unsafe {
                std::ptr::copy_nonoverlapping(data.as_ptr(), ptr.as_ptr(), data.len());
            }
        }
        Ok(Self {
            ptr,
            len: data.len(),
            layout,
        })
    }

    unsafe fn as_static_slice(&self) -> &'static [u8] {
        unsafe { std::slice::from_raw_parts(self.ptr.as_ptr(), self.len) }
    }
}

impl Drop for AlignedBytes {
    fn drop(&mut self) {
        unsafe {
            dealloc(self.ptr.as_ptr(), self.layout);
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
#[repr(i32)]
pub enum ErrorCode {
    InvalidArgument = 1,
    IoOrModelLoad = 2,
    Synthesis = 3,
    InternalPanic = 4,
}

#[derive(Clone, Debug)]
pub struct EngineError {
    pub code: ErrorCode,
    pub message: String,
}

impl EngineError {
    pub fn invalid_arg(message: impl Into<String>) -> Self {
        Self {
            code: ErrorCode::InvalidArgument,
            message: message.into(),
        }
    }

    pub fn io(message: impl Into<String>) -> Self {
        Self {
            code: ErrorCode::IoOrModelLoad,
            message: message.into(),
        }
    }

    pub fn synthesis(message: impl Into<String>) -> Self {
        Self {
            code: ErrorCode::Synthesis,
            message: message.into(),
        }
    }
}

impl std::fmt::Display for EngineError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.write_str(&self.message)
    }
}

impl std::error::Error for EngineError {}

#[derive(Clone, Copy, Debug)]
pub struct SynthesisParams<'a> {
    pub voice: Option<&'a str>,
    pub speed: f32,
    pub pitch_shift: f32,
    pub seed: u32,
}

impl Default for SynthesisParams<'_> {
    fn default() -> Self {
        Self {
            voice: None,
            speed: 1.0,
            pitch_shift: 0.0,
            seed: 0,
        }
    }
}

/// Frame-accurate timestamp mapped back to UTF-16 code-unit offsets in the original text.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct TimingSpan {
    pub utf16_start: u32,
    pub utf16_end: u32,
    pub start_ms: u32,
    pub end_ms: u32,
    pub text: String,
}

/// Caller-supplied span linking a contiguous range of layer-1 symbols `[symbol_start, symbol_end)`
/// to UTF-16 code-unit offsets `[utf16_start, utf16_end)` in the caller's original text.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct Layer1Span {
    #[serde(alias = "symbolStart")]
    pub symbol_start: usize,
    #[serde(alias = "symbolEnd")]
    pub symbol_end: usize,
    #[serde(alias = "utf16Start")]
    pub utf16_start: u32,
    #[serde(alias = "utf16End")]
    pub utf16_end: u32,
    pub text: String,
}

/// Complete WAV output paired with exact duration and frame-accurate timing spans.
#[derive(Clone, Debug)]
pub struct SynthesisOutput {
    pub wav: Vec<u8>,
    pub sample_rate: u32,
    pub duration_ms: u32,
    pub timings: Vec<TimingSpan>,
}

/// Exact integer conversion from a global cumulative frame index to milliseconds (rounded to nearest ms).
pub fn frame_to_ms(frame: usize, hop: usize, sample_rate: u32) -> u32 {
    if sample_rate == 0 {
        return 0;
    }
    let sr = sample_rate as u64;
    (((frame as u64) * (hop as u64) * 1000 + (sr / 2)) / sr) as u32
}

struct OriginalTextIndex<'a> {
    original: &'a str,
    chars: Vec<char>,
    utf16_starts: Vec<u32>,
    byte_starts: Vec<usize>,
}

impl<'a> OriginalTextIndex<'a> {
    fn new(original: &'a str) -> Self {
        let cap = original.chars().count();
        let mut chars = Vec::with_capacity(cap);
        let mut utf16_starts = Vec::with_capacity(cap + 1);
        let mut byte_starts = Vec::with_capacity(cap + 1);
        let mut u16_pos: u32 = 0;
        for (byte_idx, ch) in original.char_indices() {
            chars.push(ch);
            utf16_starts.push(u16_pos);
            byte_starts.push(byte_idx);
            u16_pos += ch.len_utf16() as u32;
        }
        utf16_starts.push(u16_pos);
        byte_starts.push(original.len());
        Self {
            original,
            chars,
            utf16_starts,
            byte_starts,
        }
    }

    fn char_idx_at_utf16(&self, u16_offset: u32) -> Option<usize> {
        self.utf16_starts.binary_search(&u16_offset).ok()
    }

    fn slice_chars(&self, c_start: usize, c_end: usize) -> &'a str {
        &self.original[self.byte_starts[c_start]..self.byte_starts[c_end]]
    }

    fn utf16_range(&self, c_start: usize, c_end: usize) -> (u32, u32) {
        (self.utf16_starts[c_start], self.utf16_starts[c_end])
    }
}

fn is_absorbable_char(c: char) -> bool {
    c.is_alphanumeric()
}

struct RawSpan {
    c_start: usize,
    c_end: usize,
    f_start: usize,
    f_end: usize,
}

fn absorb_adjacent_unemitted_spoken_chars(
    spans: &mut [RawSpan],
    chars: &[char],
    utt_c_start: usize,
    utt_c_end: usize,
) {
    for i in 0..spans.len() {
        let limit = if i + 1 < spans.len() {
            spans[i + 1].c_start
        } else {
            utt_c_end
        };
        while spans[i].c_end < limit && is_absorbable_char(chars[spans[i].c_end]) {
            spans[i].c_end += 1;
        }
    }

    for i in 0..spans.len() {
        let floor = if i > 0 {
            spans[i - 1].c_end
        } else {
            utt_c_start
        };
        while spans[i].c_start > floor && is_absorbable_char(chars[spans[i].c_start - 1]) {
            spans[i].c_start -= 1;
        }
    }
}

struct TrackedMora {
    sym_start: usize,
    sym_end: usize,
    utf16_span: Option<(u32, u32)>,
}

struct TrackedUtterance {
    input: ModelInput,
    moras: Vec<TrackedMora>,
    utt_utf16_span: Option<(u32, u32)>,
}

pub struct ChibiEngine {
    tts: ManuallyDrop<TtsModel<'static>>,
    yomi: ManuallyDrop<Option<YomiModel<'static>>>,
    words: Words,
    frontend: Frontend,
    zh_frontend: Option<zh_frontend::ZhFrontend>,
    mili_yomi_zh: Option<zh_frontend::MiliYomiZh>,
    tts_bytes: ManuallyDrop<AlignedBytes>,
    yomi_bytes: ManuallyDrop<Option<AlignedBytes>>,
}

impl Drop for ChibiEngine {
    fn drop(&mut self) {
        unsafe {
            ManuallyDrop::drop(&mut self.tts);
            ManuallyDrop::drop(&mut self.yomi);
            ManuallyDrop::drop(&mut self.tts_bytes);
            ManuallyDrop::drop(&mut self.yomi_bytes);
        }
    }
}

const _: () = {
    const fn assert_send_sync<T: Send + Sync>() {}
    assert_send_sync::<ChibiEngine>();
};

impl ChibiEngine {
    pub fn from_paths(
        tts_gguf_path: &Path,
        yomi_gguf_path: &Path,
        words_tsv_path: Option<&Path>,
    ) -> Result<Self, EngineError> {
        Self::from_paths_optional(tts_gguf_path, Some(yomi_gguf_path), words_tsv_path)
    }

    pub fn from_paths_optional(
        tts_gguf_path: &Path,
        yomi_gguf_path: Option<&Path>,
        words_tsv_path: Option<&Path>,
    ) -> Result<Self, EngineError> {
        let tts_bytes = AlignedBytes::from_file(tts_gguf_path)?;
        let tts_slice = unsafe { tts_bytes.as_static_slice() };
        let tts_gguf = chibi_core::gguf::read(tts_slice).map_err(|e| {
            EngineError::io(format!(
                "invalid TTS GGUF {}: {e}",
                tts_gguf_path.display()
            ))
        })?;
        let tts = TtsModel::new(&tts_gguf)
            .map_err(|e| EngineError::io(format!("failed to load TTS model: {e}")))?;

        let (yomi, yomi_bytes) = match yomi_gguf_path {
            Some(path) => {
                let bytes = AlignedBytes::from_file(path)?;
                let slice = unsafe { bytes.as_static_slice() };
                let gguf = chibi_core::gguf::read(slice).map_err(|e| {
                    EngineError::io(format!("invalid yomi GGUF {}: {e}", path.display()))
                })?;
                let model = YomiModel::new(&gguf)
                    .map_err(|e| EngineError::io(format!("failed to load yomi model: {e}")))?;
                (Some(model), Some(bytes))
            }
            None => (None, None),
        };

        let words = match words_tsv_path {
            Some(path) => {
                let raw = fs::read_to_string(path).map_err(|e| {
                    EngineError::io(format!("failed to read dictionary {}: {e}", path.display()))
                })?;
                let normalized: String = raw.nfkc().collect();
                Words::parse(&normalized).map_err(|e| {
                    EngineError::io(format!("invalid dictionary {}: {e}", path.display()))
                })?
            }
            None => Words::default(),
        };

        let frontend = Frontend::for_layout(
            &tts.config.symbols,
            &tts.config.input_layout,
            &tts.config.input_devoice,
        )
        .map_err(EngineError::io)?;

        Ok(Self {
            tts: ManuallyDrop::new(tts),
            yomi: ManuallyDrop::new(yomi),
            words,
            frontend,
            zh_frontend: None,
            mili_yomi_zh: None,
            tts_bytes: ManuallyDrop::new(tts_bytes),
            yomi_bytes: ManuallyDrop::new(yomi_bytes),
        })
    }

    pub fn from_mandarin_paths(
        tts_gguf_path: &Path,
        mili_yomi_zh_gguf_path: Option<&Path>,
    ) -> Result<Self, EngineError> {
        let tts_bytes = AlignedBytes::from_file(tts_gguf_path)?;
        let tts_slice = unsafe { tts_bytes.as_static_slice() };
        let tts_gguf = chibi_core::gguf::read(tts_slice).map_err(|e| {
            EngineError::io(format!(
                "invalid TTS GGUF {}: {e}",
                tts_gguf_path.display()
            ))
        })?;
        let tts = TtsModel::new(&tts_gguf)
            .map_err(|e| EngineError::io(format!("failed to load TTS model: {e}")))?;

        if tts.config.input_layout != "zh-l1-1" {
            return Err(EngineError::invalid_arg(format!(
                "expected zh-l1-1 model for Mandarin synthesis, got '{}'",
                tts.config.input_layout
            )));
        }

        let frontend = Frontend::for_layout(
            &tts.config.symbols,
            &tts.config.input_layout,
            &tts.config.input_devoice,
        )
        .map_err(EngineError::io)?;

        let mili_yomi_zh = match mili_yomi_zh_gguf_path {
            Some(path) => Some(zh_frontend::MiliYomiZh::from_file(path).map_err(|e| {
                EngineError::io(format!(
                    "failed to load mili-yomi-zh model {}: {e}",
                    path.display()
                ))
            })?),
            None => None,
        };

        Ok(Self {
            tts: ManuallyDrop::new(tts),
            yomi: ManuallyDrop::new(None),
            words: Words::default(),
            frontend,
            zh_frontend: Some(zh_frontend::ZhFrontend::new()),
            mili_yomi_zh,
            tts_bytes: ManuallyDrop::new(tts_bytes),
            yomi_bytes: ManuallyDrop::new(None),
        })
    }

    pub fn has_mili_yomi_zh(&self) -> bool {
        self.mili_yomi_zh.is_some()
    }

    pub fn frontend_mandarin(
        &self,
        text: &str,
    ) -> Result<zh_frontend::FrontendOutput, EngineError> {
        let zh = self.require_zh_frontend()?;
        Ok(match &self.mili_yomi_zh {
            Some(yomi) => zh.to_zh_l1_with_spans_and_neural(text, yomi),
            None => zh.to_zh_l1_with_spans(text),
        })
    }

    pub fn sample_rate(&self) -> u32 {
        self.tts.config.sample_rate.round() as u32
    }

    pub fn input_layout(&self) -> &str {
        &self.tts.config.input_layout
    }

    pub fn hop(&self) -> usize {
        self.tts.config.hop
    }

    pub fn voices(&self) -> &[String] {
        &self.tts.config.voices
    }

    pub fn voices_csv(&self) -> String {
        self.tts.config.voices.join(",")
    }

    fn require_yomi(&self) -> Result<&YomiModel<'static>, EngineError> {
        self.yomi.as_ref().ok_or_else(|| {
            EngineError::invalid_arg(
                "yomi model is not loaded; pass yomi_gguf_path or use synthesize_layer1",
            )
        })
    }

    fn require_zh_frontend(&self) -> Result<&zh_frontend::ZhFrontend, EngineError> {
        self.zh_frontend.as_ref().ok_or_else(|| {
            EngineError::invalid_arg(
                "Mandarin frontend is not loaded; create the engine with from_mandarin_paths",
            )
        })
    }

    pub fn synthesize_mandarin_wav(
        &self,
        text: &str,
        params: SynthesisParams<'_>,
    ) -> Result<Vec<u8>, EngineError> {
        let out = self.synthesize_mandarin_with_timestamps(text, params)?;
        Ok(out.wav)
    }

    pub fn synthesize_mandarin_with_timestamps(
        &self,
        text: &str,
        params: SynthesisParams<'_>,
    ) -> Result<SynthesisOutput, EngineError> {
        let zh = self.require_zh_frontend()?;
        let options = self.resolve_options(params)?;

        let mut utterances = Vec::new();
        for slice in zh.split_sentences_with_spans(text, 60) {
            self.collect_mandarin_utterances(zh, &slice, &mut utterances)?;
        }
        if utterances.is_empty() {
            return Err(EngineError::synthesis(
                "input contains no speakable Mandarin text",
            ));
        }

        let sample_rate = self.sample_rate();
        let hop = self.hop();
        let mut audio = Vec::new();
        let mut global_frame_offset: usize = 0;
        let mut alignments: Vec<(Vec<Option<zh_frontend::TextSpan>>, Vec<usize>)> =
            Vec::with_capacity(utterances.len());

        for (input, symbol_spans) in utterances {
            let out = self
                .tts
                .synthesize::<String>(&input.ids, &input.stress, &options, None, None, Ok)
                .map_err(EngineError::synthesis)?;
            if out.audio.iter().any(|s| !s.is_finite()) {
                return Err(EngineError::synthesis(
                    "synthesized audio contained a non-finite sample",
                ));
            }
            audio.extend_from_slice(&out.audio);
            global_frame_offset += out.durations.iter().sum::<usize>();
            alignments.push((symbol_spans, out.durations));
        }

        let duration_ms = frame_to_ms(global_frame_offset, hop, sample_rate);
        let pairs: Vec<(&[Option<zh_frontend::TextSpan>], &[usize])> = alignments
            .iter()
            .map(|(spans, durs)| (spans.as_slice(), durs.as_slice()))
            .collect();
        let timed_segments = zh_frontend::align_sentence_durations(text, &pairs, sample_rate, hop)
            .map_err(EngineError::synthesis)?;

        let mut timings: Vec<TimingSpan> = Vec::with_capacity(timed_segments.len());
        for seg in timed_segments {
            let utf16_start = u32::try_from(seg.utf16_start)
                .map_err(|_| EngineError::synthesis("UTF-16 start offset exceeds u32::MAX"))?;
            let utf16_end = u32::try_from(seg.utf16_end)
                .map_err(|_| EngineError::synthesis("UTF-16 end offset exceeds u32::MAX"))?;
            let mut start_ms = seg.start_ms.min(duration_ms);
            if let Some(prev) = timings.last() {
                start_ms = start_ms.max(prev.end_ms);
            }
            let end_ms = seg.end_ms.min(duration_ms).max(start_ms);
            timings.push(TimingSpan {
                utf16_start,
                utf16_end,
                start_ms,
                end_ms,
                text: seg.text,
            });
        }

        limit_peak(&mut audio).map_err(EngineError::synthesis)?;
        let wav = encode_pcm16_mono_wav(&audio, sample_rate).map_err(EngineError::synthesis)?;
        Ok(SynthesisOutput {
            wav,
            sample_rate,
            duration_ms,
            timings,
        })
    }

    fn collect_mandarin_utterances(
        &self,
        zh: &zh_frontend::ZhFrontend,
        slice: &zh_frontend::splitter::SentenceSlice,
        out: &mut Vec<(ModelInput, Vec<Option<zh_frontend::TextSpan>>)>,
    ) -> Result<(), EngineError> {
        let mut fo = match &self.mili_yomi_zh {
            Some(yomi) => zh.to_zh_l1_with_spans_and_neural(&slice.text, yomi),
            None => zh.to_zh_l1_with_spans(&slice.text),
        };
        if fo.symbols.is_empty() {
            return Ok(());
        }

        let token_limit = self.tts.config.max_tokens.saturating_sub(12);
        if fo.symbols.len() > token_limit {
            let Some((left, right)) = split_sentence_slice_in_half(slice) else {
                return Err(EngineError::synthesis(format!(
                    "Mandarin utterance exceeds max_tokens ({}) and cannot be split: {}",
                    self.tts.config.max_tokens, slice.text
                )));
            };
            self.collect_mandarin_utterances(zh, &left, out)?;
            self.collect_mandarin_utterances(zh, &right, out)?;
            return Ok(());
        }

        fo.offset_spans(slice.span.char_start, slice.span.utf16_start);
        span_whole_words(&fo.symbols, &mut fo.symbol_spans);
        let Some(input) = self
            .frontend
            .from_layer1(&fo.symbols, &fo.tones, self.tts.config.pitch_values)
            .map_err(EngineError::synthesis)?
        else {
            return Ok(());
        };
        out.push((input, fo.symbol_spans));
        Ok(())
    }

    pub fn synthesize_wav(
        &self,
        text: &str,
        params: SynthesisParams<'_>,
    ) -> Result<Vec<u8>, EngineError> {
        let yomi = self.require_yomi()?;
        let options = self.resolve_options(params)?;
        let mut utterances = Vec::new();
        for sentence in sentences(&finished(text)) {
            self.collect_utterances(yomi, &sentence, &mut utterances)?;
        }
        if utterances.is_empty() {
            return Err(EngineError::synthesis(
                "chibi-tts reads Japanese sentences only.",
            ));
        }

        let mut audio = Vec::new();
        for utt in &utterances {
            let out = self
                .tts
                .synthesize::<String>(&utt.ids, &utt.stress, &options, None, None, Ok)
                .map_err(EngineError::synthesis)?;
            audio.extend_from_slice(&out.audio);
        }

        limit_peak(&mut audio).map_err(EngineError::synthesis)?;
        encode_pcm16_mono_wav(&audio, self.sample_rate()).map_err(EngineError::synthesis)
    }

    pub fn synthesize_with_timestamps(
        &self,
        text: &str,
        params: SynthesisParams<'_>,
    ) -> Result<SynthesisOutput, EngineError> {
        let yomi = self.require_yomi()?;
        let options = self.resolve_options(params)?;
        let orig_index = OriginalTextIndex::new(text);

        let finished_text = finished_tracked(text);
        let mut utterances = Vec::new();
        for sentence in sentences_tracked(&finished_text) {
            self.collect_tracked_utterances(yomi, &sentence, &mut utterances)?;
        }
        if utterances.is_empty() {
            return Err(EngineError::synthesis(
                "chibi-tts reads Japanese sentences only.",
            ));
        }

        let sample_rate = self.sample_rate();
        let hop = self.hop();
        let mut audio = Vec::new();
        let mut global_frame_offset: usize = 0;
        let mut timings: Vec<TimingSpan> = Vec::new();
        let mut prev_global_c_end: usize = 0;

        for utt in &utterances {
            let out = self
                .tts
                .synthesize::<String>(&utt.input.ids, &utt.input.stress, &options, None, None, Ok)
                .map_err(EngineError::synthesis)?;
            audio.extend_from_slice(&out.audio);

            let mut cum_frames = Vec::with_capacity(out.durations.len() + 1);
            let mut acc = global_frame_offset;
            cum_frames.push(acc);
            for &dur in &out.durations {
                acc += dur;
                cum_frames.push(acc);
            }
            global_frame_offset = acc;

            let mut utt_spans: Vec<RawSpan> = Vec::new();
            for mora in &utt.moras {
                let Some((u16_s, u16_e)) = mora.utf16_span else {
                    continue;
                };
                if u16_s >= u16_e {
                    continue;
                }
                let (Some(c_start), Some(c_end)) = (
                    orig_index.char_idx_at_utf16(u16_s),
                    orig_index.char_idx_at_utf16(u16_e),
                ) else {
                    continue;
                };
                if c_start >= c_end || c_end <= prev_global_c_end {
                    continue;
                }
                let c_start = c_start.max(prev_global_c_end);
                if c_start >= c_end {
                    continue;
                }
                if mora.sym_end >= cum_frames.len() || mora.sym_start > mora.sym_end {
                    continue;
                }
                let f_start = cum_frames[mora.sym_start];
                let f_end = cum_frames[mora.sym_end];

                let should_merge = utt_spans.last().is_some_and(|prev| c_start < prev.c_end);
                if should_merge {
                    let floor = if utt_spans.len() >= 2 {
                        utt_spans[utt_spans.len() - 2].c_end
                    } else {
                        prev_global_c_end
                    };
                    let prev = utt_spans.last_mut().unwrap();
                    prev.c_start = prev.c_start.min(c_start).max(floor);
                    prev.c_end = prev.c_end.max(c_end);
                    prev.f_end = prev.f_end.max(f_end);
                } else {
                    utt_spans.push(RawSpan {
                        c_start,
                        c_end,
                        f_start,
                        f_end,
                    });
                }
            }

            if !utt_spans.is_empty() {
                let (utt_c_start, utt_c_end) = match utt.utt_utf16_span {
                    Some((s, e)) => (
                        orig_index
                            .char_idx_at_utf16(s)
                            .unwrap_or(utt_spans[0].c_start)
                            .max(prev_global_c_end),
                        orig_index
                            .char_idx_at_utf16(e)
                            .unwrap_or(utt_spans.last().unwrap().c_end),
                    ),
                    None => (utt_spans[0].c_start, utt_spans.last().unwrap().c_end),
                };

                absorb_adjacent_unemitted_spoken_chars(
                    &mut utt_spans,
                    &orig_index.chars,
                    utt_c_start,
                    utt_c_end,
                );

                for span in &utt_spans {
                    let (utf16_start, utf16_end) = orig_index.utf16_range(span.c_start, span.c_end);
                    let mut start_ms = frame_to_ms(span.f_start, hop, sample_rate);
                    if let Some(prev) = timings.last() {
                        start_ms = start_ms.max(prev.end_ms);
                    }
                    let end_ms = frame_to_ms(span.f_end, hop, sample_rate).max(start_ms);
                    timings.push(TimingSpan {
                        utf16_start,
                        utf16_end,
                        start_ms,
                        end_ms,
                        text: orig_index.slice_chars(span.c_start, span.c_end).to_owned(),
                    });
                }
                prev_global_c_end = utt_spans.last().unwrap().c_end;
            }
        }

        let duration_ms = frame_to_ms(global_frame_offset, hop, sample_rate);
        for span in &mut timings {
            span.start_ms = span.start_ms.min(duration_ms);
            span.end_ms = span.end_ms.min(duration_ms).max(span.start_ms);
        }

        limit_peak(&mut audio).map_err(EngineError::synthesis)?;
        let wav = encode_pcm16_mono_wav(&audio, sample_rate).map_err(EngineError::synthesis)?;
        Ok(SynthesisOutput {
            wav,
            sample_rate,
            duration_ms,
            timings,
        })
    }

    pub fn synthesize_layer1_wav(
        &self,
        symbols: &[String],
        pitch: &[u8],
        params: SynthesisParams<'_>,
    ) -> Result<Vec<u8>, EngineError> {
        let out = self.synthesize_layer1_with_timestamps(symbols, pitch, &[], params)?;
        Ok(out.wav)
    }

    pub fn synthesize_layer1_with_timestamps(
        &self,
        symbols: &[String],
        pitch: &[u8],
        spans: &[Layer1Span],
        params: SynthesisParams<'_>,
    ) -> Result<SynthesisOutput, EngineError> {
        let options = self.resolve_options(params)?;
        for (idx, span) in spans.iter().enumerate() {
            if span.symbol_start >= span.symbol_end || span.symbol_end > symbols.len() {
                return Err(EngineError::invalid_arg(format!(
                    "spans[{idx}] has invalid symbol range {}..{} for {} symbols",
                    span.symbol_start,
                    span.symbol_end,
                    symbols.len()
                )));
            }
            if span.utf16_start > span.utf16_end {
                return Err(EngineError::invalid_arg(format!(
                    "spans[{idx}] has invalid UTF-16 range {}..{}",
                    span.utf16_start, span.utf16_end
                )));
            }
        }

        let input = self
            .frontend
            .from_layer1(symbols, pitch, self.tts.config.pitch_values)
            .map_err(EngineError::invalid_arg)?
            .ok_or_else(|| EngineError::synthesis("layer 1 has nothing to pronounce"))?;

        if input.ids.len() > self.tts.config.max_tokens {
            return Err(EngineError::invalid_arg(format!(
                "layer 1 has {} tokens, exceeding max_tokens {}",
                input.ids.len(),
                self.tts.config.max_tokens
            )));
        }

        let mut out = self
            .tts
            .synthesize::<String>(&input.ids, &input.stress, &options, None, None, Ok)
            .map_err(EngineError::synthesis)?;

        let mut cum_frames = Vec::with_capacity(out.durations.len() + 1);
        let mut acc = 0usize;
        cum_frames.push(acc);
        for &dur in &out.durations {
            acc += dur;
            cum_frames.push(acc);
        }

        let sample_rate = self.sample_rate();
        let hop = self.hop();
        let duration_ms = frame_to_ms(acc, hop, sample_rate);
        let timings: Vec<TimingSpan> = spans
            .iter()
            .map(|span| {
                let start_ms = frame_to_ms(cum_frames[span.symbol_start], hop, sample_rate)
                    .min(duration_ms);
                let end_ms = frame_to_ms(cum_frames[span.symbol_end], hop, sample_rate)
                    .min(duration_ms)
                    .max(start_ms);
                TimingSpan {
                    utf16_start: span.utf16_start,
                    utf16_end: span.utf16_end,
                    start_ms,
                    end_ms,
                    text: span.text.clone(),
                }
            })
            .collect();

        limit_peak(&mut out.audio).map_err(EngineError::synthesis)?;
        let wav = encode_pcm16_mono_wav(&out.audio, sample_rate).map_err(EngineError::synthesis)?;
        Ok(SynthesisOutput {
            wav,
            sample_rate,
            duration_ms,
            timings,
        })
    }

    fn resolve_options(&self, params: SynthesisParams<'_>) -> Result<TtsOptions, EngineError> {
        if !(0.25..=4.0).contains(&params.speed) || !params.speed.is_finite() {
            return Err(EngineError::invalid_arg(format!(
                "speed {} must be finite and between 0.25 and 4.0",
                params.speed
            )));
        }
        if !params.pitch_shift.is_finite() {
            return Err(EngineError::invalid_arg("pitch_shift must be finite"));
        }

        let voice = match params.voice.map(str::trim).filter(|v| !v.is_empty()) {
            None => 0,
            Some(name) => self
                .tts
                .config
                .voices
                .iter()
                .position(|v| v == name)
                .ok_or_else(|| {
                    EngineError::invalid_arg(format!(
                        "no voice '{name}'; available voices: {}",
                        self.voices_csv()
                    ))
                })?,
        };

        Ok(TtsOptions {
            voice,
            speed: params.speed,
            pitch_shift: params.pitch_shift,
            pitch_range: 1.0,
            seed: params.seed,
        })
    }

    fn collect_utterances(
        &self,
        yomi: &YomiModel<'static>,
        sentence: &str,
        out: &mut Vec<ModelInput>,
    ) -> Result<(), EngineError> {
        let normalized: String = sentence.nfkc().collect();
        let trimmed = normalized.trim();
        if trimmed.is_empty() {
            return Ok(());
        }

        let (text, spans) = self.words.find(trimmed, &Words::default());
        let reading = match yomi.read(&text, &spans) {
            Ok(reading) => reading,
            Err(_) => return self.split_and_collect(yomi, sentence, out),
        };

        let layer = match chibi_yomi::layer1::layer1(&text, &reading.tokens, &reading.long) {
            Ok(layer) => layer,
            Err(_) => return Ok(()),
        };

        let Some(input) = self
            .frontend
            .from_layer1(&layer.symbols, &layer.pitch, self.tts.config.pitch_values)
            .map_err(EngineError::synthesis)?
        else {
            return Ok(());
        };

        let token_limit = self.tts.config.max_tokens.saturating_sub(12);
        if input.ids.len() <= token_limit {
            out.push(input);
            return Ok(());
        }

        self.split_and_collect(yomi, sentence, out)
    }

    fn split_and_collect(
        &self,
        yomi: &YomiModel<'static>,
        sentence: &str,
        out: &mut Vec<ModelInput>,
    ) -> Result<(), EngineError> {
        let pieces = shorter(sentence);
        if pieces.is_empty() {
            return Err(EngineError::synthesis(format!(
                "too long to speak, and too short to split: {sentence}"
            )));
        }
        for piece in pieces {
            self.collect_utterances(yomi, &piece, out)?;
        }
        Ok(())
    }

    fn collect_tracked_utterances(
        &self,
        yomi: &YomiModel<'static>,
        sentence: &TrackedText,
        out: &mut Vec<TrackedUtterance>,
    ) -> Result<(), EngineError> {
        let normalized = nfkc_tracked(sentence);
        let trimmed = normalized.trim();
        if trimmed.text.is_empty() {
            return Ok(());
        }

        let (yomi_text, spans, words_char_map) =
            self.words.find_mapped(&trimmed.text, &Words::default());
        let (reading, mora_yomi_spans) = match yomi.read_with_alignment(&yomi_text, &spans) {
            Ok(result) => result,
            Err(_) => return self.split_and_collect_tracked(yomi, sentence, out),
        };

        let (layer, mora_symbol_ranges) = match chibi_yomi::layer1::layer1_with_mora_spans(
            &yomi_text,
            &reading.tokens,
            &reading.long,
        ) {
            Ok(result) => result,
            Err(_) => return Ok(()),
        };

        let Some(input) = self
            .frontend
            .from_layer1(&layer.symbols, &layer.pitch, self.tts.config.pitch_values)
            .map_err(EngineError::synthesis)?
        else {
            return Ok(());
        };

        let token_limit = self.tts.config.max_tokens.saturating_sub(12);
        if input.ids.len() > token_limit {
            return self.split_and_collect_tracked(yomi, sentence, out);
        }

        let mora_count = mora_yomi_spans.len().min(mora_symbol_ranges.len());
        let mut moras = Vec::with_capacity(mora_count);
        for j in 0..mora_count {
            let (y_start, y_end) = mora_yomi_spans[j];
            let (sym_start, sym_end) = mora_symbol_ranges[j];
            let mut u16_span: Option<(u32, u32)> = None;
            let y_clamped_end = y_end.min(words_char_map.len());
            for &(t_start, t_end) in &words_char_map[y_start.min(y_clamped_end)..y_clamped_end] {
                let t_clamped_end = t_end.min(trimmed.char_spans.len());
                for &orig in &trimmed.char_spans[t_start.min(t_clamped_end)..t_clamped_end] {
                    if let Some((s, e)) = orig {
                        u16_span = Some(match u16_span {
                            Some((os, oe)) => (os.min(s), oe.max(e)),
                            None => (s, e),
                        });
                    }
                }
            }
            moras.push(TrackedMora {
                sym_start,
                sym_end,
                utf16_span: u16_span,
            });
        }

        let mut utt_utf16_span: Option<(u32, u32)> = None;
        for &orig in &trimmed.char_spans {
            if let Some((s, e)) = orig {
                utt_utf16_span = Some(match utt_utf16_span {
                    Some((os, oe)) => (os.min(s), oe.max(e)),
                    None => (s, e),
                });
            }
        }

        out.push(TrackedUtterance {
            input,
            moras,
            utt_utf16_span,
        });
        Ok(())
    }

    fn split_and_collect_tracked(
        &self,
        yomi: &YomiModel<'static>,
        sentence: &TrackedText,
        out: &mut Vec<TrackedUtterance>,
    ) -> Result<(), EngineError> {
        let pieces = shorter_tracked(sentence);
        if pieces.is_empty() {
            return Err(EngineError::synthesis(format!(
                "too long to speak, and too short to split: {}",
                sentence.text
            )));
        }
        for piece in pieces {
            self.collect_tracked_utterances(yomi, &piece, out)?;
        }
        Ok(())
    }
}

/// Gives every symbol of a word the word's whole span, so that Mandarin is timed word by word as
/// Japanese is. The frontend spans each character; its `#1` / `#2` breaks and its punctuation stand
/// between the words.
fn span_whole_words(symbols: &[String], spans: &mut [Option<zh_frontend::TextSpan>]) {
    let is_word = |i: usize, spans: &[Option<zh_frontend::TextSpan>]| {
        spans[i].is_some() && !matches!(symbols[i].as_str(), "," | "." | "?" | "!" | "—" | "…")
    };
    let mut start = 0;
    while start < spans.len() {
        let mut end = start;
        while end < spans.len() && is_word(end, spans) {
            end += 1;
        }
        if let Some(word) = spans[start..end]
            .iter()
            .flatten()
            .copied()
            .reduce(zh_frontend::TextSpan::merge)
        {
            spans[start..end].fill(Some(word));
        }
        start = end + 1;
    }
}

fn split_sentence_slice_in_half(
    slice: &zh_frontend::splitter::SentenceSlice,
) -> Option<(
    zh_frontend::splitter::SentenceSlice,
    zh_frontend::splitter::SentenceSlice,
)> {
    let chars: Vec<char> = slice.text.chars().collect();
    if chars.len() < 2 {
        return None;
    }

    let mut utf16_prefix = Vec::with_capacity(chars.len() + 1);
    let mut u16_acc = slice.span.utf16_start;
    utf16_prefix.push(u16_acc);
    for &ch in &chars {
        u16_acc += ch.len_utf16();
        utf16_prefix.push(u16_acc);
    }

    let make_sub = |start: usize, end: usize| -> Option<zh_frontend::splitter::SentenceSlice> {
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
        Some(zh_frontend::splitter::SentenceSlice {
            text: chars[s..e].iter().collect(),
            span: zh_frontend::TextSpan {
                char_start: slice.span.char_start + s,
                char_end: slice.span.char_start + e,
                utf16_start: utf16_prefix[s],
                utf16_end: utf16_prefix[e],
            },
        })
    };

    let mid = chars.len() / 2;
    let left = make_sub(0, mid)?;
    let right = make_sub(mid, chars.len())?;
    Some((left, right))
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::path::PathBuf;

    #[test]
    fn missing_model_path_returns_io_error() {
        let err = match ChibiEngine::from_paths(
            Path::new("/nonexistent/tts.gguf"),
            Path::new("/nonexistent/yomi.gguf"),
            None,
        ) {
            Ok(_) => panic!("expected missing model path to fail"),
            Err(err) => err,
        };
        assert_eq!(err.code, ErrorCode::IoOrModelLoad);
    }

    #[test]
    fn missing_mandarin_model_path_returns_io_error() {
        let err = match ChibiEngine::from_mandarin_paths(
            Path::new("/nonexistent/zh_tts.gguf"),
            None,
        ) {
            Ok(_) => panic!("expected missing Mandarin TTS model path to fail"),
            Err(err) => err,
        };
        assert_eq!(err.code, ErrorCode::IoOrModelLoad);
    }

    #[test]
    fn mandarin_is_spanned_word_by_word() {
        let text = "😀释迦牟尼佛在莲池边漫步，2026年很开心！";
        let zh = zh_frontend::ZhFrontend::new();
        let mut fo = zh.to_zh_l1_with_spans(text);
        span_whole_words(&fo.symbols, &mut fo.symbol_spans);

        let mut words: Vec<String> = Vec::new();
        let mut last = None;
        for span in fo.symbol_spans.iter().flatten() {
            if last != Some(*span) {
                words.push(slice_utf16_exact(
                    text,
                    span.utf16_start as u32,
                    span.utf16_end as u32,
                ));
            }
            last = Some(*span);
        }
        assert_eq!(
            words,
            ["释迦牟尼", "佛", "在", "莲池", "边", "漫步", "，", "2026", "年", "很", "开心", "！"]
        );
    }

    #[test]
    fn split_sentence_slice_in_half_preserves_utf16_and_char_offsets() {
        let original = "  😀今天天气真好！";
        let zh = zh_frontend::ZhFrontend::new();
        let slices = zh.split_sentences_with_spans(original, 60);
        assert_eq!(slices.len(), 1);
        let (left, right) = split_sentence_slice_in_half(&slices[0]).expect("should split");
        assert_eq!(left.text, "😀今天天");
        assert_eq!(right.text, "气真好！");
        assert_eq!(left.span.char_start, 2);
        assert_eq!(left.span.char_end, 6);
        assert_eq!(left.span.utf16_start, 2);
        assert_eq!(left.span.utf16_end, 7);
        assert_eq!(right.span.char_start, 6);
        assert_eq!(right.span.char_end, 10);
        assert_eq!(right.span.utf16_start, 7);
        assert_eq!(right.span.utf16_end, 11);
        assert_eq!(
            slice_utf16_exact(original, left.span.utf16_start as u32, left.span.utf16_end as u32),
            left.text
        );
        assert_eq!(
            slice_utf16_exact(
                original,
                right.span.utf16_start as u32,
                right.span.utf16_end as u32
            ),
            right.text
        );
    }

    #[test]
    fn frame_to_ms_exact_for_240_and_256_hop() {
        assert_eq!(frame_to_ms(0, 240, 24_000), 0);
        assert_eq!(frame_to_ms(1, 240, 24_000), 10);
        assert_eq!(frame_to_ms(357, 240, 24_000), 3570);
        assert_eq!(frame_to_ms(0, 256, 24_000), 0);
        assert_eq!(frame_to_ms(1, 256, 24_000), 11);
        assert_eq!(frame_to_ms(3, 256, 24_000), 32);
        assert_eq!(frame_to_ms(300, 256, 24_000), 3200);
    }

    #[test]
    fn real_model_synthesis_produces_valid_24khz_wav() {
        let Ok(model_dir) = std::env::var("CHIBI_TTS_TEST_MODEL_DIR") else {
            return;
        };
        let dir = PathBuf::from(model_dir);
        let engine = ChibiEngine::from_paths(
            &dir.join("chibi-tts-tsukuyomi-int8.gguf"),
            &dir.join("chibi-yomi-int4.gguf"),
            Some(&dir.join("words.tsv")),
        )
        .expect("real models should load");

        assert_eq!(engine.sample_rate(), 24_000);
        assert_eq!(engine.input_layout(), "ja-l1-1");
        assert_eq!(engine.hop(), 256);
        assert!(engine.voices().iter().any(|v| v == "tsukuyomi"));

        let wav = engine
            .synthesize_wav(
                "こんにちは、今日は2026年12月27日です。お元気ですか？",
                SynthesisParams {
                    voice: Some("tsukuyomi"),
                    speed: 1.0,
                    pitch_shift: 0.0,
                    seed: 42,
                },
            )
            .expect("Japanese synthesis should succeed");

        assert!(wav.len() > 44);
        assert_eq!(&wav[0..4], b"RIFF");
        assert_eq!(&wav[8..12], b"WAVE");
        let sr = u32::from_le_bytes(wav[24..28].try_into().unwrap());
        assert_eq!(sr, 24_000);
        let data_len = u32::from_le_bytes(wav[40..44].try_into().unwrap()) as usize;
        assert_eq!(data_len, wav.len() - 44);
        assert!(data_len > 24_000);

        let has_nonzero = wav[44..]
            .chunks_exact(2)
            .any(|c| i16::from_le_bytes([c[0], c[1]]) != 0);
        assert!(has_nonzero);

        let syms: Vec<String> = ["<bos>", "k", "o", "N", "n", "i", "ch", "i", "w", "a", "_", "<eos>"]
            .into_iter()
            .map(String::from)
            .collect();
        let pitch = [0, 1, 1, 2, 2, 2, 2, 2, 2, 2, 0, 0];
        let wav_l1 = engine
            .synthesize_layer1_wav(
                &syms,
                &pitch,
                SynthesisParams {
                    voice: Some("tsukuyomi"),
                    ..Default::default()
                },
            )
            .expect("layer1 synthesis should succeed");
        assert!(wav_l1.len() > 44);

        let err = engine
            .synthesize_wav(
                "こんにちは",
                SynthesisParams {
                    voice: Some("nonexistent_voice"),
                    ..Default::default()
                },
            )
            .unwrap_err();
        assert_eq!(err.code, ErrorCode::InvalidArgument);
    }

    fn slice_utf16_exact(s: &str, start: u32, end: u32) -> String {
        let units: Vec<u16> = s.encode_utf16().collect();
        String::from_utf16(&units[start as usize..end as usize]).unwrap()
    }

    fn assert_timing_invariants(original: &str, out: &SynthesisOutput) {
        let orig_u16_len = original.encode_utf16().count() as u32;
        assert!(!out.timings.is_empty(), "expected non-empty timings for {original:?}");
        assert!(out.wav.len() > 44);
        let data_bytes = u32::from_le_bytes(out.wav[40..44].try_into().unwrap()) as u64;
        let wav_samples = data_bytes / 2;
        let wav_ms = ((wav_samples * 1000 + (out.sample_rate as u64 / 2)) / out.sample_rate as u64) as u32;
        assert_eq!(out.duration_ms, wav_ms);

        for (i, span) in out.timings.iter().enumerate() {
            assert!(
                span.utf16_start < span.utf16_end && span.utf16_end <= orig_u16_len,
                "invalid utf16 range in span {i}: {span:?} (orig_u16_len={orig_u16_len})"
            );
            assert_eq!(
                slice_utf16_exact(original, span.utf16_start, span.utf16_end),
                span.text,
                "span {i} text mismatch"
            );
            assert!(span.start_ms <= span.end_ms, "span {i} inverted ms: {span:?}");
            assert!(
                span.end_ms <= out.duration_ms,
                "span {i} exceeds duration_ms={}: {span:?}",
                out.duration_ms
            );
            if i > 0 {
                let prev = &out.timings[i - 1];
                assert!(
                    prev.end_ms <= span.start_ms,
                    "non-monotonic ms between {} and {}: prev={prev:?}, cur={span:?}",
                    i - 1,
                    i
                );
                assert!(
                    prev.utf16_end <= span.utf16_start,
                    "overlapping utf16 between {} and {}: prev={prev:?}, cur={span:?}",
                    i - 1,
                    i
                );
            }
        }
    }

    #[test]
    fn real_model_ja_multi_sentence_timestamps_are_exact_and_zero_drift() {
        let Ok(model_dir) = std::env::var("CHIBI_TTS_TEST_MODEL_DIR") else {
            return;
        };
        let dir = PathBuf::from(model_dir);
        let engine = ChibiEngine::from_paths(
            &dir.join("chibi-tts-tsukuyomi-int8.gguf"),
            &dir.join("chibi-yomi-int4.gguf"),
            Some(&dir.join("words.tsv")),
        )
        .expect("real JA models should load");

        let text = "😀こんにちは、今日は2026年12月27日です。「１．５キロ歩いた！」と㈱テストのｶﾞｲﾄﾞが言った。";
        let out = engine
            .synthesize_with_timestamps(
                text,
                SynthesisParams {
                    voice: Some("tsukuyomi"),
                    speed: 1.0,
                    pitch_shift: 0.0,
                    seed: 42,
                },
            )
            .expect("JA timestamp synthesis should succeed");

        assert_timing_invariants(text, &out);

        let joined: String = out.timings.iter().map(|s| s.text.as_str()).collect();
        assert!(joined.contains("今日"), "expected 今日 covered, got {joined:?}");
        assert!(joined.contains("2026年12月27日"), "expected date covered, got {joined:?}");
        assert!(joined.contains("㈱"), "expected ㈱ covered, got {joined:?}");
        assert!(joined.contains("ｶﾞ"), "expected ｶﾞ covered, got {joined:?}");
        for forbidden in ['😀', '、', '。', '「', '」', '！'] {
            assert!(
                !out.timings.iter().any(|s| s.text.contains(forbidden)),
                "punctuation/emoji {forbidden:?} should not be swallowed: {:?}",
                out.timings
            );
        }

        let s1 = "😀こんにちは、今日は2026年12月27日です。";
        let out1 = engine
            .synthesize_with_timestamps(
                s1,
                SynthesisParams {
                    voice: Some("tsukuyomi"),
                    speed: 1.0,
                    pitch_shift: 0.0,
                    seed: 42,
                },
            )
            .expect("sentence 1 synthesis should succeed");
        let s1_u16_len = s1.encode_utf16().count() as u32;
        let first_s2_span = out
            .timings
            .iter()
            .find(|s| s.utf16_start >= s1_u16_len)
            .expect("expected spans from sentence 2");
        assert!(
            first_s2_span.start_ms >= out1.duration_ms,
            "sentence 2 start_ms={} must be >= sentence 1 duration_ms={}",
            first_s2_span.start_ms,
            out1.duration_ms
        );

        eprintln!(
            "JA_TIMINGS duration_ms={} count={}",
            out.duration_ms,
            out.timings.len()
        );
        for s in &out.timings {
            eprintln!(
                "  {:>4}..{:<4} ms | {:>2}..{:<2} u16 | {}",
                s.start_ms, s.end_ms, s.utf16_start, s.utf16_end, s.text
            );
        }
    }

    #[test]
    fn real_model_zh_l1_layer1_timestamps_with_optional_yomi() {
        let Ok(zh_gguf) = std::env::var("CHIBI_TTS_TEST_ZH_GGUF") else {
            return;
        };
        let engine = ChibiEngine::from_paths_optional(Path::new(&zh_gguf), None, None)
            .expect("zh-l1-1 GGUF should load without yomi");

        assert_eq!(engine.input_layout(), "zh-l1-1");
        assert_eq!(engine.hop(), 256);
        let zh_voice = engine
            .voices()
            .iter()
            .find(|v| v.as_str() == "suqing" || v.as_str() == "luchuan")
            .unwrap_or_else(|| {
                panic!(
                    "expected Apache-2.0 Mandarin voice (suqing or luchuan), got {:?}",
                    engine.voices()
                )
            })
            .clone();

        let err = engine
            .synthesize_with_timestamps("こんにちは", SynthesisParams::default())
            .unwrap_err();
        assert_eq!(err.code, ErrorCode::InvalidArgument);

        let original = "你好，今天天气真好啊！";
        let symbols: Vec<String> = [
            "<bos>", "n", "i", "h", "ao", ",", "j", "in", "t", "ian", "#1", "t", "ian", "q", "i",
            "#1", "zh", "en", "h", "ao", "a", "!", "<eos>",
        ]
        .into_iter()
        .map(String::from)
        .collect();
        let pitch: Vec<u8> = vec![
            0, 2, 2, 3, 3, 0, 1, 1, 1, 1, 0, 1, 1, 4, 4, 0, 1, 1, 3, 3, 5, 0, 0,
        ];
        let spans = vec![
            Layer1Span { symbol_start: 1, symbol_end: 5, utf16_start: 0, utf16_end: 2, text: "你好".into() },
            Layer1Span { symbol_start: 6, symbol_end: 10, utf16_start: 3, utf16_end: 5, text: "今天".into() },
            Layer1Span { symbol_start: 11, symbol_end: 15, utf16_start: 5, utf16_end: 7, text: "天气".into() },
            Layer1Span { symbol_start: 16, symbol_end: 20, utf16_start: 7, utf16_end: 9, text: "真好".into() },
            Layer1Span { symbol_start: 20, symbol_end: 21, utf16_start: 9, utf16_end: 10, text: "啊".into() },
        ];

        let out = engine
            .synthesize_layer1_with_timestamps(
                &symbols,
                &pitch,
                &spans,
                SynthesisParams {
                    voice: Some(zh_voice.as_str()),
                    speed: 1.0,
                    pitch_shift: 0.0,
                    seed: 42,
                },
            )
            .expect("zh-l1-1 layer1 timestamp synthesis should succeed");

        assert_timing_invariants(original, &out);
        assert_eq!(out.timings.len(), spans.len());

        let bad_err = engine
            .synthesize_layer1_with_timestamps(
                &symbols,
                &pitch,
                &[Layer1Span {
                    symbol_start: 5,
                    symbol_end: 5,
                    utf16_start: 0,
                    utf16_end: 1,
                    text: "bad".into(),
                }],
                SynthesisParams::default(),
            )
            .unwrap_err();
        assert_eq!(bad_err.code, ErrorCode::InvalidArgument);

        eprintln!(
            "ZH_TIMINGS sample_rate={} hop={} duration_ms={} count={}",
            out.sample_rate,
            engine.hop(),
            out.duration_ms,
            out.timings.len()
        );
        for s in &out.timings {
            eprintln!(
                "  {:>4}..{:<4} ms | {:>2}..{:<2} u16 | {}",
                s.start_ms, s.end_ms, s.utf16_start, s.utf16_end, s.text
            );
        }
    }

    fn assert_valid_pcm16_24khz_wav(wav: &[u8]) {
        assert!(wav.len() > 44);
        assert_eq!(&wav[0..4], b"RIFF");
        assert_eq!(&wav[8..12], b"WAVE");
        let sr = u32::from_le_bytes(wav[24..28].try_into().unwrap());
        assert_eq!(sr, 24_000);
        let data_len = u32::from_le_bytes(wav[40..44].try_into().unwrap()) as usize;
        assert_eq!(data_len, wav.len() - 44);
        assert_eq!(data_len % 2, 0);
        let mut peak: i32 = 0;
        for chunk in wav[44..].chunks_exact(2) {
            let s = i16::from_le_bytes([chunk[0], chunk[1]]) as i32;
            peak = peak.max(s.abs());
        }
        assert!(peak > 100, "expected audible PCM audio, peak={peak}");
        assert!(peak <= 32_767, "unexpected clipped PCM peak={peak}");
    }

    #[test]
    fn real_model_mandarin_rule_only_and_neural_yomi_timestamps() {
        let Ok(zh_gguf) = std::env::var("CHIBI_TTS_TEST_ZH_GGUF") else {
            return;
        };
        let zh_path = Path::new(&zh_gguf);

        let l1_only = ChibiEngine::from_paths_optional(zh_path, None, None)
            .expect("zh-l1-1 GGUF should load in layer1 mode");
        let no_fe_err = l1_only
            .synthesize_mandarin_with_timestamps("你好世界。", SynthesisParams::default())
            .unwrap_err();
        assert_eq!(no_fe_err.code, ErrorCode::InvalidArgument);

        let bad_yomi = match ChibiEngine::from_mandarin_paths(
            zh_path,
            Some(Path::new("/nonexistent/mili_yomi_zh.gguf")),
        ) {
            Ok(_) => panic!("expected missing mili-yomi-zh path to fail"),
            Err(err) => err,
        };
        assert_eq!(bad_yomi.code, ErrorCode::IoOrModelLoad);

        let rule_engine = ChibiEngine::from_mandarin_paths(zh_path, None)
            .expect("rule-only Mandarin engine should load");
        assert!(!rule_engine.has_mili_yomi_zh());
        assert_eq!(rule_engine.input_layout(), "zh-l1-1");
        assert_eq!(rule_engine.sample_rate(), 24_000);

        let empty_err = rule_engine
            .synthesize_mandarin_with_timestamps("。。。", SynthesisParams::default())
            .unwrap_err();
        assert_eq!(empty_err.code, ErrorCode::Synthesis);

        let rule_text = "😀你好，今天是2026年12月28日！天气真不错，我们去公园散步吧？";
        let params = SynthesisParams {
            voice: None,
            speed: 1.0,
            pitch_shift: 0.0,
            seed: 42,
        };
        let rule_out = rule_engine
            .synthesize_mandarin_with_timestamps(rule_text, params)
            .expect("rule-only Mandarin synthesis should succeed");
        assert_valid_pcm16_24khz_wav(&rule_out.wav);
        assert_timing_invariants(rule_text, &rule_out);

        let rule_wav = rule_engine
            .synthesize_mandarin_wav(rule_text, params)
            .expect("rule-only Mandarin wav synthesis should succeed");
        assert_eq!(rule_wav, rule_out.wav);

        let rule_s1 = "😀你好，今天是2026年12月28日！";
        let rule_s1_out = rule_engine
            .synthesize_mandarin_with_timestamps(rule_s1, params)
            .expect("sentence 1 synthesis should succeed");
        let s1_u16_len = rule_s1.encode_utf16().count() as u32;
        let first_s2 = rule_out
            .timings
            .iter()
            .find(|s| s.utf16_start >= s1_u16_len)
            .expect("expected spans from sentence 2");
        assert!(
            first_s2.start_ms >= rule_s1_out.duration_ms,
            "sentence 2 start_ms={} must be >= sentence 1 duration_ms={}",
            first_s2.start_ms,
            rule_s1_out.duration_ms
        );

        let save_dir = std::env::var("CHIBI_TTS_SAVE_ZH_WAV_DIR")
            .ok()
            .filter(|s| !s.is_empty())
            .map(PathBuf::from);
        if let Some(dir) = &save_dir {
            fs::create_dir_all(dir).expect("create save wav dir");
            fs::write(dir.join("mandarin_rule_only.wav"), &rule_out.wav)
                .expect("write mandarin_rule_only.wav");
        }

        let Ok(yomi_zh_gguf) = std::env::var("CHIBI_TTS_TEST_MILI_YOMI_ZH_GGUF") else {
            return;
        };
        if yomi_zh_gguf.is_empty() {
            return;
        }

        let neural_engine =
            ChibiEngine::from_mandarin_paths(zh_path, Some(Path::new(&yomi_zh_gguf)))
                .expect("neural Mandarin engine should load");
        assert!(neural_engine.has_mili_yomi_zh());

        let guitar_sent = "这把吉他弹得真好听，不是子弹";
        let rule_guitar = rule_engine.frontend_mandarin(guitar_sent).unwrap();
        let neural_guitar = neural_engine.frontend_mandarin(guitar_sent).unwrap();
        assert_ne!(rule_guitar.pinyin, neural_guitar.pinyin);
        assert_eq!(rule_guitar.pinyin[4], "dan4");
        assert_eq!(neural_guitar.pinyin[4], "tan2");
        assert_eq!(neural_guitar.pinyin[5], "de5");
        assert_eq!(neural_guitar.pinyin[12], "dan4");

        let ac_sent = "他把空调温度调低，准备调查原因";
        let rule_ac = rule_engine.frontend_mandarin(ac_sent).unwrap();
        let neural_ac = neural_engine.frontend_mandarin(ac_sent).unwrap();
        assert_ne!(rule_ac.pinyin, neural_ac.pinyin);
        assert_eq!(rule_ac.pinyin[6], "diao4");
        assert_eq!(neural_ac.pinyin[6], "tiao2");
        assert_eq!(neural_ac.pinyin[10], "diao4");

        eprintln!(
            "NEURAL_POLYPHONE_COMPARE\n  {guitar_sent}\n    rule  : {:?}\n    neural: {:?}\n  {ac_sent}\n    rule  : {:?}\n    neural: {:?}",
            rule_guitar.pinyin, neural_guitar.pinyin, rule_ac.pinyin, neural_ac.pinyin
        );

        let poly_text = "这把吉他弹得真好听，不是子弹。他把空调温度调低，准备调查原因。";
        let poly_out = neural_engine
            .synthesize_mandarin_with_timestamps(poly_text, params)
            .expect("neural polyphone synthesis should succeed");
        assert_valid_pcm16_24khz_wav(&poly_out.wav);
        assert_timing_invariants(poly_text, &poly_out);

        let multi_text = "😀2026年12月28日，我去银行办理业务，觉得非常方便！\n下午孩子慢慢长大了，我们一起去公园听音乐，大家都很快乐。";
        let multi_out = neural_engine
            .synthesize_mandarin_with_timestamps(multi_text, params)
            .expect("neural multi-sentence synthesis should succeed");
        assert_valid_pcm16_24khz_wav(&multi_out.wav);
        assert_timing_invariants(multi_text, &multi_out);

        let multi_s1 = "😀2026年12月28日，我去银行办理业务，觉得非常方便！";
        let multi_s1_out = neural_engine
            .synthesize_mandarin_with_timestamps(multi_s1, params)
            .expect("neural sentence 1 synthesis should succeed");
        let multi_s1_u16_len = multi_s1.encode_utf16().count() as u32;
        let multi_first_s2 = multi_out
            .timings
            .iter()
            .find(|s| s.utf16_start >= multi_s1_u16_len)
            .expect("expected spans from neural sentence 2");
        assert!(
            multi_first_s2.start_ms >= multi_s1_out.duration_ms,
            "neural sentence 2 start_ms={} must be >= sentence 1 duration_ms={}",
            multi_first_s2.start_ms,
            multi_s1_out.duration_ms
        );

        eprintln!(
            "ZH_E2E_SUMMARY rule_only_ms={} rule_spans={} neural_poly_ms={} neural_poly_spans={} neural_multi_ms={} neural_multi_spans={}",
            rule_out.duration_ms,
            rule_out.timings.len(),
            poly_out.duration_ms,
            poly_out.timings.len(),
            multi_out.duration_ms,
            multi_out.timings.len(),
        );

        if let Some(dir) = &save_dir {
            fs::write(dir.join("mandarin_neural_polyphone.wav"), &poly_out.wav)
                .expect("write mandarin_neural_polyphone.wav");
            fs::write(dir.join("mandarin_neural_multisection.wav"), &multi_out.wav)
                .expect("write mandarin_neural_multisection.wav");
        }
    }
}
