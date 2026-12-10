# network_manager

Idiomatic Ruby interface to Linux [NetworkManager](https://networkmanager.dev) over
its D-Bus API: inspect devices, manage connection profiles, join Wi-Fi networks and
react to network changes. Pure Ruby; it doesn't call `nmcli`.

> **Version 0.9:** complete, but the API may still change before 1.0. See the
> [changelog](CHANGELOG.md).

```ruby
require "network_manager"

nm = NetworkManager.connect
nm.state                                        # => :connected_global
nm.device("eth0").ip4_config&.addresses         # => ["10.0.0.5/24"]
nm.wifi.connect("Home", password: "hunter22")
nm.on(:connectivity_changed) { |state| puts state }
```

## Contents

- [Installation](#installation)
- [Inspect the network](#inspect-the-network)
- [Connection profiles](#connection-profiles)
- [Wi-Fi](#wi-fi)
- [Events](#events)
- [Threads](#threads)
- [Errors](#errors)
- [Permissions](#permissions)
- [Examples](#examples)
- [Not supported yet](#not-supported-yet)

## Installation

Requirements: Linux, NetworkManager 1.30 or later (tested with 1.46), Ruby 3.2 or later.

Add the gem to your Gemfile, or run `gem install network_manager`:

```ruby
gem "network_manager", "~> 0.9.0"
```

## Inspect the network

```ruby
nm = NetworkManager.connect
nm.version             # => "1.46.0"
nm.connectivity        # => :full, :portal, :limited, :none
nm.primary_connection  # => the connection with the default route, or nil

nm.devices.each { |device| puts "#{device.interface}: #{device.type}, #{device.state}" }

eth0 = nm.device("eth0")  # nil if there is no such device
config = eth0.ip4_config  # nil if it has no IPv4 address
config.addresses          # => ["10.0.0.5/24"]
config.gateway            # => "10.0.0.1"
config.dns                # => ["1.1.1.1"]
```

Objects are live: each call returns the current value. States are symbols. A value
this gem doesn't know, from a newer NetworkManager, is returned as an Integer.

To turn things off and on:

```ruby
nm.wireless_enabled = false
nm.networking_enabled = false  # disconnects everything
eth0.disconnect
```

## Connection profiles

A profile is a saved set of settings, which can be activated on a device.

```ruby
nm.settings.connections.map(&:id)           # => ["Wired connection 1", "Home"]
office = nm.settings.find(id: "office")     # or uuid:; nil if there is none
office.settings[:ipv4]                      # => {method: :auto, ...}

office = nm.settings.add(
  type: :ethernet, id: "office", interface_name: "eth0",
  ipv4: {addresses: ["10.0.0.5/24"], gateway: "10.0.0.1", dns: ["1.1.1.1"]}
)
office.update(ipv4: {dns: ["9.9.9.9"]})     # everything else is kept
office.update(ipv6: nil)                    # nil removes
office.delete
```

NetworkManager may activate a new profile right away. Pass
`connection: {autoconnect: false}` to prevent that, and `persist: false` to keep a
profile in memory only.

[docs/SETTINGS.md](docs/SETTINGS.md) lists the settings and the format of their values.

Activate a profile, and wait for the result:

```ruby
active = nm.activate(office, device: nm.device("eth0"), wait: true)
active.ip4_config.addresses  # => ["10.0.0.5/24"]
active.deactivate
```

Without `wait: true`, `activate` returns at once and the connection may still fail.

Passwords are only read when you ask for them, and don't show up in logs:

```ruby
secret = nm.settings.find(id: "Home").secrets(:wifi_security)[:psk]
secret         # => #<NetworkManager::Secret [REDACTED]>
secret.reveal  # => "hunter22"
```

## Wi-Fi

```ruby
wlan = nm.device("wlan0")
wlan.scan  # takes some 10 seconds

nm.wifi.networks.each do |network|
  puts "#{network.ssid}: #{network.strength}%, #{network.security}"
end

nm.wifi.connect("Home", password: "hunter22")
nm.wifi.connect("Home")  # later: uses the saved profile
nm.wifi.disconnect
```

`connect` supports open, WPA2 and WPA3 networks with a password. It waits until the
connection is up. If the password is wrong, it raises `ActivationFailed` with the
reason `:no_secrets` and leaves no broken profile behind:

```ruby
begin
  nm.wifi.connect("Home", password: password)
rescue NetworkManager::ActivationFailed => e
  raise unless e.reason == :no_secrets
  puts "Wrong password?"
end
```

Finding this out takes about 5 seconds, or about 25 with WPA3 or when trying again
at once. A very weak signal can look like a wrong password.

Enterprise (802.1X) and WEP networks need an existing profile.

## Events

Subscribe with `on`, then run the event loop, either in the background or blocking:

```ruby
nm.on(:device_added) { |device| puts "New device: #{device.interface}" }
subscription = nm.device("eth0").on(:state_changed) do |new, old, reason|
  puts "eth0: #{old} -> #{new} (#{reason})"
end

nm.run_in_background
# ...
subscription.cancel
nm.stop
```

```ruby
trap("INT") { nm.stop }
nm.run  # blocks until stop is called
```

| Object | Events |
|---|---|
| Client (`nm`) | `:state_changed`, `:connectivity_changed`, `:device_added`, `:device_removed` |
| Device | `:state_changed` |
| `nm.settings` | `:connection_added`, `:connection_removed` |
| Saved profile | `:updated` |
| Active connection | `:state_changed` |
| All of them | `:properties_changed`, with the names of what changed |

The documentation of each class describes the arguments. Good to know:

- Events are only received while the loop runs. Earlier ones are not delivered later.
- Don't read from a removed device or profile. It equals the object you already
  have, so you can look up what you know about it in a Hash.
- An exception in a callback doesn't end the loop. It is printed to stderr, or passed
  to the block given to `nm.on_error`.

## Threads

A client and its objects can be used from several threads. Calls take turns, so a
slow one delays the others.

Callbacks run on the thread of the event loop, one after the other. They may use the
whole API, but a slow callback delays all later events. While the loop runs,
properties are cached and kept current, so reading them is cheap.

Waiting (`activate(wait: true)`, `wait_until_activated`, `scan`, `wifi.connect`)
works with and without the event loop.

## Errors

All errors are subclasses of `NetworkManager::Error`:

| Error | Meaning |
|---|---|
| `DaemonUnavailable` | NetworkManager or the system bus can't be reached |
| `UnsupportedVersion` | NetworkManager is older than 1.30 |
| `PermissionDenied` | Not allowed; see [Permissions](#permissions) |
| `NotFound` | The device, profile or network doesn't exist (any more) |
| `InvalidSettings` | Invalid profile settings; the message names the property |
| `InvalidArguments` | NetworkManager rejected other arguments |
| `InvalidState` | Not possible now, e.g. the device is already disconnected |
| `NotSupported` | NetworkManager or this gem doesn't support it |
| `ActivationFailed` | A connection failed; see `reason`, e.g. `:no_secrets` |
| `Timeout` | It took too long. An activation goes on; call `deactivate` to end it |
| `DBusError` | Any other D-Bus error; see `dbus_name` |

Wrong use of the API, like an unknown event name, raises `ArgumentError`.

## Permissions

NetworkManager asks [polkit](https://polkit.pages.freedesktop.org/polkit/) whether
the calling process may change things. Reading state never needs extra
permissions, but changes (turning Wi-Fi off, editing profiles, connecting) may be
denied. That depends on your distro's defaults and on whether the process runs in
an active desktop session, over SSH, or as a system service.

When polkit says no, the gem raises `NetworkManager::PermissionDenied`. To see what
the current process may do:

```ruby
nm = NetworkManager.connect
nm.permissions                    # => {"org.freedesktop.NetworkManager.enable-disable-wifi" => :yes, ...}
nm.permitted?(:enable_disable_wifi) # => true
```

`:auth` means the action is allowed after the user authenticates. That only works
when a polkit agent can prompt them, which is usually not the case for scripts or
services.

To let a group of users manage networking without prompts, add a polkit rule as
root, e.g. `/etc/polkit-1/rules.d/50-network-manager.rules`:

```javascript
polkit.addRule(function (action, subject) {
  if (action.id.indexOf("org.freedesktop.NetworkManager.") === 0 &&
      subject.isInGroup("netdev")) {
    return polkit.Result.YES;
  }
});
```

Create the group and add users to it if needed (`sudo groupadd -f netdev && sudo usermod -aG netdev $USER`).
Narrow the `action.id` check if you only want to allow specific actions.

## Examples

Run them from a checkout with `bundle exec ruby -Ilib examples/status.rb`:

- [status.rb](examples/status.rb) shows all devices and their addresses
- [wifi_scan.rb](examples/wifi_scan.rb) lists the Wi-Fi networks in range
- [wifi_connect.rb](examples/wifi_connect.rb) joins one
- [profiles.rb](examples/profiles.rb) lists profiles, and creates and deletes one
- [monitor.rb](examples/monitor.rb) prints events until you press Ctrl-C

## Not supported yet

- Joining enterprise Wi-Fi (802.1X), and hotspots
- Creating VPN, mobile broadband, bridge, bond and VLAN profiles. Existing ones can
  be read, changed and activated.
- Answering NetworkManager's requests for passwords (a secret agent)

## Development

`bundle exec rake` runs the linter and the unit tests, which need no NetworkManager.
[docs/TESTING.md](docs/TESTING.md) describes the integration tests, and
[CONTRIBUTING.md](CONTRIBUTING.md) how to contribute.

## License

[MIT](LICENSE.txt)
