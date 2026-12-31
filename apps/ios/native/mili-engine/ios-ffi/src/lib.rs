//! iOS 静态库门面：只产出 staticlib（cdylib 在 iOS 目标不被 Cargo 支持），并导出 mili-engine 的 C ABI。
pub use mili_engine::capi::*;
