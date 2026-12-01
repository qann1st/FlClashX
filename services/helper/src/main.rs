#[cfg(not(any(
    all(feature = "windows-service", target_os = "windows"),
    any(target_os = "linux", target_os = "macos")
)))]
use crate::service::hub::run_service;
#[cfg(not(any(
    all(feature = "windows-service", target_os = "windows"),
    any(target_os = "linux", target_os = "macos")
)))]
use tokio::runtime::Runtime;

mod service;

#[cfg(all(feature = "windows-service", target_os = "windows"))]
pub fn main() -> anyhow::Result<()> {
    service::windows::main()
}

#[cfg(target_os = "linux")]
pub fn main() -> anyhow::Result<()> {
    service::linux::main()
}

#[cfg(not(any(
    all(feature = "windows-service", target_os = "windows"),
    any(target_os = "linux", target_os = "macos")
)))]
fn main() {
    if let Ok(rt) = Runtime::new() {
        rt.block_on(async {
            let _ = run_service().await;
        });
    }
}

#[cfg(target_os = "macos")]
pub fn main() -> anyhow::Result<()> {
    service::kill_switch::macos_main()
}
