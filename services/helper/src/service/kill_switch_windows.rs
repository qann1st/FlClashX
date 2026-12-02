use anyhow::{Context, Result};
use std::collections::BTreeSet;
use std::io;
use std::net::{IpAddr, Ipv4Addr, Ipv6Addr};
use std::ptr::{null, null_mut};
use windows_sys::core::GUID;
use windows_sys::Win32::Foundation::{ERROR_FILE_NOT_FOUND, FWP_E_ALREADY_EXISTS, HANDLE};
use windows_sys::Win32::NetworkManagement::{
    Dns::{
        DnsFree, DnsFreeRecordList, DnsQuery_W, DnsSectionAnswer, DNSREC_SECTION,
        DNS_QUERY_BYPASS_CACHE, DNS_TYPE_A, DNS_TYPE_AAAA,
    },
    IpHelper::IF_TYPE_PROP_VIRTUAL,
    WindowsFilteringPlatform::*,
};
use windows_sys::Win32::System::{Registry::*, Rpc::RPC_C_AUTHN_WINNT};

const PROVIDER: GUID = GUID::from_u128(0x3492d925_3670_47b3_b974_dc069636cbe7);
const SUBLAYER: GUID = GUID::from_u128(0x3f74283d_2d50_46a2_ae07_294f0ee67f1e);
const KEY: &str = r"SOFTWARE\FlClashX\KillSwitch";
const VALUE: &str = "State";

fn wide(value: &str) -> Vec<u16> {
    value.encode_utf16().chain([0]).collect()
}

pub(super) fn lookup_uncached(name: &str) -> Vec<IpAddr> {
    let name = wide(name);
    let mut addresses = Vec::new();
    for kind in [DNS_TYPE_A, DNS_TYPE_AAAA] {
        let mut records = null_mut();
        // SAFETY: name is nul terminated. DNSAPI owns the list until DnsFree.
        // A and AAAA records contain the same numeric data in either layout.
        unsafe {
            let status = DnsQuery_W(
                name.as_ptr(),
                kind,
                DNS_QUERY_BYPASS_CACHE,
                null_mut(),
                &mut records,
                null_mut(),
            );
            if status == 0 {
                let mut next = records;
                while let Some(record) = next.as_ref() {
                    if record.Flags.DW & DNSREC_SECTION == DnsSectionAnswer as u32
                        && record.wType == kind
                    {
                        if kind == DNS_TYPE_A {
                            addresses
                                .push(Ipv4Addr::from(record.Data.A.IpAddress.to_ne_bytes()).into());
                        } else {
                            addresses
                                .push(Ipv6Addr::from(record.Data.AAAA.Ip6Address.IP6Byte).into());
                        }
                    }
                    next = record.pNext;
                }
            }
            if !records.is_null() {
                DnsFree(records.cast(), DnsFreeRecordList);
            }
        }
    }
    addresses
}

fn checked(code: u32) -> Result<()> {
    if code == 0 {
        Ok(())
    } else {
        Err(io::Error::from_raw_os_error(code as i32).into())
    }
}

pub(super) fn read() -> Result<Option<Vec<u8>>> {
    let (key, value) = (wide(KEY), wide(VALUE));
    let mut bytes = vec![0u8; 1024 * 1024];
    let mut size = bytes.len() as u32;
    // SAFETY: strings are nul terminated and the output buffer has `size` bytes.
    let result = unsafe {
        RegGetValueW(
            HKEY_LOCAL_MACHINE,
            key.as_ptr(),
            value.as_ptr(),
            RRF_RT_REG_BINARY | RRF_SUBKEY_WOW6464KEY,
            null_mut(),
            bytes.as_mut_ptr().cast(),
            &mut size,
        )
    };
    if result == ERROR_FILE_NOT_FOUND {
        return Ok(None);
    }
    checked(result).context("read kill switch registry state")?;
    bytes.truncate(size as usize);
    Ok(Some(bytes))
}

pub(super) fn write(data: &[u8]) -> Result<()> {
    let (key, value) = (wide(KEY), wide(VALUE));
    let mut handle = 0;
    // SAFETY: all pointers come from live buffers. The key inherits HKLM ACLs.
    unsafe {
        checked(RegCreateKeyExW(
            HKEY_LOCAL_MACHINE,
            key.as_ptr(),
            0,
            null(),
            REG_OPTION_NON_VOLATILE,
            KEY_SET_VALUE | KEY_WOW64_64KEY,
            null(),
            &mut handle,
            null_mut(),
        ))?;
        let result = RegSetValueExW(
            handle,
            value.as_ptr(),
            0,
            REG_BINARY,
            data.as_ptr(),
            data.len() as u32,
        );
        RegCloseKey(handle);
        checked(result).context("save kill switch registry state")
    }
}

struct Engine(HANDLE);

impl Drop for Engine {
    fn drop(&mut self) {
        // SAFETY: the handle is owned here. Closing aborts an unfinished transaction.
        unsafe {
            FwpmEngineClose0(self.0);
        }
    }
}

pub(super) fn apply(addresses: &BTreeSet<IpAddr>) -> Result<()> {
    let mut handle = 0;
    // SAFETY: handles are scoped to this function. WFP copies the input structures
    // and their pointed-to data during the calls.
    unsafe {
        checked(FwpmEngineOpen0(
            null(),
            RPC_C_AUTHN_WINNT,
            null(),
            null(),
            &mut handle,
        ))
        .context("open Windows Filtering Platform")?;
        let _engine = Engine(handle);
        checked(FwpmTransactionBegin0(handle, 0))?;
        let mut name = wide("FlClashX Kill Switch");
        let mut provider = PROVIDER;
        if !addresses.is_empty() {
            let display = FWPM_DISPLAY_DATA0 {
                name: name.as_mut_ptr(),
                description: null_mut(),
            };
            let record = FWPM_PROVIDER0 {
                providerKey: PROVIDER,
                displayData: display,
                flags: FWPM_PROVIDER_FLAG_PERSISTENT,
                providerData: std::mem::zeroed(),
                serviceName: null_mut(),
            };
            let result = FwpmProviderAdd0(handle, &record, null_mut());
            if result != FWP_E_ALREADY_EXISTS as u32 {
                checked(result)?;
            }
            let layer = FWPM_SUBLAYER0 {
                subLayerKey: SUBLAYER,
                displayData: display,
                flags: FWPM_SUBLAYER_FLAG_PERSISTENT,
                providerKey: &mut provider,
                providerData: std::mem::zeroed(),
                weight: u16::MAX,
            };
            let result = FwpmSubLayerAdd0(handle, &layer, null_mut());
            if result != FWP_E_ALREADY_EXISTS as u32 {
                checked(result)?;
            }
        }
        for layer in [
            FWPM_LAYER_OUTBOUND_IPPACKET_V4,
            FWPM_LAYER_OUTBOUND_IPPACKET_V6,
        ] {
            clear_filters(handle, &mut provider, layer)?;
        }
        for address in addresses {
            add_filter(handle, &mut provider, name.as_mut_ptr(), *address)?;
        }
        checked(FwpmTransactionCommit0(handle)).context("commit Windows kill switch rules")
    }
}

unsafe fn clear_filters(handle: HANDLE, provider: &mut GUID, layer: GUID) -> Result<()> {
    let template = FWPM_FILTER_ENUM_TEMPLATE0 {
        providerKey: provider,
        layerKey: layer,
        enumType: FWP_FILTER_ENUM_FULLY_CONTAINED,
        flags: FWP_FILTER_ENUM_FLAG_INCLUDE_DISABLED,
        actionMask: u32::MAX,
        ..std::mem::zeroed()
    };
    let mut enumeration = 0;
    checked(FwpmFilterCreateEnumHandle0(
        handle,
        &template,
        &mut enumeration,
    ))?;
    let mut entries = null_mut();
    let mut count = 0;
    let mut result = checked(FwpmFilterEnum0(
        handle,
        enumeration,
        u32::MAX,
        &mut entries,
        &mut count,
    ));
    if result.is_ok() && count != 0 {
        for entry in std::slice::from_raw_parts(entries, count as usize) {
            result = checked(FwpmFilterDeleteById0(handle, (**entry).filterId));
            if result.is_err() {
                break;
            }
        }
    }
    if !entries.is_null() {
        FwpmFreeMemory0(&mut entries.cast());
    }
    FwpmFilterDestroyEnumHandle0(handle, enumeration);
    result
}

unsafe fn add_filter(
    handle: HANDLE,
    provider: &mut GUID,
    name: *mut u16,
    address: IpAddr,
) -> Result<()> {
    let mut bytes = FWP_BYTE_ARRAY16 {
        byteArray16: [0; 16],
    };
    let (layer, value) = match address {
        IpAddr::V4(address) => (
            FWPM_LAYER_OUTBOUND_IPPACKET_V4,
            FWP_CONDITION_VALUE0 {
                r#type: FWP_UINT32,
                Anonymous: FWP_CONDITION_VALUE0_0 {
                    uint32: u32::from(address),
                },
            },
        ),
        IpAddr::V6(address) => {
            bytes.byteArray16 = address.octets();
            (
                FWPM_LAYER_OUTBOUND_IPPACKET_V6,
                FWP_CONDITION_VALUE0 {
                    r#type: FWP_BYTE_ARRAY16_TYPE,
                    Anonymous: FWP_CONDITION_VALUE0_0 {
                        byteArray16: &mut bytes,
                    },
                },
            )
        }
    };
    let mut filters = [
        FWPM_FILTER_CONDITION0 {
            fieldKey: FWPM_CONDITION_IP_REMOTE_ADDRESS,
            matchType: FWP_MATCH_EQUAL,
            conditionValue: value,
        },
        // Wintun's NDIS interface type. The check runs on each outbound packet,
        // so an already established connection cannot retain a permit on the physical route.
        FWPM_FILTER_CONDITION0 {
            fieldKey: FWPM_CONDITION_INTERFACE_TYPE,
            matchType: FWP_MATCH_NOT_EQUAL,
            conditionValue: FWP_CONDITION_VALUE0 {
                r#type: FWP_UINT32,
                Anonymous: FWP_CONDITION_VALUE0_0 {
                    uint32: IF_TYPE_PROP_VIRTUAL,
                },
            },
        },
    ];
    let filter = FWPM_FILTER0 {
        displayData: FWPM_DISPLAY_DATA0 {
            name,
            description: null_mut(),
        },
        flags: FWPM_FILTER_FLAG_PERSISTENT,
        providerKey: provider,
        layerKey: layer,
        subLayerKey: SUBLAYER,
        numFilterConditions: filters.len() as u32,
        filterCondition: filters.as_mut_ptr(),
        action: FWPM_ACTION0 {
            r#type: FWP_ACTION_BLOCK,
            ..std::mem::zeroed()
        },
        ..std::mem::zeroed()
    };
    checked(FwpmFilterAdd0(handle, &filter, null_mut(), null_mut()))
        .context("add Windows kill switch rule")
}
