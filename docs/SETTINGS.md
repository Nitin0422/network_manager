# Connection settings

A profile's settings are a Hash of settings, each a Hash of properties. The same
format is used everywhere: `Connection#settings` returns it, and `Settings#add`,
`Connection#update` and `Wifi#connect` accept it.

```ruby
{
  connection: {id: "office", type: :ethernet, interface_name: "eth0"},
  ipv4: {method: :manual, addresses: ["10.0.0.5/24"], gateway: "10.0.0.1", dns: ["1.1.1.1"]},
  ipv6: {method: :auto}
}
```

The meaning of every property is described in the
[NetworkManager documentation](https://networkmanager.dev/docs/api/latest/nm-settings-dbus.html).

## Rules

- **Names** are NetworkManager's, with underscores for dashes. The exceptions are the
  setting names `:ethernet`, `:wifi` and `:wifi_security`, and `:addresses` and
  `:routes`, which stand for `address-data` and `route-data`.
- **Symbols** stand for NetworkManager's constants, e.g. `:wpa_psk` for `wpa-psk`.
- **Defaults are left out** by NetworkManager when reading. For example, a missing
  `:autoconnect` means `true`.
- **Secrets** are never part of `Connection#settings`. Read them with
  `Connection#secrets`. They are `NetworkManager::Secret` objects, which only show
  their value when you call `reveal`.
- **DNS servers** may have a name for DNS over TLS: `"1.1.1.1#cloudflare-dns.com"`.
  This needs a recent NetworkManager.

## Other settings and properties

Anything not listed below is read as a `NetworkManager::RawValue`, which keeps its
exact D-Bus type, and is preserved by `Connection#update`. To set such a property,
pass a `RawValue` with its
[D-Bus type](https://dbus.freedesktop.org/doc/dbus-specification.html#type-system):

```ruby
connection.update(connection: {lldp: NetworkManager::RawValue.new("i", 1)})
```

## `:connection`

NetworkManager name: `connection`

| Property | Value |
|---|---|
| `:id` | String |
| `:uuid` | String |
| `:type` | Symbol: `:ethernet`, `:wifi`, ... |
| `:interface_name` | String |
| `:autoconnect` | true / false |
| `:autoconnect_priority` | Integer |
| `:autoconnect_retries` | Integer |
| `:permissions` | Array of Strings |
| `:zone` | String |
| `:master` | String |
| `:slave_type` | String |
| `:secondaries` | Array of Strings |
| `:stable_id` | String |
| `:metered` | Integer |
| `:multi_connect` | Integer |
| `:auth_retries` | Integer |
| `:wait_device_timeout` | Integer |
| `:gateway_ping_timeout` | Integer |
| `:read_only` | true / false |
| `:timestamp` | Integer |

## `:ethernet`

NetworkManager name: `802-3-ethernet`

| Property | Value |
|---|---|
| `:mac_address` | String, `"AA:BB:CC:DD:EE:FF"` |
| `:assigned_mac_address` | String |
| `:mac_address_blacklist` | Array of Strings |
| `:mtu` | Integer |
| `:auto_negotiate` | true / false |
| `:speed` | Integer |
| `:duplex` | String |
| `:wake_on_lan` | Integer |
| `:port` | String |

## `:wifi`

NetworkManager name: `802-11-wireless`

| Property | Value |
|---|---|
| `:ssid` | String |
| `:mode` | Symbol |
| `:band` | String |
| `:channel` | Integer |
| `:bssid` | String, `"AA:BB:CC:DD:EE:FF"` |
| `:hidden` | true / false |
| `:mac_address` | String, `"AA:BB:CC:DD:EE:FF"` |
| `:assigned_mac_address` | String |
| `:mac_address_blacklist` | Array of Strings |
| `:mtu` | Integer |
| `:powersave` | Integer |
| `:seen_bssids` | Array of Strings |
| `:security` | String |

## `:wifi_security`

NetworkManager name: `802-11-wireless-security`

| Property | Value |
|---|---|
| `:key_mgmt` | Symbol |
| `:auth_alg` | String |
| `:proto` | Array of Strings |
| `:pairwise` | Array of Strings |
| `:group` | Array of Strings |
| `:pmf` | Integer |
| `:fils` | Integer |
| `:psk` | String or `Secret`; read as `Secret` |
| `:psk_flags` | Integer |
| `:wep_key0` | String or `Secret`; read as `Secret` |
| `:wep_key1` | String or `Secret`; read as `Secret` |
| `:wep_key2` | String or `Secret`; read as `Secret` |
| `:wep_key3` | String or `Secret`; read as `Secret` |
| `:wep_key_type` | Integer |
| `:wep_key_flags` | Integer |
| `:wep_tx_keyidx` | Integer |
| `:leap_username` | String |
| `:leap_password` | String or `Secret`; read as `Secret` |
| `:leap_password_flags` | Integer |
| `:wps_method` | Integer |

## `:ipv4`

NetworkManager name: `ipv4`

| Property | Value |
|---|---|
| `:method` | Symbol |
| `:gateway` | String |
| `:dns_search` | Array of Strings |
| `:dns_options` | Array of Strings |
| `:dns_priority` | Integer |
| `:ignore_auto_dns` | true / false |
| `:ignore_auto_routes` | true / false |
| `:never_default` | true / false |
| `:may_fail` | true / false |
| `:route_metric` | Integer |
| `:route_table` | Integer |
| `:dhcp_hostname` | String |
| `:dhcp_send_hostname` | true / false |
| `:dhcp_timeout` | Integer |
| `:addresses` | Array, `["10.0.0.5/24"]` |
| `:routes` | Array, `[{dest: "10.1.0.0/16", next_hop: "10.0.0.1", metric: 50}]` |
| `:dns` | Array, `["1.1.1.1"]` |
| `:dhcp_client_id` | String |

## `:ipv6`

NetworkManager name: `ipv6`

| Property | Value |
|---|---|
| `:method` | Symbol |
| `:gateway` | String |
| `:dns_search` | Array of Strings |
| `:dns_options` | Array of Strings |
| `:dns_priority` | Integer |
| `:ignore_auto_dns` | true / false |
| `:ignore_auto_routes` | true / false |
| `:never_default` | true / false |
| `:may_fail` | true / false |
| `:route_metric` | Integer |
| `:route_table` | Integer |
| `:dhcp_hostname` | String |
| `:dhcp_send_hostname` | true / false |
| `:dhcp_timeout` | Integer |
| `:addresses` | Array, `["fd00::5/64"]` |
| `:routes` | Array, `[{dest: "fd01::/64", next_hop: "fd00::1"}]` |
| `:dns` | Array, `["2606:4700:4700::1111"]` |
| `:addr_gen_mode` | Integer |
| `:ip6_privacy` | Integer |
| `:dhcp_duid` | String |
| `:token` | String |
