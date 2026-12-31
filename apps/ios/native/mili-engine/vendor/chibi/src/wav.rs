pub const PEAK_LIMIT: f32 = 0.99;

pub fn limit_peak(audio: &mut [f32]) -> Result<(), String> {
    let mut loudest = 0.0f32;
    for &sample in audio.iter() {
        if !sample.is_finite() {
            return Err("synthesized audio contained a non-finite sample".into());
        }
        let abs = sample.abs();
        if abs > loudest {
            loudest = abs;
        }
    }
    if loudest > PEAK_LIMIT {
        let scale = PEAK_LIMIT / loudest;
        for sample in audio.iter_mut() {
            *sample *= scale;
        }
    }
    Ok(())
}

pub fn encode_pcm16_mono_wav(samples: &[f32], sample_rate: u32) -> Result<Vec<u8>, String> {
    if sample_rate == 0 {
        return Err("sample rate must be positive".into());
    }
    let data_bytes = samples
        .len()
        .checked_mul(2)
        .and_then(|n| u32::try_from(n).ok())
        .ok_or_else(|| "audio exceeds WAV 32-bit size limit".to_string())?;
    let riff_size = data_bytes
        .checked_add(36)
        .ok_or_else(|| "audio exceeds WAV RIFF size limit".to_string())?;
    let byte_rate = sample_rate
        .checked_mul(2)
        .ok_or_else(|| "sample rate overflow".to_string())?;

    let mut wav = Vec::with_capacity(44 + data_bytes as usize);
    wav.extend_from_slice(b"RIFF");
    wav.extend_from_slice(&riff_size.to_le_bytes());
    wav.extend_from_slice(b"WAVE");

    wav.extend_from_slice(b"fmt ");
    wav.extend_from_slice(&16u32.to_le_bytes());
    wav.extend_from_slice(&1u16.to_le_bytes());
    wav.extend_from_slice(&1u16.to_le_bytes());
    wav.extend_from_slice(&sample_rate.to_le_bytes());
    wav.extend_from_slice(&byte_rate.to_le_bytes());
    wav.extend_from_slice(&2u16.to_le_bytes());
    wav.extend_from_slice(&16u16.to_le_bytes());

    wav.extend_from_slice(b"data");
    wav.extend_from_slice(&data_bytes.to_le_bytes());

    for &sample in samples {
        let clamped = sample.clamp(-1.0, 1.0);
        let pcm = (clamped * 32767.0).round() as i16;
        wav.extend_from_slice(&pcm.to_le_bytes());
    }

    Ok(wav)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn limit_peak_scales_only_above_threshold() {
        let mut quiet = [0.25f32, -0.5, 0.75];
        limit_peak(&mut quiet).unwrap();
        assert_eq!(quiet, [0.25, -0.5, 0.75]);

        let mut loud = [0.5f32, -1.98, 0.99];
        limit_peak(&mut loud).unwrap();
        assert!((loud[1].abs() - PEAK_LIMIT).abs() < 1e-6);
        assert!((loud[0] - 0.25).abs() < 1e-6);

        let mut bad = [0.0f32, f32::NAN];
        assert!(limit_peak(&mut bad).is_err());
    }

    #[test]
    fn encode_pcm16_mono_wav_writes_valid_header_and_samples() {
        let samples = [0.0f32, 0.5, -0.5, 1.0, -1.0];
        let wav = encode_pcm16_mono_wav(&samples, 24_000).unwrap();
        assert_eq!(wav.len(), 44 + samples.len() * 2);
        assert_eq!(&wav[0..4], b"RIFF");
        assert_eq!(u32::from_le_bytes(wav[4..8].try_into().unwrap()), 36 + 10);
        assert_eq!(&wav[8..12], b"WAVE");
        assert_eq!(&wav[12..16], b"fmt ");
        assert_eq!(u32::from_le_bytes(wav[16..20].try_into().unwrap()), 16);
        assert_eq!(u16::from_le_bytes(wav[20..22].try_into().unwrap()), 1);
        assert_eq!(u16::from_le_bytes(wav[22..24].try_into().unwrap()), 1);
        assert_eq!(u32::from_le_bytes(wav[24..28].try_into().unwrap()), 24_000);
        assert_eq!(u32::from_le_bytes(wav[28..32].try_into().unwrap()), 48_000);
        assert_eq!(u16::from_le_bytes(wav[32..34].try_into().unwrap()), 2);
        assert_eq!(u16::from_le_bytes(wav[34..36].try_into().unwrap()), 16);
        assert_eq!(&wav[36..40], b"data");
        assert_eq!(u32::from_le_bytes(wav[40..44].try_into().unwrap()), 10);

        let pcm: Vec<i16> = wav[44..]
            .chunks_exact(2)
            .map(|c| i16::from_le_bytes([c[0], c[1]]))
            .collect();
        assert_eq!(pcm, vec![0, 16384, -16384, 32767, -32767]);
    }
}
