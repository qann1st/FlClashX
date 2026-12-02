use super::kill_switch_presets::{CLAUDE, CODEX, GEMINI};
use anyhow::{bail, Context, Result};
use serde::{Deserialize, Serialize};
use std::collections::{BTreeMap, BTreeSet};
use std::net::IpAddr;
use std::time::{Duration, SystemTime, UNIX_EPOCH};

#[cfg_attr(target_os = "linux", path = "kill_switch_linux.rs")]
#[cfg_attr(target_os = "macos", path = "kill_switch_macos.rs")]
#[cfg_attr(windows, path = "kill_switch_windows.rs")]
mod platform;

#[cfg(target_os = "macos")]
pub(crate) use platform::main as macos_main;

#[derive(Clone, Debug, Default, PartialEq, Deserialize, Serialize)]
#[serde(default, deny_unknown_fields)]
pub(super) struct Settings {
    enabled: bool,
    codex: bool,
    claude: bool,
    gemini: bool,
    custom: bool,
    domains: Vec<String>,
}

#[derive(Default, Deserialize, Serialize)]
struct State {
    settings: Settings,
    addresses: BTreeMap<String, BTreeMap<IpAddr, u64>>,
}

impl Settings {
    fn validate(&mut self) -> Result<()> {
        if self.domains.len() > 64 {
            bail!("at most 64 custom domains are supported");
        }
        for domain in &mut self.domains {
            *domain = domain.trim().trim_end_matches('.').to_ascii_lowercase();
            if domain.len() > 253
                || !domain.contains('.')
                || domain.parse::<IpAddr>().is_ok()
                || !domain.split('.').all(|label| {
                    !label.is_empty()
                        && label.len() <= 63
                        && !label.starts_with('-')
                        && !label.ends_with('-')
                        && label
                            .bytes()
                            .all(|c| c.is_ascii_alphanumeric() || c == b'-')
                })
            {
                bail!("invalid domain: {domain}");
            }
        }
        self.domains.sort_unstable();
        self.domains.dedup();
        if self.enabled && self.selected_domains().is_empty() {
            bail!("select a preset or enter a custom domain");
        }
        Ok(())
    }

    fn selected_domains(&self) -> BTreeSet<&str> {
        let mut domains = BTreeSet::new();
        if self.custom {
            domains.extend(self.domains.iter().map(String::as_str));
        }
        for (selected, preset) in [
            (self.codex, CODEX),
            (self.claude, CLAUDE),
            (self.gemini, GEMINI),
        ] {
            if selected {
                domains.extend(preset);
            }
        }
        domains
    }
}

impl State {
    fn read() -> Result<Self> {
        match platform::read()? {
            Some(data) => serde_json::from_slice(&data).context("read kill switch settings"),
            None => Ok(Self::default()),
        }
    }

    fn blocked(&self) -> BTreeSet<IpAddr> {
        if self.settings.enabled {
            self.addresses
                .values()
                .flat_map(|addresses| addresses.keys())
                .copied()
                .collect()
        } else {
            BTreeSet::new()
        }
    }

    fn checked_blocked(&self) -> Result<BTreeSet<IpAddr>> {
        let blocked = self.blocked();
        if self.settings.enabled && blocked.is_empty() {
            bail!("no real IP addresses resolved for the selected domains");
        }
        Ok(blocked)
    }

    async fn resolve(&mut self, bypass_cache: bool) {
        let domains = self.settings.selected_domains();
        self.addresses
            .retain(|name, _| domains.contains(name.as_str()));
        if !self.settings.enabled {
            return;
        }
        let now = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .unwrap_or_default()
            .as_secs();
        let mut lookups = tokio::task::JoinSet::new();
        for name in domains {
            let name = name.to_string();
            lookups.spawn(async move {
                let addresses: BTreeSet<_> = lookup_domain(format!("{name}."), bypass_cache)
                    .await
                    .into_iter()
                    .map(|addr| addr.to_canonical())
                    .filter(is_destination)
                    .take(64)
                    .collect();
                (name, addresses)
            });
        }
        let _ = tokio::time::timeout(Duration::from_secs(8), async {
            while let Some(Ok((name, addresses))) = lookups.join_next().await {
                if addresses.is_empty() {
                    continue;
                }
                let mut current: BTreeMap<_, _> =
                    addresses.into_iter().map(|addr| (addr, now)).collect();
                if let Some(previous) = self.addresses.get(&name) {
                    // A client may still hold the old DNS answer. Expire it once
                    // we have a fresh answer and the overlap has elapsed.
                    let old = previous
                        .iter()
                        .filter(|(addr, seen)| {
                            !current.contains_key(*addr) && now.saturating_sub(**seen) < 30 * 60
                        })
                        .take(64 - current.len())
                        .map(|(&addr, &seen)| (addr, seen))
                        .collect::<Vec<_>>();
                    current.extend(old);
                }
                self.addresses.insert(name, current);
            }
        })
        .await;
    }

    fn commit(&self, previous: &State) -> Result<()> {
        if self.settings.enabled || previous.settings.enabled {
            if let Err(error) = platform::apply(&self.checked_blocked()?) {
                platform::apply(&previous.checked_blocked()?)
                    .context("restore previous kill switch rules")?;
                return Err(error);
            }
        }
        if let Err(error) = platform::write(&serde_json::to_vec(self)?) {
            platform::apply(&previous.checked_blocked()?)
                .context("restore previous kill switch rules")?;
            return Err(error);
        }
        Ok(())
    }
}

async fn lookup_domain(name: String, bypass_cache: bool) -> Vec<IpAddr> {
    #[cfg(windows)]
    if bypass_cache {
        return tokio::task::spawn_blocking(move || platform::lookup_uncached(&name))
            .await
            .unwrap_or_default();
    }
    let _ = bypass_cache;
    // The trailing dot keeps the resolver from appending a search suffix.
    tokio::net::lookup_host((name, 0))
        .await
        .into_iter()
        .flatten()
        .map(|addr| addr.ip())
        .collect()
}

fn is_destination(addr: &IpAddr) -> bool {
    if addr.is_unspecified() || addr.is_loopback() || addr.is_multicast() {
        return false;
    }
    // The local resolver can be reached through mihomo's DNS hijack.
    match addr {
        IpAddr::V4(addr) => !addr.is_broadcast() && !matches!(addr.octets(), [198, 18 | 19, ..]),
        IpAddr::V6(addr) => !matches!(addr.segments(), [0xfdfe, 0xdcba, 0x9876, ..]),
    }
}

static UPDATE: tokio::sync::Mutex<()> = tokio::sync::Mutex::const_new(());

pub(super) async fn settings() -> Result<Settings> {
    let _guard = UPDATE.lock().await;
    Ok(State::read()?.settings)
}

pub(super) async fn set_settings(mut settings: Settings) -> Result<Settings> {
    settings.validate()?;
    let _guard = UPDATE.lock().await;
    let old = State::read()?;
    let mut next = State {
        settings,
        addresses: old.addresses.clone(),
    };
    next.resolve(false).await;
    if next.settings.enabled && next.settings.custom {
        if let Some(name) = next
            .settings
            .domains
            .iter()
            .find(|name| !next.addresses.contains_key(*name))
        {
            bail!("no real IP addresses resolved for {name}");
        }
    }
    next.commit(&old)?;
    Ok(next.settings)
}

pub(super) fn restore() -> Result<()> {
    let saved = State::read()?;
    if saved.settings.enabled {
        platform::apply(&saved.checked_blocked()?)?;
    }
    Ok(())
}

pub(super) async fn refresh(bypass_cache: bool) -> Result<()> {
    let _guard = UPDATE.lock().await;
    let old = State::read()?;
    if old.settings.enabled {
        let mut next = State {
            settings: old.settings.clone(),
            addresses: old.addresses.clone(),
        };
        next.resolve(bypass_cache).await;
        next.commit(&old)?;
    }
    Ok(())
}

#[cfg(not(target_os = "macos"))]
pub(super) fn start_maintenance() -> tokio::task::JoinHandle<()> {
    if let Err(error) = restore() {
        super::hub::log_message(format!("Kill Switch restore: {error:#}"));
    }
    tokio::spawn(maintain())
}

#[cfg(not(target_os = "macos"))]
pub(super) fn uninstall() -> Result<()> {
    let saved = State::read()?;
    if saved.settings.enabled {
        State::default().commit(&saved)?;
    }
    Ok(())
}

#[cfg(not(target_os = "macos"))]
async fn maintain() {
    let mut tick = tokio::time::interval(Duration::from_secs(60));
    loop {
        tick.tick().await;
        if let Err(error) = refresh(false).await {
            super::hub::log_message(format!("Kill Switch refresh: {error:#}"));
        }
    }
}

#[cfg(not(windows))]
fn read_file(path: &str) -> Result<Option<Vec<u8>>> {
    match std::fs::read(path) {
        Ok(data) => Ok(Some(data)),
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => Ok(None),
        Err(error) => Err(error).with_context(|| format!("read {path}")),
    }
}

#[cfg(not(windows))]
fn write_file(path: &str, data: &[u8]) -> Result<()> {
    use std::io::Write;
    use std::os::unix::fs::OpenOptionsExt;
    let pending = format!("{path}.pending");
    let mut file = std::fs::OpenOptions::new()
        .write(true)
        .create(true)
        .truncate(true)
        .custom_flags(libc::O_NOFOLLOW)
        .mode(0o600)
        .open(&pending)?;
    file.write_all(data)?;
    file.sync_all()?;
    std::fs::rename(pending, path).context("save kill switch settings")
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn an_enabled_policy_without_addresses_must_not_clear_the_firewall() {
        let state = State {
            settings: Settings {
                enabled: true,
                ..Settings::default()
            },
            ..State::default()
        };
        assert!(state.checked_blocked().is_err());
        assert!(State::default().checked_blocked().unwrap().is_empty());
    }

    #[test]
    fn validates_custom_names_and_includes_provider_endpoints() {
        let mut settings = Settings {
            enabled: true,
            codex: true,
            claude: true,
            gemini: true,
            custom: true,
            domains: vec![" Example.org. ".into(), "example.ORG".into()],
        };
        settings.validate().unwrap();
        assert_eq!(settings.domains, ["example.org"]);
        let domains = settings.selected_domains();
        for host in [
            "api.openai.com",
            "chatgpt.com",
            "api.anthropic.com",
            "generativelanguage.googleapis.com",
            "example.org",
        ] {
            assert!(domains.contains(host));
        }
        for invalid in [
            "http://example.org",
            "1.1.1.1",
            "some..org",
            "a.org\nblock out all",
            "*.example.org",
        ] {
            settings.domains = vec![invalid.into()];
            assert!(settings.validate().is_err(), "accepted {invalid}");
        }
    }

    #[test]
    fn filters_loopback_and_fake_ip_addresses() {
        for address in ["127.0.0.1", "198.18.0.35", "::1", "fdfe:dcba:9876::123"] {
            assert!(!is_destination(&address.parse().unwrap()));
        }
        for address in ["1.1.1.1", "10.20.30.40", "2001:4860:4860::8888"] {
            assert!(is_destination(&address.parse().unwrap()));
        }
    }
}
