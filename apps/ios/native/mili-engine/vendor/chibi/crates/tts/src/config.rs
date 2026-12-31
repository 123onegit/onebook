//! The constants of the file's keys, and the classes of the input symbols that synthesis treats apart.
use chibi_core::gguf::Gguf;

use crate::layout::{LAYOUT_JA_L1_1, LAYOUT_ZH_L1_1, key};
use crate::signal::{eval_piecewise_linear, eval_raised_cosine_db_to_lin};

pub struct Config {
    pub channels: usize,
    pub heads: usize,
    pub feedforward: usize,
    pub kernel: usize,
    pub encoder_layers: usize,
    pub prosody_layers: usize,
    pub acoustic_layers: usize,
    pub predictor: usize,
    pub hop: usize,
    pub sample_rate: f32,
    pub synth_fft: usize,
    pub synth_hop: usize,
    pub noise_fft: usize,
    pub noise_hop: usize,
    pub cep_causal: usize,
    pub cep_anti: usize,
    pub noise_cep: usize,
    pub harmonic_limit: f32,
    pub f0_min: f32,
    pub f0_max: f32,
    pub pitch_reference: f32,
    pub max_tokens: usize,
    pub max_frames: usize,
    /// Input layout identifier (e.g. "ja-l1-1", "zh-l1-1").
    pub input_layout: String,
    /// Devoicing rule identifier (e.g. "devoice-v2", "none").
    pub input_devoice: String,
    /// The input symbols in id order.
    pub symbols: Vec<String>,
    /// Values of the pitch mark: e.g. 4 for ja-l1-1 or 6 for zh-l1-1.
    pub pitch_values: usize,
    pub voices: Vec<String>,
    /// Radians of phase noise in the harmonic filter, one value a voice.
    pub phase_noise: Vec<f32>,
    pub phase_smooth: usize,
    pub phase_start: f32,
    pub phase_full: f32,
    /// Optional precomputed per-bin phase-noise depth in radians (`synth_fft / 2 + 1`),
    /// from `chibi-tts.phase_noise_profile_{hz,val}`. `None` keeps the exact legacy ramp.
    pub phase_noise_curve: Option<Vec<f32>>,
    /// Optional precomputed per-bin linear OLA harmonic gain (`synth_fft / 2 + 1`),
    /// from `chibi-tts.ola_gain_profile_{hz,db}`. `None` keeps unity gain without extra ops.
    pub ola_gain_lin: Option<Vec<f32>>,
    /// By id: the phonemes and <unk>, which always get frames; the voiced vowels; the utterance's edges.
    pub phones: Vec<bool>,
    pub vowels: Vec<bool>,
    pub edges: Vec<bool>,
}

// chibi_tts.text: the symbols of layout ja-l1-1 that are not phonemes, and the vowels.
const JA_NOT_PHONES: [&str; 7] = ["<pad>", "<bos>", "<eos>", "<sp>", "_", "?", "!"];
const JA_VOWELS: [&str; 5] = ["a", "i", "u", "e", "o"];
const ZH_NOT_PHONES: [&str; 12] = [
    "<pad>", "<bos>", "<eos>", "<sp>", "#1", "#2", ",", ".", "?", "!", "—", "…",
];
const ZH_VOWELS: [&str; 38] = [
    "a", "o", "e", "i", "u", "ü",
    "ai", "ei", "ao", "ou",
    "ia", "ie", "iao", "iu",
    "ua", "uo", "uai", "ui",
    "üe",
    "an", "en", "ang", "eng", "ong",
    "ian", "in", "iang", "ing", "iong",
    "uan", "un", "uang", "ueng",
    "üan", "ün",
    "er", "ir", "iz",
];
const EDGES: [&str; 2] = ["<bos>", "<eos>"];

impl Config {
    pub fn read(g: &Gguf) -> Result<Self, String> {
        let int = |name: &str| g.usize(&key(name));
        let float = |name: &str| g.f32(&key(name));
        let input_layout = g.str(&key("input.layout"))?.to_owned();
        let input_devoice = g.str(&key("input.devoice"))?.to_owned();
        let symbols = g.strings(&key("input.symbols"))?;
        let voices = g.strings(&key("voices"))?;
        let phase_noise = g.f32s(&key("phase_noise"))?;
        if phase_noise.len() != voices.len() {
            return Err(format!("{} has {} values for {} voices", key("phase_noise"), phase_noise.len(), voices.len()));
        }
        let not_phones_override = if g.keys.contains_key(&key("input.not_phones")) {
            Some(g.strings(&key("input.not_phones"))?)
        } else {
            None
        };
        let vowels_override = if g.keys.contains_key(&key("input.vowels")) {
            Some(g.strings(&key("input.vowels"))?)
        } else {
            None
        };
        let (default_not_phones, default_vowels): (&[&str], &[&str]) = match input_layout.as_str() {
            LAYOUT_JA_L1_1 => (&JA_NOT_PHONES, &JA_VOWELS),
            LAYOUT_ZH_L1_1 => (&ZH_NOT_PHONES, &ZH_VOWELS),
            other => {
                return Err(format!(
                    "{} is {other}; this runtime reads {LAYOUT_JA_L1_1} or {LAYOUT_ZH_L1_1}",
                    key("input.layout")
                ));
            }
        };
        let is_not_phone = |s: &str| match &not_phones_override {
            Some(list) => list.iter().any(|x| x == s),
            None => default_not_phones.contains(&s),
        };
        let is_vowel = |s: &str| match &vowels_override {
            Some(list) => list.iter().any(|x| x == s),
            None => default_vowels.contains(&s),
        };
        let phones: Vec<bool> = symbols.iter().map(|s| !is_not_phone(s)).collect();
        let vowels: Vec<bool> = symbols.iter().map(|s| is_vowel(s)).collect();
        let edges: Vec<bool> = symbols.iter().map(|s| EDGES.contains(&s.as_str())).collect();
        let count = |flags: &[bool]| flags.iter().filter(|f| **f).count();
        let expected_vowels = match &vowels_override {
            Some(list) => list.len(),
            None => default_vowels.len(),
        };
        if count(&vowels) != expected_vowels || count(&edges) != EDGES.len() {
            return Err(format!("{} lacks a vowel or an edge symbol", key("input.symbols")));
        }
        let sample_rate = int("sample_rate")? as f32;
        let synth_fft = int("synth_fft")?;
        if synth_fft < 2 {
            return Err(format!("{} must be at least 2", key("synth_fft")));
        }
        let bins = synth_fft / 2 + 1;
        let phase_noise_curve = read_optional_profile(
            g,
            "phase_noise_profile_hz",
            "phase_noise_profile_val",
            true,
            None,
        )?
        .map(|(hz, vals)| eval_piecewise_linear(&hz, &vals, bins, sample_rate, synth_fft));
        let ola_gain_lin = read_optional_profile(
            g,
            "ola_gain_profile_hz",
            "ola_gain_profile_db",
            false,
            Some(60.0),
        )?
        .map(|(hz, db)| eval_raised_cosine_db_to_lin(&hz, &db, bins, sample_rate, synth_fft));
        Ok(Config {
            channels: int("channels")?, heads: int("heads")?, feedforward: int("feedforward")?, kernel: int("kernel")?,
            encoder_layers: int("encoder_layers")?, prosody_layers: int("prosody_layers")?, acoustic_layers: int("acoustic_layers")?,
            predictor: int("predictor_channels")?, hop: int("hop")?, sample_rate,
            synth_fft, synth_hop: int("synth_hop")?, noise_fft: int("noise_fft")?, noise_hop: int("noise_hop")?,
            cep_causal: int("cep_causal")?, cep_anti: int("cep_anti")?, noise_cep: int("noise_cep")?,
            harmonic_limit: float("harmonic_limit")?, f0_min: float("f0_min")?, f0_max: float("f0_max")?,
            pitch_reference: float("pitch_reference_hz")?, max_tokens: int("max_tokens")?, max_frames: int("max_frames")?,
            input_layout, input_devoice,
            pitch_values: int("input.pitch_values")?, phase_smooth: int("phase_noise_smooth")?,
            phase_start: float("phase_noise_start")?, phase_full: float("phase_noise_full")?,
            phase_noise_curve, ola_gain_lin,
            symbols, voices, phase_noise, phones, vowels, edges,
        })
    }
}

type ProfileKnots = (Vec<f32>, Vec<f32>);

fn read_optional_profile(
    g: &Gguf,
    hz_name: &str,
    val_name: &str,
    require_non_negative: bool,
    max_abs_val: Option<f32>,
) -> Result<Option<ProfileKnots>, String> {
    let hz_key = key(hz_name);
    let val_key = key(val_name);
    match (g.keys.contains_key(&hz_key), g.keys.contains_key(&val_key)) {
        (false, false) => Ok(None),
        (true, false) => Err(format!("{hz_key} is present without matching {val_key}")),
        (false, true) => Err(format!("{val_key} is present without matching {hz_key}")),
        (true, true) => {
            let hz = g.f32s(&hz_key)?;
            let vals = g.f32s(&val_key)?;
            if hz.len() < 2 {
                return Err(format!("{hz_key} needs at least 2 knots, got {}", hz.len()));
            }
            if hz.len() != vals.len() {
                return Err(format!("{hz_key} has {} knots but {val_key} has {}", hz.len(), vals.len()));
            }
            for (i, &f) in hz.iter().enumerate() {
                if !f.is_finite() || f < 0.0 {
                    return Err(format!("{hz_key}[{i}] must be finite and >= 0, got {f}"));
                }
                if i > 0 && f <= hz[i - 1] {
                    return Err(format!("{hz_key} must be strictly increasing at index {i}: {} <= {}", f, hz[i - 1]));
                }
            }
            for (i, &v) in vals.iter().enumerate() {
                if !v.is_finite() {
                    return Err(format!("{val_key}[{i}] must be finite, got {v}"));
                }
                if require_non_negative && v < 0.0 {
                    return Err(format!("{val_key}[{i}] must be >= 0, got {v}"));
                }
                if let Some(limit) = max_abs_val
                    && v.abs() > limit
                {
                    return Err(format!("{val_key}[{i}] magnitude {v} exceeds +/-{limit}"));
                }
            }
            Ok(Some((hz, vals)))
        }
    }
}

#[cfg(test)]
mod tests {
    use std::collections::HashMap;
    use chibi_core::gguf::Value;
    use super::*;

    fn f32_array(vals: &[f32]) -> Value {
        Value::Array(vals.iter().copied().map(Value::F32).collect())
    }

    fn str_array(vals: &[&str]) -> Value {
        Value::Array(vals.iter().map(|s| Value::Str((*s).to_owned())).collect())
    }

    fn base_zh_gguf() -> Gguf<'static> {
        let mut keys = HashMap::new();
        let symbols: Vec<&str> = ZH_NOT_PHONES.iter().chain(ZH_VOWELS.iter()).copied().collect();
        for (k, v) in [
            ("channels", Value::U32(192)),
            ("heads", Value::U32(4)),
            ("feedforward", Value::U32(640)),
            ("kernel", Value::U32(7)),
            ("encoder_layers", Value::U32(4)),
            ("prosody_layers", Value::U32(2)),
            ("acoustic_layers", Value::U32(5)),
            ("predictor_channels", Value::U32(128)),
            ("hop", Value::U32(256)),
            ("sample_rate", Value::U32(24_000)),
            ("synth_fft", Value::U32(512)),
            ("synth_hop", Value::U32(128)),
            ("noise_fft", Value::U32(256)),
            ("noise_hop", Value::U32(64)),
            ("cep_causal", Value::U32(80)),
            ("cep_anti", Value::U32(16)),
            ("noise_cep", Value::U32(32)),
            ("harmonic_limit", Value::F32(0.47)),
            ("f0_min", Value::F32(50.0)),
            ("f0_max", Value::F32(1100.0)),
            ("pitch_reference_hz", Value::F32(200.0)),
            ("max_tokens", Value::U32(512)),
            ("max_frames", Value::U32(3000)),
            ("input.layout", Value::Str(LAYOUT_ZH_L1_1.to_owned())),
            ("input.devoice", Value::Str("none".to_owned())),
            ("input.symbols", str_array(&symbols)),
            ("input.pitch_values", Value::U32(6)),
            ("voices", str_array(&["voice_a"])),
            ("phase_noise", f32_array(&[0.6])),
            ("phase_noise_smooth", Value::U32(2)),
            ("phase_noise_start", Value::F32(500.0)),
            ("phase_noise_full", Value::F32(2000.0)),
        ] {
            keys.insert(key(k), v);
        }
        Gguf { keys, tensors: HashMap::new() }
    }

    #[test]
    fn legacy_gguf_leaves_optional_profiles_none() {
        let g = base_zh_gguf();
        let cfg = Config::read(&g).expect("legacy config should parse");
        assert!(cfg.phase_noise_curve.is_none());
        assert!(cfg.ola_gain_lin.is_none());
        assert_eq!(cfg.phase_noise, vec![0.6]);
    }

    #[test]
    fn shaped_profiles_parse_and_precompute_per_bin_vectors() {
        let mut g = base_zh_gguf();
        g.keys.insert(key("phase_noise_profile_hz"), f32_array(&[0.0, 500.0, 1000.0, 2500.0, 5000.0, 6500.0, 12000.0]));
        g.keys.insert(key("phase_noise_profile_val"), f32_array(&[0.0, 0.0, 1.5, 1.5, 1.1, 0.35, 0.35]));
        g.keys.insert(key("ola_gain_profile_hz"), f32_array(&[700.0, 1100.0, 5000.0, 6500.0]));
        g.keys.insert(key("ola_gain_profile_db"), f32_array(&[0.0, 2.2, 2.2, 0.0]));
        let cfg = Config::read(&g).expect("shaped config should parse");
        let pn = cfg.phase_noise_curve.as_ref().expect("pn curve");
        let ola = cfg.ola_gain_lin.as_ref().expect("ola curve");
        assert_eq!(pn.len(), 257);
        assert_eq!(ola.len(), 257);
        assert_eq!(pn[0], 0.0);
        // Bin 32 = 1500 Hz -> plateau 1.5 rad and +2.2 dB
        assert!((pn[32] - 1.5).abs() < 1e-6);
        assert!((ola[32] - 10.0f32.powf(2.2 / 20.0)).abs() < 1e-6);
        // Bin 256 = 12000 Hz -> 0.35 rad and 0.0 dB (1.0 lin)
        assert!((pn[256] - 0.35).abs() < 1e-6);
        assert!((ola[256] - 1.0).abs() < 1e-6);
    }

    fn expect_err(g: &Gguf) -> String {
        match Config::read(g) {
            Ok(_) => panic!("expected Config::read to reject malformed profile"),
            Err(e) => e,
        }
    }

    #[test]
    fn malformed_profiles_are_rejected() {
        // Half-present pn profile
        let mut g = base_zh_gguf();
        g.keys.insert(key("phase_noise_profile_hz"), f32_array(&[0.0, 1000.0]));
        assert!(expect_err(&g).contains("without matching"));

        // Half-present ola profile
        let mut g = base_zh_gguf();
        g.keys.insert(key("ola_gain_profile_db"), f32_array(&[0.0, 2.0]));
        assert!(expect_err(&g).contains("without matching"));

        // Length mismatch
        let mut g = base_zh_gguf();
        g.keys.insert(key("phase_noise_profile_hz"), f32_array(&[0.0, 1000.0, 2000.0]));
        g.keys.insert(key("phase_noise_profile_val"), f32_array(&[0.0, 1.0]));
        assert!(expect_err(&g).contains("knots"));

        // Fewer than 2 knots
        let mut g = base_zh_gguf();
        g.keys.insert(key("phase_noise_profile_hz"), f32_array(&[500.0]));
        g.keys.insert(key("phase_noise_profile_val"), f32_array(&[1.0]));
        assert!(expect_err(&g).contains("at least 2"));

        // Non-monotonic Hz
        let mut g = base_zh_gguf();
        g.keys.insert(key("phase_noise_profile_hz"), f32_array(&[0.0, 1000.0, 1000.0]));
        g.keys.insert(key("phase_noise_profile_val"), f32_array(&[0.0, 1.0, 1.0]));
        assert!(expect_err(&g).contains("strictly increasing"));

        // Negative Hz
        let mut g = base_zh_gguf();
        g.keys.insert(key("ola_gain_profile_hz"), f32_array(&[-10.0, 1000.0]));
        g.keys.insert(key("ola_gain_profile_db"), f32_array(&[0.0, 1.0]));
        assert!(expect_err(&g).contains(">= 0"));

        // Negative pn value
        let mut g = base_zh_gguf();
        g.keys.insert(key("phase_noise_profile_hz"), f32_array(&[0.0, 1000.0]));
        g.keys.insert(key("phase_noise_profile_val"), f32_array(&[0.0, -0.1]));
        assert!(expect_err(&g).contains(">= 0"));

        // Non-finite value
        let mut g = base_zh_gguf();
        g.keys.insert(key("ola_gain_profile_hz"), f32_array(&[0.0, 1000.0]));
        g.keys.insert(key("ola_gain_profile_db"), f32_array(&[0.0, f32::NAN]));
        assert!(expect_err(&g).contains("finite"));

        // Excessive OLA dB
        let mut g = base_zh_gguf();
        g.keys.insert(key("ola_gain_profile_hz"), f32_array(&[0.0, 1000.0]));
        g.keys.insert(key("ola_gain_profile_db"), f32_array(&[0.0, 120.0]));
        assert!(expect_err(&g).contains("exceeds"));
    }
}
