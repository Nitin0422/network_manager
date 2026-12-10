# Task List: `network_manager` gem

Plan: [`plan.md`](plan.md) · Budget: 98 h tasks + 22 h contingency = 120 h

Standard verification commands (defined in T1):

- Lint: `bundle exec standardrb`
- Unit tests (no NetworkManager needed): `bundle exec rake test`
- Integration tests (real NM, throwaway devices): `bundle exec rake test:integration`
- Destructive integration tests: `NM_DESTRUCTIVE=1 bundle exec rake test:integration`
- Docs coverage: `bundle exec yard stats --list-undoc`
- Build: `gem build network_manager.gemspec`

---

## Phase 0 — Foundation (6 h)

### - [x] Task 1: Gem skeleton and tooling — 2 h

**Description:** Create the gem structure with metadata, dependencies and the
standard rake/lint/test/doc tasks so every later task has a working baseline.

**Acceptance criteria:**
- [x] `network_manager.gemspec` with MIT license, `required_ruby_version >= 3.2`, runtime dependency `ruby-dbus ~> 0.25`, dev deps (minitest, standard, yard, rake)
- [x] `rake` (default) runs lint + unit tests; `rake test:integration` runs `test/integration/**`
- [x] `NetworkManager::VERSION` defined; `require "network_manager"` loads cleanly

**Verification:**
- [x] `bundle exec rake` passes (with a placeholder test)
- [x] `gem build network_manager.gemspec` succeeds

**Dependencies:** None
**Files likely touched:** `network_manager.gemspec`, `Gemfile`, `Rakefile`, `lib/network_manager.rb`, `lib/network_manager/version.rb`, `.standard.yml`, `LICENSE.txt`, `test/test_helper.rb`
**Scope:** S

### - [x] Task 2: Local integration-test harness — 4 h

**Description:** Provide a repeatable, safe way to run real-daemon tests on the dev
machine: a setup script that prepares throwaway devices and polkit access, and test
helpers that guarantee cleanup and isolation from real interfaces.

**Acceptance criteria:**
- [x] `bin/setup-integration` (run with sudo) installs a polkit rule for a configurable group, creates a `dummy` link (`nmrb-dummy0`) and a `veth` pair, loads `mac80211_hwsim radios=4` (client `nmrb-wlan0` + 3 unmanaged radios running `hostapd`: open / WPA2 / WPA3 test APs), and disables NM auto-default profiles on test devices; `bin/teardown-integration` reverses it
- [x] Integration helper: skips the suite if NM is unavailable, deletes every `nmrb-test-*` profile after each test, and skips destructive tests unless `NM_DESTRUCTIVE=1`
- [x] `docs/TESTING.md` documents prerequisites (`hostapd`, `iw`), setup, and the safety rules

**Verification:**
- [x] Setup → `nmcli device` shows the test devices; teardown removes them
- [x] A sample integration test runs, and `nmcli connection` shows no leftover `nmrb-test-*` profiles

**Dependencies:** T1
**Files likely touched:** `bin/setup-integration`, `bin/teardown-integration`, `test/integration_helper.rb`, `docs/TESTING.md`, `test/integration/smoke_test.rb`
**Scope:** M

---

## Phase 1 — Core D-Bus layer (18 h)

### - [x] Task 3: Spike — ruby-dbus threading and signal model — 3 h

**Description:** Prove how ruby-dbus behaves when a main loop runs in a background
thread while other threads make method calls and property reads. Choose the
threading model before the event loop and proxies depend on it (risk R1).

**Acceptance criteria:**
- [x] Throwaway script demonstrates receiving NM signals in a background thread while the main thread makes concurrent method calls, or shows that this fails
- [x] Decision recorded in `docs/decisions/0001-threading.md`: shared connection vs separate connections vs command queue, with evidence
- [x] Spike code is not merged into `lib/` (kept in `spikes/` for reproducibility; excluded from the gem by the gemspec `files` list)

**Verification:**
- [x] Manual check: script runs for 2+ minutes while toggling a dummy device, with no deadlock and no lost replies
- [x] Decision record reviewed

**Dependencies:** T1
**Files likely touched:** `docs/decisions/0001-threading.md`, `spikes/threading.rb` (in repo, not in the gem)
**Scope:** S

**Outcome:** Split connections + FIFO lock + own event loop. Shared connection deadlocks on first call. See `docs/decisions/0001-threading.md`.

### - [x] Task 4: Bus connection, base proxy object and error mapping — 7 h

**Description:** Build the foundation every domain object uses: a `Bus` wrapper
around the ruby-dbus system bus, a `DBusObject` base class with property access and a
cache, D-Bus → Ruby exception translation, and the NM version gate.

**Acceptance criteria:**
- [x] `NetworkManager.connect` returns a client; raises `DaemonUnavailable` if NM is not on the bus, and `UnsupportedVersion` if NM < 1.30 (overridable)
- [x] `DBusObject` exposes typed property readers, `GetAll` caching with invalidation via `PropertiesChanged` (live reads when no loop is running), and object identity by path (`==`, `hash`)
- [x] Error hierarchy (`PermissionDenied`, `NotFound`, `InvalidSettings`, `ActivationFailed`, `Timeout`, `DBusError`) mapped from NM D-Bus error names, with unit tests for each mapping

**Verification:**
- [x] `bundle exec rake test` (mocked bus) passes
- [x] `bundle exec rake test:integration`: connect against the real daemon and read its `Version`

**Dependencies:** T3
**Files likely touched:** `lib/network_manager/bus.rb`, `lib/network_manager/dbus_object.rb`, `lib/network_manager/errors.rb`, `lib/network_manager.rb`, `test/support/fake_bus.rb`, `test/bus_test.rb`, `test/errors_test.rb`
**Scope:** M

**Outcome:** Raw messages with explicit signatures (no introspection). Added `InvalidState` and `NotSupported` to the error hierarchy (AD5). `FairLock` is tested with a deterministic barging test. 57 unit tests and 12 integration tests.

### - [x] Task 5: Settings codec (Ruby hash ↔ `a{sa{sv}}`) — 8 h

**Description:** A schema-driven codec that converts idiomatic Ruby hashes into
exactly-typed NM connection settings and back. This covers the `connection`,
`802-3-ethernet`, `802-11-wireless`, `802-11-wireless-security`, `ipv4` and `ipv6`
settings (risk R2).

**Acceptance criteria:**
- [x] Encodes the special types correctly: SSID and MAC (`ay`), `address-data`/`route-data` (`aa{sv}`), DNS (`dns-data` / `au` / `aay`), booleans, uint32, and symbol enums (`method: :manual`)
- [x] Decoding is lossless: unknown settings and keys read from NM pass through raw, so `decode → encode` produces the original structure
- [x] Secrets (`psk`, …) are excluded from `inspect`/`to_s` output

**Verification:**
- [x] Unit tests cover every schema key
- [x] Integration test: add an Ethernet and a Wi-Fi profile via the raw D-Bus call with encoded settings, read them back through `GetSettings`, and get identical decoded hashes

**Dependencies:** T4
**Files likely touched:** `lib/network_manager/settings_codec.rb`, `lib/network_manager/settings_schema.rb`, `test/settings_codec_test.rb`, `test/integration/settings_codec_integration_test.rb`
**Scope:** M

**Outcome:** Exact typed decoding via `Bus#call(exact: true)`. `Secret` and `RawValue` value types. The only keys dropped on read are NM's deprecated duplicates, verified key by key against real NM. 96 unit tests and 17 integration tests.

### Checkpoint M1: after Tasks 1–5
- [x] `bundle exec rake` and `bundle exec rake test:integration` pass
- [x] Threading decision recorded and reflected in `Bus`/`DBusObject`
- [x] Review: is the codec's hash shape the public API we want? (approved 2026-12-09)

---

## Phase 2 — Inspect and global control (12 h)

### - [x] Task 6: Client root — state, connectivity, global toggles, permissions — 5 h

**Description:** The `NetworkManager::Client` wraps the root NM object and provides
daemon-level information and controls.

**Acceptance criteria:**
- [x] Read: `version`, `state` (symbol), `connectivity`, `check_connectivity`, `networking_enabled?`, `wireless_enabled?`, `wireless_hardware_enabled?`, `primary_connection`, `active_connections`
- [x] Control: `networking_enabled=` (`Enable`), `wireless_enabled=`; raise `PermissionDenied` with a hint pointing to the polkit docs
- [x] `permissions` returns a hash like `{"org.freedesktop.NetworkManager.enable-disable-wifi" => :yes}` with symbol values

**Verification:**
- [x] Unit tests for each reader and for permission-denied handling
- [x] `NM_DESTRUCTIVE=1 bundle exec rake test:integration`: toggle the Wi-Fi radio off and on, and confirm it is restored (passed, run by owner 2026-12-10)

**Dependencies:** T4
**Files likely touched:** `lib/network_manager/client.rb`, `lib/network_manager/enums.rb`, `test/client_test.rb`, `test/integration/client_integration_test.rb`
**Scope:** M

**Outcome:** Added `permitted?`, `connectivity_check_enabled?` and a minimal `ActiveConnection` (T10 extends it). `PermissionDenied` messages point to the README "Permissions" section. Destructive Wi-Fi and networking toggle tests were first run on 2026-12-10, and passed.

### - [x] Task 7: Devices and IP configuration — 7 h

**Description:** Device proxies, with type-specific subclasses and IP configuration
objects, so users can inspect any interface and disconnect it.

**Acceptance criteria:**
- [x] `client.devices` / `client.device("eth0")` return `Device::Wired`, `Device::Wireless` or `Device::Generic` based on `DeviceType`; each exposes `interface`, `type`, `state`, `state_reason`, `managed?`, `autoconnect?`, `hw_address`, `active_connection`, `available_connections`
- [x] `device.ip4_config` / `ip6_config` expose `addresses` (with prefix), `gateway`, `dns`, `routes`; `nil` when unconfigured
- [x] `device.disconnect` works; `managed=` and `autoconnect=` are writable

**Verification:**
- [x] Unit tests for type dispatch and enum mapping
- [x] Integration: on `nmrb-dummy0` with a manual IPv4 profile, `ip4_config.addresses` matches; `disconnect` changes the state to `:disconnected`

**Outcome:** Device subclasses are chosen by type (veth → Wired, dummy and loopback → Generic). Added a minimal `Connection` (`settings`, `id`, `uuid`; T8 extends it). `client.device(name)` returns nil when missing. `ip4_config`/`ip6_config` return nil when there are no addresses. NetworkManager publishes IP config ~200 ms after the state change, both ways (documented; follow-up added to T13).

**Dependencies:** T6
**Files likely touched:** `lib/network_manager/device.rb`, `lib/network_manager/device/{wired,wireless,generic}.rb`, `lib/network_manager/ip_config.rb`, `test/device_test.rb`, `test/integration/device_integration_test.rb`
**Scope:** M

---

## Phase 3 — Connection profiles (20 h)

### - [x] Task 8: Settings collection and profile reading — 6 h

**Description:** Read access to saved connection profiles via NM's Settings object.

**Acceptance criteria:**
- [x] `client.settings.connections`, `find(uuid:)`, `find(id:)`, and `client.settings.hostname`
- [x] `Connection#settings` returns the decoded hash, with `id`, `uuid`, `type`, `autoconnect?`, `unsaved?`, `filename` and `flags` shortcuts
- [x] `Connection#secrets(setting)` returns secrets (via `GetSecrets`) only when called explicitly; raises `PermissionDenied` when not authorised

**Verification:**
- [x] Unit tests with a fake bus
- [x] Integration: profiles listed match `nmcli -t -f UUID connection`

**Outcome:** `find` returns nil when nothing matches; names are not unique, so `find(id:)` returns the first match. `secrets(setting)` returns only that setting's secrets, `{}` when none are available, and raises `NotFound` when the profile lacks the setting. `autoconnect?` is true when NetworkManager omits the key (its default). `flags` is an array of symbols (new `Enums.flags`). `PermissionDenied` for secrets is covered by unit tests only.

**Dependencies:** T5, T6
**Files likely touched:** `lib/network_manager/settings.rb`, `lib/network_manager/connection.rb`, `test/settings_test.rb`, `test/integration/settings_integration_test.rb`
**Scope:** M

### - [x] Task 9: Profile create, update, delete — 8 h

**Description:** Idiomatic creation and modification of Ethernet and Wi-Fi profiles,
with sensible defaults and validation errors surfaced clearly.

**Acceptance criteria:**
- [x] `settings.add(type: :ethernet | :wifi, id:, **opts, persist: true)` uses `AddConnection2` (in-memory when `persist: false`) and fills defaults (uuid, `interface-name`, IPv4 auto)
- [x] `connection.update(partial_hash)` deep-merges with the current settings and uses `Update2`, preserving unknown keys; `connection.delete`
- [x] Invalid settings raise `InvalidSettings`, including NM's property path and message

**Verification:**
- [x] Unit tests for defaults, merging and error mapping
- [x] Integration: create → update IPv4 to manual → read back → delete, for `nmrb-test-eth` and an `nmrb-test-wifi` profile; no leftover profiles

**Outcome:** `add` also takes `ssid:` and `password:` shortcuts (WPA2 by default; pass `key_mgmt: :sae` for WPA3). Static addresses imply `method: :manual`. `interface_name` has no default: without it the profile fits any interface. In `update`, nil removes a property or setting, and the profile stays on disk or in memory as it was. NetworkManager forgets all other secrets when an update contains one, so `update` carries them over. Codec errors no longer show rejected secret values.

**Dependencies:** T8
**Files likely touched:** `lib/network_manager/settings.rb`, `lib/network_manager/connection.rb`, `lib/network_manager/profile_builder.rb`, `test/profile_builder_test.rb`, `test/integration/profile_crud_integration_test.rb`
**Scope:** M

### - [x] Task 10: Activate, deactivate and active connections — 6 h

**Description:** Activate saved profiles on devices and inspect or tear down active
connections.

**Acceptance criteria:**
- [x] `client.activate(connection, device: nil)` returns an `ActiveConnection`; `client.deactivate(active)` and `active.deactivate`
- [x] `ActiveConnection` exposes `id`, `uuid`, `type`, `state`, `state_reason`, `devices`, `connection`, `default?`, `ip4_config`, `vpn?`
- [x] Activation errors (incompatible device, missing profile) raise typed exceptions

**Verification:**
- [x] Unit tests
- [x] Integration: activate `nmrb-test-eth` on `nmrb-veth0` → poll until `:activated` → deactivate

**Outcome:** Tested on `nmrb-veth0`, because NetworkManager rejects Ethernet profiles on dummy devices. It also reports incompatible devices as "unknown connection/device", so `activate` checks that both exist and raises `ActivationFailed` (`NotFound` only when one is really missing). `state` is `:deactivated` once NetworkManager has removed the object. `state_reason` is the device's reason: the active connection's own reason is only sent in its `StateChanged` signal, which T12/T13 must use. `type` now returns symbols like `Connection#type`.

**Dependencies:** T7, T9
**Files likely touched:** `lib/network_manager/active_connection.rb`, `lib/network_manager/client.rb`, `test/active_connection_test.rb`, `test/integration/activation_integration_test.rb`
**Scope:** M

### Checkpoint M2: after Tasks 6–10 (end of week 1)
- [x] All unit and integration tests pass; `standardrb` is clean (opt-in destructive tests not run)
- [x] End to end on `nmrb-veth0`: inspect → create profile → activate → read IP config → deactivate → delete
- [ ] Hours spent vs 56 h planned; apply the descope order if more than 8 h over

---

## Phase 4 — Monitoring (16 h)

### - [x] Task 11: Event loop — `run`, `run_in_background`, `stop` — 6 h

**Description:** Implement the event loop according to the T3 decision: a blocking
loop and a single managed background thread, both stoppable, with the property cache
kept live while the loop runs.

**Acceptance criteria:**
- [x] `client.run` blocks until `client.stop` (callable from a callback or another thread); `run_in_background` returns immediately and `stop` joins the thread within 1 s
- [x] API calls from the main thread are safe while the background loop runs, as decided in T3
- [x] Exceptions raised in callbacks go to `client.on_error` (default: warn to stderr) and the loop keeps running

**Verification:**
- [x] Unit tests with a fake signal source: start/stop and error isolation
- [x] Integration: background loop running + 50 concurrent property reads → no deadlock

**Outcome:** `EventLoop` is owned by `Bus`, and `SignalBus` receives all NetworkManager signals on its own connection (see the ADR addendum). `stop` returns false from a callback, or when a callback takes over 1 s. A lost bus connection raises `DaemonUnavailable` from `run`, or goes to `on_error` in the background. Also added `client.running?`. Fixed a cache race where data loaded during an invalidation was kept. T12 builds on the internal `EventLoop#subscribe`.

**Dependencies:** T3, T10
**Files likely touched:** `lib/network_manager/event_loop.rb`, `lib/network_manager/client.rb`, `test/event_loop_test.rb`, `test/integration/event_loop_integration_test.rb`
**Scope:** M

### - [x] Task 12: Subscriptions API and event types — 6 h

**Description:** An idiomatic `on(:event) { … }` API across the domain objects, built
on NM signals and `PropertiesChanged`.

**Acceptance criteria:**
- [x] Events: `client.on(:state_changed)`, `:device_added`, `:device_removed`, `:connectivity_changed`; `device.on(:state_changed) { |new, old, reason| }`; `settings.on(:connection_added | :connection_removed)`; `connection.on(:updated)`; `active.on(:state_changed)`; generic `obj.on(:properties_changed)`
- [x] `on` returns a `Subscription` with `#cancel`; an unknown event name raises `ArgumentError`
- [x] Callback arguments are domain objects or symbols, not raw D-Bus values

**Verification:**
- [x] Unit tests for each event mapping
- [x] Integration: subscribe, then use `nmcli` to change state on `nmrb-dummy0` and add/delete a test profile → expected callbacks fire within 2 s

**Outcome:** Events are declared per class with `dbus_event`. `:properties_changed` passes the names of the changed readers (e.g. `[:state, :managed?]`), not raw values. Active connections pass NetworkManager's own reason (`Enums::ACTIVE_CONNECTION_STATE_REASON`), which T13 needs. Devices compare equal by path whatever their subclass, so the device in `:device_removed` matches the one obtained earlier; removed objects should not be read. A device that is gone before `:device_added` is handled is skipped.

**Dependencies:** T11
**Files likely touched:** `lib/network_manager/subscription.rb`, `lib/network_manager/dbus_object.rb`, `lib/network_manager/{client,device,settings,active_connection}.rb`, `test/subscription_test.rb`, `test/integration/events_integration_test.rb`
**Scope:** M

### - [x] Task 13: Activation outcome helpers — 4 h

**Description:** Let callers wait for an activation to succeed or fail with a
meaningful reason. Wi-Fi connect and the profile examples depend on this.

**Acceptance criteria:**
- [x] `active.wait_until_activated(timeout: 30)` returns `self` on `:activated`; raises `ActivationFailed` with `reason` (e.g. `:no_secrets`, `:login_failed`) on deactivation, or `Timeout`
- [x] Works whether or not the user has started the event loop (runs a private loop if none is active)
- [x] `client.activate(..., wait: true)` convenience option
- [x] Waiting for `:activated` also waits until the device's IP config is published (NM lags ~200 ms behind the state change; found in T7)

**Verification:**
- [x] Unit tests for the success, failure-reason and timeout paths
- [x] Integration: activation on `nmrb-veth0` succeeds; a profile bound to a missing interface fails with a typed reason

**Outcome:** Every wait opens its own short-lived signal connection and reads it on the calling thread, so it doesn't use the event loop at all and also works in callbacks. NetworkManager's own reason is nearly always `:device_disconnected`, so the device's failure reason is used instead (`:no_secrets`, `:ip_config_unavailable`). `activate(wait: true)` listens before it starts, so no reason is missed. An unsuitable device gives `reason: :no_suitable_device`. A timeout leaves the activation running. Missing IP configuration is not a failure: the wait gives up on it after 2 s. **For T15:** with a wrong Wi-Fi password NetworkManager doesn't fail; it keeps asking for a new one (device `:need_auth`, reason `:supplicant_disconnect`) for over 60 s.

**Dependencies:** T12
**Files likely touched:** `lib/network_manager/active_connection.rb`, `lib/network_manager/client.rb`, `test/activation_wait_test.rb`, `test/integration/activation_wait_integration_test.rb`
**Scope:** S

### Checkpoint M3: after Tasks 11–13
- [x] All tests pass; threading behaviour matches `docs/decisions/0001-threading.md` (opt-in destructive tests not run)
- [x] **Public API review** (risk R9): naming, return types, exception classes (approved 2026-12-10). Removed `ActiveConnection#state_reason` from T10: it returned the device's reason, which can differ from the one `:state_changed` passes. Use `active.devices.first.state_reason`.

---

## Phase 5 — Wi-Fi (16 h)

### - [x] Task 14: Wi-Fi scan and access points — 6 h

**Description:** Trigger scans and list visible networks with useful security and
signal information.

**Acceptance criteria:**
- [x] `wireless_device.request_scan(ssids: [])`, plus `scan(timeout: 15)`, which waits for `LastScan` to change and returns access points
- [x] `AccessPoint` exposes `ssid` (UTF-8 string, raw bytes available), `bssid`, `strength`, `frequency`, `band` (`:"2.4ghz"`/`:"5ghz"`/`:"6ghz"`), `security` (`:open`, `:wpa2`, `:wpa3`, `:wpa2_wpa3`, `:enterprise`, …) derived from the flags
- [x] `client.wifi.networks` groups access points by SSID (strongest first) across all wireless devices

**Verification:**
- [x] Unit tests for flag → security mapping and SSID decoding (non-UTF-8 included)
- [x] Integration: with `hostapd` on the hwsim radio, the scan finds the three `nmrb-test-*` SSIDs with the right security

**Outcome:** `scan` takes about 10 s on the simulated radio. NetworkManager reports the end of a scan before it updates the access points, so `scan` waits until they settle. SSIDs that aren't UTF-8 are returned as binary strings, so `ssid.bytes` is always exact. Also `security` values `:owe`, `:wep` and `:wpa`, and `active_access_point`. `Wifi#networks` returns snapshots (`Wifi::Network`) without hidden networks, and doesn't start a scan.

**Dependencies:** T7, T12
**Files likely touched:** `lib/network_manager/access_point.rb`, `lib/network_manager/device/wireless.rb`, `lib/network_manager/wifi.rb`, `test/access_point_test.rb`, `test/integration/wifi_scan_integration_test.rb`, `test/fixtures/hostapd/*.conf`
**Scope:** M

### - [x] Task 15: Wi-Fi connect and disconnect — 10 h

**Description:** One-call Wi-Fi joining that reuses existing profiles, creates new
ones through `AddAndActivateConnection`, and reports failures clearly.

**Acceptance criteria:**
- [x] `client.wifi.connect(ssid, password: nil, device: nil, hidden: false, wait: true)` supports open, WPA2-PSK and WPA3-SAE; reuses a matching saved profile, otherwise creates one; returns an `ActiveConnection`
- [x] A wrong password raises `ActivationFailed` (reason `:no_secrets` / `:supplicant_failed`) and does not leave a broken new profile behind; an unknown SSID raises `NotFound`
- [x] `client.wifi.disconnect(device: nil)`; `client.wifi.enabled?` / `enabled=` delegate to the client

**Verification:**
- [x] Unit tests for profile matching and creation parameters
- [x] Integration (hwsim + hostapd): join open, WPA2 and WPA3 test APs; wrong-password case; disconnect
- [x] Manual check: join a real network on `wlo1` using `examples/wifi_connect.rb` (owner, 2026-12-10)

**Outcome:** NetworkManager never fails on a wrong WPA2 password (it asks for another one), and reports `:ssid_not_found` for a wrong WPA3 password. `connect` recognises both and raises `ActivationFailed` with `:no_secrets`. On failure a new profile is deleted and a saved one gets its old password back. A password for an open network is refused, since it may be an imitation. Saved profiles come from the device's `available_connections`. Also `timeout:`, and extra settings for new profiles. `:enterprise` and `:wep` need a saved profile.

**Dependencies:** T9, T13, T14
**Files likely touched:** `lib/network_manager/wifi.rb`, `lib/network_manager/profile_builder.rb`, `test/wifi_test.rb`, `test/integration/wifi_connect_integration_test.rb`, `test/fixtures/hostapd/*.conf`
**Scope:** M

### Checkpoint M4: after Tasks 14–15
- [x] All tests pass (including destructive tests, run once; in two runs, see T17)
- [x] All four v1 feature areas work end to end
- [x] Decide open question Q1 (1.0.0 vs 0.9.x): **0.9.0** (2026-12-10)

---

## Phase 6 — Docs and release (10 h)

### - [x] Task 16: API documentation, README and examples — 6 h

**Description:** Make the gem usable without reading the source.

**Acceptance criteria:**
- [x] All public classes and methods have YARD docs (`yard stats --list-undoc` reports 0 undocumented public objects)
- [x] README: install, requirements, polkit setup, a quick start for each feature area, events and threading notes, error handling, and the deferred-features roadmap
- [x] `examples/` contains runnable `status.rb`, `wifi_scan.rb`, `wifi_connect.rb`, `profiles.rb`, `monitor.rb`

**Verification:**
- [x] `bundle exec yard stats --list-undoc`
- [x] Manual check: each example runs successfully on the dev machine

**Outcome:** Internal classes are hidden with `--hide-api private`; the public API is 100% documented. The settings format had only been described in an internal class, so `docs/SETTINGS.md` lists every setting. `test/docs_test.rb` checks that it is complete, that Ruby code in the docs is valid, and that the README's events exist. All examples were run; `wifi_connect.rb` only with the simulated access points (real network: T15, owner).

**Dependencies:** T15
**Files likely touched:** `README.md`, `examples/*.rb`, YARD comments in `lib/**`, `.yardopts`
**Scope:** M (doc comments are spread across files but mechanical)

### - [x] Task 17: Release preparation and publish — 4 h

**Description:** Final checks and a manual release of the gem to RubyGems.

**Acceptance criteria:**
- [x] `CHANGELOG.md`, `CONTRIBUTING.md` and `docs/RELEASING.md` (manual checklist) written; gemspec metadata (homepage, source, changelog, docs URIs) set
- [x] Pre-release checklist passes: lint, unit tests, integration tests, unit tests on Ruby 3.2 (container), `gem build`, install of the built gem into a clean environment
- [x] Version tagged and pushed to GitHub; `rake release` publishes to RubyGems

**Verification:**
- [x] `gem install network_manager` in a fresh environment, then `examples/status.rb` runs
- [x] The gem page on rubygems.org shows correct metadata

**Outcome:** Version 0.9.0 released. Unit and integration tests pass on Ruby 3.2.2 (rbenv instead of a container) and 3.4.2, and the built gem installs and runs in an empty environment on both. The owner ran the destructive tests (both toggle tests passed) and joined a real Wi-Fi network on 2026-12-10. 12 other tests failed in that run because the simulated access points were down after a suspend; the suite without the toggle tests passed afterwards with no code changes. Published as 0.9.0 on 2026-12-10; installing it from rubygems.org works on Ruby 3.2.2 and 3.4.2.

**Dependencies:** T16
**Files likely touched:** `CHANGELOG.md`, `CONTRIBUTING.md`, `docs/RELEASING.md`, `network_manager.gemspec`, `lib/network_manager/version.rb`
**Scope:** S

### Checkpoint M5: Complete
- [ ] All acceptance criteria met
- [x] Gem published; GitHub repository public with README
- [x] Deferred items recorded as GitHub issues (CI, enterprise Wi-Fi, VPN, secret agent, CLI, …)

---

## Estimate summary

| Phase | Tasks | Hours |
|---|---|---|
| 0 Foundation | T1 2 · T2 4 | 6 |
| 1 Core D-Bus | T3 3 · T4 7 · T5 8 | 18 |
| 2 Inspect + control | T6 5 · T7 7 | 12 |
| 3 Profiles | T8 6 · T9 8 · T10 6 | 20 |
| 4 Monitoring | T11 6 · T12 6 · T13 4 | 16 |
| 5 Wi-Fi | T14 6 · T15 10 | 16 |
| 6 Docs + release | T16 6 · T17 4 | 10 |
| **Tasks total** | | **98** |
| Contingency | | 22 |
| **Budget** | | **120** |
