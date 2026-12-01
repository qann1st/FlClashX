#[cfg(not(target_os = "macos"))]
pub mod hub;
pub mod kill_switch;
mod kill_switch_presets;
#[cfg(target_os = "linux")]
pub mod linux;
#[cfg(any(all(feature = "windows-service", target_os = "windows"), test))]
pub mod owner;
#[cfg(all(feature = "windows-service", target_os = "windows"))]
pub mod peer;
#[cfg(all(feature = "windows-service", target_os = "windows"))]
pub mod windows;
