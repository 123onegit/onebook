use std::collections::HashMap;
use std::fs::File;
use std::hint::black_box;
use std::io::{self, BufRead, BufReader, BufWriter, Write};
use std::time::Instant;

use serde::Serialize;
use serde_json::Value;

use zh_frontend::ZhFrontend;

fn run_batch_jsonl(fe: &ZhFrontend) -> io::Result<()> {
    let stdin = io::stdin();
    let stdout = io::stdout();
    let mut out = BufWriter::new(stdout.lock());

    for line_res in stdin.lock().lines() {
        let line = line_res?;
        let trimmed = line.trim_end_matches(&['\r', '\n'][..]);
        let text = if trimmed.starts_with('{') {
            if let Ok(Value::Object(map)) = serde_json::from_str::<Value>(trimmed) {
                map.get("text")
                    .and_then(|v| v.as_str())
                    .map(|s| s.to_string())
                    .unwrap_or_else(|| trimmed.to_string())
            } else {
                trimmed.to_string()
            }
        } else {
            trimmed.to_string()
        };

        let result = fe.frontend(&text);
        serde_json::to_writer(&mut out, &result)?;
        out.write_all(b"\n")?;
    }
    out.flush()
}

/// Parse one CPP sentence line containing `▁<target_char>▁` into `(clean_sent, char_idx, target_char)`.
fn parse_cpp_line(line: &str) -> Option<(String, usize, char)> {
    const MARKER: char = '▁';
    let chars: Vec<char> = line.chars().collect();
    let first = chars.iter().position(|&c| c == MARKER)?;
    let target = *chars.get(first + 1)?;
    let second = first + 2;
    if chars.get(second) != Some(&MARKER) {
        return None;
    }
    let mut clean = String::with_capacity(line.len());
    for (idx, &c) in chars.iter().enumerate() {
        if idx != first && idx != second {
            clean.push(c);
        }
    }
    Some((clean, first, target))
}

#[derive(Serialize)]
struct ErrorPattern {
    character: char,
    gold: String,
    pred: String,
    count: usize,
    examples: Vec<String>,
}

#[derive(Serialize)]
struct CppEvalReport {
    total: usize,
    correct: usize,
    errors: usize,
    accuracy: f64,
    elapsed_ms: f64,
    top_errors: Vec<ErrorPattern>,
}

fn run_cpp_eval(fe: &ZhFrontend, sent_path: &str, lb_path: &str, top_n: usize) -> io::Result<()> {
    let sents: Vec<String> = BufReader::new(File::open(sent_path)?)
        .lines()
        .collect::<io::Result<_>>()?;
    let labels: Vec<String> = BufReader::new(File::open(lb_path)?)
        .lines()
        .collect::<io::Result<_>>()?;

    assert_eq!(
        sents.len(),
        labels.len(),
        "sent ({}) and label ({}) line counts differ",
        sents.len(),
        labels.len()
    );

    let start = Instant::now();
    let mut total = 0usize;
    let mut correct = 0usize;
    let mut err_map: HashMap<(char, String, String), (usize, Vec<String>)> = HashMap::new();

    for (sent_raw, gold_raw) in sents.iter().zip(labels.iter()) {
        let gold = gold_raw.trim();
        let Some((clean, char_idx, target_char)) = parse_cpp_line(sent_raw.trim()) else {
            continue;
        };
        total += 1;
        let pred = fe.predict_char_pinyin_cpp(&clean, char_idx);
        if pred == gold {
            correct += 1;
        } else {
            let entry = err_map
                .entry((target_char, gold.to_string(), pred))
                .or_insert_with(|| (0, Vec::new()));
            entry.0 += 1;
            if entry.1.len() < 3 {
                let chars: Vec<char> = clean.chars().collect();
                let lo = char_idx.saturating_sub(8);
                let hi = (char_idx + 9).min(chars.len());
                let ctx: String = chars[lo..hi].iter().collect();
                entry.1.push(ctx);
            }
        }
    }
    let elapsed_ms = start.elapsed().as_secs_f64() * 1000.0;

    let mut patterns: Vec<ErrorPattern> = err_map
        .into_iter()
        .map(|((ch, gold, pred), (count, examples))| ErrorPattern {
            character: ch,
            gold,
            pred,
            count,
            examples,
        })
        .collect();
    patterns.sort_by(|a, b| b.count.cmp(&a.count));
    patterns.truncate(top_n);

    let report = CppEvalReport {
        total,
        correct,
        errors: total - correct,
        accuracy: if total > 0 {
            (correct as f64) * 100.0 / (total as f64)
        } else {
            0.0
        },
        elapsed_ms,
        top_errors: patterns,
    };

    println!("{}", serde_json::to_string_pretty(&report)?);
    Ok(())
}

#[derive(Serialize)]
struct BenchRun {
    run: usize,
    iters: usize,
    total_ms: f64,
    mean_us: f64,
    median_us: f64,
    p95_us: f64,
    total_symbols: usize,
    total_pinyin: usize,
    errors: usize,
}

#[derive(Serialize)]
struct BenchReport {
    init_ms: f64,
    sentences_loaded: usize,
    warmup: usize,
    iters: usize,
    runs: usize,
    per_run: Vec<BenchRun>,
    median_of_medians_us: f64,
    median_range_us: [f64; 2],
    median_of_means_us: f64,
    mean_range_us: [f64; 2],
    median_of_p95_us: f64,
    p95_range_us: [f64; 2],
    total_errors: usize,
}

fn percentile(sorted: &[f64], p: f64) -> f64 {
    if sorted.is_empty() {
        return 0.0;
    }
    let idx = ((sorted.len() - 1) as f64 * p).round() as usize;
    sorted[idx.min(sorted.len() - 1)]
}

fn run_bench(
    fe: &ZhFrontend,
    init_ms: f64,
    text_path: &str,
    warmup: usize,
    iters: usize,
    runs: usize,
) -> io::Result<()> {
    let raw_lines: Vec<String> = BufReader::new(File::open(text_path)?)
        .lines()
        .collect::<io::Result<_>>()?;
    let sentences: Vec<String> = raw_lines
        .into_iter()
        .map(|l| l.replace('▁', "").trim().to_string())
        .filter(|l| !l.is_empty())
        .collect();
    assert!(!sentences.is_empty(), "benchmark input file is empty");

    for i in 0..warmup {
        let s = &sentences[i % sentences.len()];
        black_box(fe.frontend(s));
    }

    let mut per_run = Vec::with_capacity(runs);
    let mut total_errors = 0usize;

    for r in 0..runs {
        let mut lat_us: Vec<f64> = Vec::with_capacity(iters);
        let mut total_symbols = 0usize;
        let mut total_pinyin = 0usize;
        let mut errors = 0usize;

        let run_start = Instant::now();
        for i in 0..iters {
            let s = &sentences[i % sentences.len()];
            let t0 = Instant::now();
            let out = black_box(fe.frontend(black_box(s)));
            let dt = t0.elapsed().as_secs_f64() * 1e6;
            lat_us.push(dt);
            if out.symbols.len() != out.tones.len() || out.symbols.is_empty() {
                errors += 1;
            }
            total_symbols += out.symbols.len();
            total_pinyin += out.pinyin.len();
        }
        let total_ms = run_start.elapsed().as_secs_f64() * 1000.0;
        let mean_us = (total_ms * 1000.0) / (iters as f64);
        lat_us.sort_by(|a, b| a.partial_cmp(b).unwrap());
        let median_us = percentile(&lat_us, 0.50);
        let p95_us = percentile(&lat_us, 0.95);
        total_errors += errors;

        per_run.push(BenchRun {
            run: r + 1,
            iters,
            total_ms,
            mean_us,
            median_us,
            p95_us,
            total_symbols,
            total_pinyin,
            errors,
        });
    }

    let mut medians: Vec<f64> = per_run.iter().map(|r| r.median_us).collect();
    let mut means: Vec<f64> = per_run.iter().map(|r| r.mean_us).collect();
    let mut p95s: Vec<f64> = per_run.iter().map(|r| r.p95_us).collect();
    medians.sort_by(|a, b| a.partial_cmp(b).unwrap());
    means.sort_by(|a, b| a.partial_cmp(b).unwrap());
    p95s.sort_by(|a, b| a.partial_cmp(b).unwrap());

    let report = BenchReport {
        init_ms,
        sentences_loaded: sentences.len(),
        warmup,
        iters,
        runs,
        per_run,
        median_of_medians_us: percentile(&medians, 0.5),
        median_range_us: [medians[0], *medians.last().unwrap()],
        median_of_means_us: percentile(&means, 0.5),
        mean_range_us: [means[0], *means.last().unwrap()],
        median_of_p95_us: percentile(&p95s, 0.5),
        p95_range_us: [p95s[0], *p95s.last().unwrap()],
        total_errors,
    };

    println!("{}", serde_json::to_string_pretty(&report)?);
    Ok(())
}

fn main() -> io::Result<()> {
    let args: Vec<String> = std::env::args().collect();
    if args.len() < 2 {
        eprintln!(
            "Usage:\n  zh-frontend --batch-jsonl\n  zh-frontend --cpp-eval <test.sent> <test.lb> [--top-errors N]\n  zh-frontend --bench <text_file> [--warmup N] [--iters N] [--runs N]"
        );
        std::process::exit(2);
    }

    match args[1].as_str() {
        "--batch-jsonl" => {
            let fe = ZhFrontend::new();
            run_batch_jsonl(&fe)
        }
        "--cpp-eval" => {
            if args.len() < 4 {
                eprintln!("--cpp-eval requires <test.sent> <test.lb>");
                std::process::exit(2);
            }
            let mut top_n = 15usize;
            let mut i = 4;
            while i + 1 < args.len() {
                if args[i] == "--top-errors" {
                    top_n = args[i + 1].parse().unwrap_or(15);
                    i += 2;
                } else {
                    i += 1;
                }
            }
            let fe = ZhFrontend::new();
            run_cpp_eval(&fe, &args[2], &args[3], top_n)
        }
        "--bench" => {
            if args.len() < 3 {
                eprintln!("--bench requires <text_file>");
                std::process::exit(2);
            }
            let mut warmup = 100usize;
            let mut iters = 1000usize;
            let mut runs = 7usize;
            let mut i = 3;
            while i + 1 < args.len() {
                match args[i].as_str() {
                    "--warmup" => {
                        warmup = args[i + 1].parse().unwrap_or(100);
                        i += 2;
                    }
                    "--iters" => {
                        iters = args[i + 1].parse().unwrap_or(1000);
                        i += 2;
                    }
                    "--runs" => {
                        runs = args[i + 1].parse().unwrap_or(7);
                        i += 2;
                    }
                    _ => {
                        i += 1;
                    }
                }
            }
            let init_start = Instant::now();
            let fe = ZhFrontend::new();
            let init_ms = init_start.elapsed().as_secs_f64() * 1000.0;
            run_bench(&fe, init_ms, &args[2], warmup, iters, runs)
        }
        other => {
            eprintln!("Unknown option: {other}");
            std::process::exit(2);
        }
    }
}
