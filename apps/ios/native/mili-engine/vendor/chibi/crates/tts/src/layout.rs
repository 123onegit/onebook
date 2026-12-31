//! Layout 2 of chibi-tts's file, as reference/tts/convert.py writes it: the constants synthesis uses as typed keys under
//! `chibi-tts.`, and every tensor under its checkpoint name. Matrices and the embeddings are [rows, inputs]; duration.conv1
//! and duration.conv2 are [outputs, (tap, input)], and each depthwise kernel [channels, taps] in float32.
use chibi_core::gguf::Gguf;

pub const ARCH: &str = "chibi-tts";
pub const LAYOUT: u32 = 2;
pub const LAYOUT_JA_L1_1: &str = "ja-l1-1";
pub const LAYOUT_ZH_L1_1: &str = "zh-l1-1";
pub const DEVOICE_V2: &str = "devoice-v2";
pub const DEVOICE_NONE: &str = "none";

pub fn key(name: &str) -> String {
    format!("{ARCH}.{name}")
}

/// Every tensor of a model with these layer counts.
pub fn tensors(encoder: usize, prosody: usize, acoustic: usize) -> Vec<String> {
    let pair = |name: &str| [format!("{name}.weight"), format!("{name}.bias")];
    let mut names: Vec<String> = ["tokens", "stress", "voices", "frame_voices"].iter().map(|n| format!("{n}.weight")).collect();
    for part in ["duration.conv1", "duration.norm1", "duration.conv2", "duration.norm2", "duration.out", "frame_position",
                 "prosody_head", "prosody_projection", "vocoder.harmonic", "vocoder.noise"] {
        names.extend(pair(part));
    }
    for (stack, layers) in [("encoder", encoder), ("prosody_stack", prosody), ("acoustic_stack", acoustic)] {
        names.extend(pair(&format!("{stack}.norm")));
        for k in 0..layers {
            for part in ["norm1", "attention.qkv", "attention.out", "norm2", "depthwise", "expand", "project"] {
                names.extend(pair(&format!("{stack}.blocks.{k}.{part}")));
            }
        }
    }
    names
}

/// The input this runtime takes: js/frontend.js turns layer 1 into ids by this layout and devoicing rule, and the
/// symbol classes in config.rs are this layout's.
pub fn require_fixed(g: &Gguf) -> Result<(), String> {
    let layout = g.str(&key("input.layout"))?;
    let devoice = g.str(&key("input.devoice"))?;
    match (layout, devoice) {
        (LAYOUT_JA_L1_1, DEVOICE_V2) | (LAYOUT_ZH_L1_1, DEVOICE_NONE) => Ok(()),
        (LAYOUT_JA_L1_1, got) => Err(format!(
            "{} is {got}; layout {LAYOUT_JA_L1_1} requires {DEVOICE_V2}",
            key("input.devoice")
        )),
        (LAYOUT_ZH_L1_1, got) => Err(format!(
            "{} is {got}; layout {LAYOUT_ZH_L1_1} requires {DEVOICE_NONE}",
            key("input.devoice")
        )),
        (got, _) => Err(format!(
            "{} is {got}; this runtime reads {LAYOUT_JA_L1_1} or {LAYOUT_ZH_L1_1}",
            key("input.layout")
        )),
    }
}
