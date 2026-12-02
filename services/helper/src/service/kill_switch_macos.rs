use anyhow::{bail, Context, Result};
use std::collections::BTreeSet;
use std::fs::{self, File, OpenOptions};
use std::io::Write;
use std::net::IpAddr;
use std::os::fd::AsRawFd;
use std::os::unix::fs::{MetadataExt, OpenOptionsExt};
use std::path::Path;
use std::process::{Command, Output, Stdio};

const DIR: &str = "/var/db/com.follow.clashx.kill-switch";
const STATE: &str = "/var/db/com.follow.clashx.kill-switch/state.json";
const TOKEN: &str = "/var/db/com.follow.clashx.kill-switch/pf-token";
const LOCK: &str = "/var/db/com.follow.clashx.kill-switch/lock";
const HELPER: &str = "/var/db/com.follow.clashx.kill-switch/helper";
const PLIST: &str = "/Library/LaunchDaemons/com.follow.clashx.kill-switch.plist";
const LABEL: &str = "com.follow.clashx.kill-switch";
const ANCHOR: &str = "com.apple/000.flclashx-kill-switch";
const TABLE: &str = "flclashx_blocked";

pub(super) fn read() -> Result<Option<Vec<u8>>> {
    super::read_file(STATE)
}

pub(super) fn write(data: &[u8]) -> Result<()> {
    super::write_file(STATE, data)?;
    check(
        Command::new("/usr/sbin/chown")
            .args(["root:admin", STATE])
            .output()?,
        "set policy owner",
    )?;
    check(
        Command::new("/bin/chmod").args(["640", STATE]).output()?,
        "set policy permissions",
    )?;
    Ok(())
}

fn check(output: Output, operation: &str) -> Result<Output> {
    if !output.status.success() {
        bail!(
            "{operation}: {}",
            String::from_utf8_lossy(&output.stderr).trim()
        );
    }
    Ok(output)
}

fn pfctl(args: &[&str]) -> Result<Output> {
    check(Command::new("/sbin/pfctl").args(args).output()?, "pfctl")
}

fn tun_name(output: &str) -> Option<&str> {
    let mut name = None;
    for line in output.lines() {
        if !line.starts_with(char::is_whitespace) {
            name = line.split_once(':').map(|(name, _)| name).filter(|name| {
                name.strip_prefix("utun").is_some_and(|suffix| {
                    !suffix.is_empty() && suffix.bytes().all(|c| c.is_ascii_digit())
                })
            });
        }
        if line.trim_start().starts_with("inet 198.18.")
            || line.trim_start().starts_with("inet 198.19.")
            || line.trim_start().starts_with("inet6 fdfe:dcba:9876:")
        {
            if name.is_some() {
                return name;
            }
        }
    }
    None
}

pub(super) fn apply(addresses: &BTreeSet<IpAddr>) -> Result<()> {
    if addresses.is_empty() {
        pfctl(&["-a", ANCHOR, "-F", "rules"])?;
        if let Some(token) = super::read_file(TOKEN)? {
            pfctl(&["-a", ANCHOR, "-t", TABLE, "-T", "kill"]).ok();
            pfctl(&["-X", String::from_utf8(token)?.trim()]).ok();
            fs::remove_file(TOKEN)?;
        }
        return Ok(());
    }
    let main = pfctl(&["-sr"])?;
    if !String::from_utf8_lossy(&main.stdout).contains("anchor \"com.apple/*\"") {
        bail!("the macOS PF ruleset has no standard com.apple anchor");
    }
    let interfaces = check(
        Command::new("/sbin/ifconfig").output()?,
        "list network interfaces",
    )?;
    let interfaces = String::from_utf8_lossy(&interfaces.stdout);
    let on = tun_name(&interfaces)
        .map(|name| format!(" on ! {name}"))
        .unwrap_or_default();
    let addresses_text = addresses
        .iter()
        .map(ToString::to_string)
        .collect::<Vec<_>>()
        .join(", ");
    let rules = format!(
        "table <{TABLE}> persist {{ {addresses_text} }}\nblock return out quick{on} to <{TABLE}>\n"
    );
    let previous = pfctl(&["-a", ANCHOR, "-t", TABLE, "-T", "show"])
        .ok()
        .map(|output| {
            String::from_utf8_lossy(&output.stdout)
                .lines()
                .filter_map(|line| line.trim().parse::<IpAddr>().ok())
                .collect::<BTreeSet<_>>()
        })
        .unwrap_or_default();
    let mut child = Command::new("/sbin/pfctl")
        .args(["-a", ANCHOR, "-f", "-"])
        .stdin(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn()?;
    let written = child.stdin.take().unwrap().write_all(rules.as_bytes());
    check(child.wait_with_output()?, "load macOS kill switch anchor")?;
    written?;
    let references = pfctl(&["-s", "References"])?;
    let references = format!(
        "{} {}",
        String::from_utf8_lossy(&references.stdout),
        String::from_utf8_lossy(&references.stderr)
    );
    let token = super::read_file(TOKEN)?
        .map(String::from_utf8)
        .transpose()?;
    if !token
        .as_deref()
        .is_some_and(|token| references.split_whitespace().any(|value| value == token))
    {
        let output = pfctl(&["-E"])?;
        let stdout = String::from_utf8_lossy(&output.stdout);
        let stderr = String::from_utf8_lossy(&output.stderr);
        let token = stdout
            .lines()
            .chain(stderr.lines())
            .filter_map(|line| line.split_once(':'))
            .find_map(|(name, token)| (name.trim() == "Token").then_some(token.trim()))
            .context("macOS PF did not return an enable token")?;
        super::write_file(TOKEN, token.trim().as_bytes())?;
    }
    // PF consults existing state before filter rules. Clear states to newly
    // blocked destinations without flushing other applications' connections.
    for address in addresses.difference(&previous) {
        let source = if address.is_ipv4() {
            "0.0.0.0/0"
        } else {
            "::/0"
        };
        pfctl(&["-k", source, "-k", &address.to_string()])?;
    }
    Ok(())
}

fn lock() -> Result<File> {
    if unsafe { libc::geteuid() } != 0 {
        bail!("administrator privileges are required");
    }
    match fs::create_dir(DIR) {
        Ok(()) => {}
        Err(error) if error.kind() == std::io::ErrorKind::AlreadyExists => {}
        Err(error) => return Err(error.into()),
    }
    let metadata = fs::symlink_metadata(DIR)?;
    if !metadata.is_dir() || metadata.uid() != 0 || metadata.mode() & 0o022 != 0 {
        bail!("unsafe kill switch directory: {DIR}");
    }
    check(
        Command::new("/usr/sbin/chown")
            .args(["root:admin", DIR])
            .output()?,
        "set helper directory owner",
    )?;
    check(
        Command::new("/bin/chmod").args(["750", DIR]).output()?,
        "set helper directory permissions",
    )?;
    let file = OpenOptions::new()
        .write(true)
        .create(true)
        .truncate(false)
        .custom_flags(libc::O_NOFOLLOW)
        .mode(0o600)
        .open(LOCK)?;
    if unsafe { libc::flock(file.as_raw_fd(), libc::LOCK_EX) } != 0 {
        return Err(std::io::Error::last_os_error()).context("lock kill switch settings");
    }
    Ok(file)
}

fn install_refresh_job() -> Result<()> {
    let current = std::env::current_exe()?;
    if fs::read(&current)? != fs::read(HELPER).unwrap_or_default() {
        check(
            Command::new("/usr/bin/install")
                .args(["-S", "-o", "root", "-g", "wheel", "-m", "755"])
                .arg(current)
                .arg(HELPER)
                .output()?,
            "install kill switch helper",
        )?;
    }
    if !Path::new(PLIST).is_file() {
        super::write_file(PLIST, format!(r#"<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>Label</key><string>{LABEL}</string>
<key>ProgramArguments</key><array><string>{HELPER}</string><string>kill-switch-refresh</string></array>
<key>RunAtLoad</key><true/>
<key>StartInterval</key><integer>30</integer>
</dict></plist>"#).as_bytes())?;
        check(
            Command::new("/bin/chmod").args(["644", PLIST]).output()?,
            "set launch daemon permissions",
        )?;
    }
    let mut launchctl = Command::new("/bin/launchctl");
    let job = format!("system/{LABEL}");
    if !launchctl.args(["print", &job]).output()?.status.success() {
        check(
            Command::new("/bin/launchctl")
                .args(["bootstrap", "system", PLIST])
                .output()?,
            "start kill switch launch daemon",
        )?;
    }
    Ok(())
}

fn remove_refresh_job() -> Result<()> {
    if !Path::new(PLIST).is_file() {
        return Ok(());
    }
    let job = format!("system/{LABEL}");
    if Command::new("/bin/launchctl")
        .args(["print", &job])
        .output()?
        .status
        .success()
    {
        check(
            Command::new("/bin/launchctl")
                .args(["bootout", &job])
                .output()?,
            "unload kill switch launch daemon",
        )?;
    }
    fs::remove_file(PLIST)?;
    Ok(())
}

pub(crate) fn main() -> Result<()> {
    let mut args = std::env::args().skip(1);
    let command = args.next();
    let payload = args.next();
    if args.next().is_some() {
        bail!("unexpected helper argument");
    }
    let runtime = tokio::runtime::Runtime::new()?;
    match (command.as_deref(), payload) {
        (Some("kill-switch-status"), None) => {
            println!(
                "{}",
                serde_json::to_string(&runtime.block_on(super::settings())?)?
            );
        }
        (Some("kill-switch-set"), Some(payload)) => {
            if payload.len() > 20 * 1024 {
                bail!("kill switch request is too large");
            }
            let mut settings: super::Settings = serde_json::from_str(&payload)?;
            settings.validate()?;
            let _guard = lock()?;
            if settings.enabled {
                install_refresh_job()?;
            }
            let saved = runtime.block_on(super::set_settings(settings))?;
            if !saved.enabled {
                remove_refresh_job()?;
            }
            println!("{}", serde_json::to_string(&saved)?);
        }
        (Some("kill-switch-refresh"), None) => {
            let _guard = lock()?;
            super::restore()?;
            runtime.block_on(super::refresh(false))?;
        }
        _ => bail!("invalid kill switch helper command"),
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn recognizes_the_utun_with_the_core_address() {
        assert_eq!(tun_name("en0: flags=1\n\tinet 198.18.0.1 netmask 0xffff0000\nutun4: flags=1\n\tinet6 fdfe:dcba:9876::1 prefixlen 126\n"), Some("utun4"));
        assert_eq!(
            tun_name("en0: flags=1\n\tinet 198.18.0.1 netmask 0xffff0000\n"),
            None
        );
    }
}
