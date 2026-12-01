use anyhow::{bail, Context, Result};
use std::collections::BTreeSet;
use std::io::Write;
use std::net::IpAddr;
use std::process::{Command, Stdio};

const PATH: &str = "/var/lib/flclashx-kill-switch.json";
const TABLE: &str = "inet flclashx_kill_switch";

pub(super) fn read() -> Result<Option<Vec<u8>>> {
    super::read_file(PATH)
}

pub(super) fn write(data: &[u8]) -> Result<()> {
    super::write_file(PATH, data)
}

pub(super) fn apply(addresses: &BTreeSet<IpAddr>) -> Result<()> {
    let nft = ["/usr/sbin/nft", "/usr/bin/nft", "/sbin/nft", "/bin/nft"]
        .into_iter()
        .find(|path| std::path::Path::new(path).is_file());
    let Some(nft) = nft else {
        if addresses.is_empty() {
            return Ok(());
        }
        bail!("nftables is required for Kill Switch");
    };
    let mut child = Command::new(nft)
        .args(["-f", "-"])
        .stdin(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn()
        .context("run nftables")?;
    let written = child
        .stdin
        .take()
        .unwrap()
        .write_all(rules(addresses).as_bytes());
    let output = child.wait_with_output()?;
    if !output.status.success() {
        bail!(
            "nftables: {}",
            String::from_utf8_lossy(&output.stderr).trim()
        );
    }
    written.context("write nftables rules")
}

fn rules(addresses: &BTreeSet<IpAddr>) -> String {
    let mut rules = format!("add table {TABLE}\ndelete table {TABLE}\n");
    if addresses.is_empty() {
        return rules;
    }
    rules.push_str(&format!("table {TABLE} {{\n"));
    for (name, ipv4, address_type) in [
        ("blocked4", true, "ipv4_addr"),
        ("blocked6", false, "ipv6_addr"),
    ] {
        let values = addresses
            .iter()
            .filter(|addr| addr.is_ipv4() == ipv4)
            .map(ToString::to_string)
            .collect::<Vec<_>>();
        rules.push_str(&format!("set {name} {{ type {address_type}; "));
        if !values.is_empty() {
            rules.push_str(&format!("elements = {{ {} }}; ", values.join(", ")));
        }
        rules.push_str("}\n");
    }
    // A packet actually routed into a TUN device is allowed. A direct dial
    // from mihomo still takes the real interface and hits the same block.
    rules.push_str("chain output {\n type filter hook output priority -5; policy accept;\n\
        meta oifkind \"tun\" return\n ip daddr @blocked4 reject\n ip6 daddr @blocked6 reject\n}\n}\n");
    rules
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn replacement_only_touches_own_table_and_filters_both_families() {
        assert_eq!(
            rules(&BTreeSet::new()),
            format!("add table {TABLE}\ndelete table {TABLE}\n")
        );
        let text = rules(&["1.1.1.1".parse().unwrap(), "2001:db8::1".parse().unwrap()].into());
        assert!(text.contains("elements = { 1.1.1.1 };"));
        assert!(text.contains("elements = { 2001:db8::1 };"));
        assert!(text.find("oifkind").unwrap() < text.find("daddr").unwrap());
        assert!(!text.contains("flush ruleset"));
    }
}
