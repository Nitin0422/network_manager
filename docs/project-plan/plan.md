# Implementation Plan: `network_manager` Ruby gem

Status: **Scope approved 2026-12-09** · Task list: [`todo.md`](todo.md)

## 1. Overview

An open-source Ruby gem, `network_manager` (namespace `NetworkManager::`), giving an
idiomatic Ruby interface to Linux NetworkManager over its D-Bus API, for both
**network control** (toggle radios, manage and activate connection profiles, join
Wi-Fi) and **monitoring** (read live state, subscribe to change signals).

Greenfield project: no existing code. Built and maintained by one developer.

## 2. Business objectives

1. Let Ruby programs (scripts, daemons, kiosk/IoT agents, desktop tools) control and
   observe networking without shelling out to `nmcli` and parsing text.
2. Publish a well-documented, stable public gem on RubyGems.
3. Ship v1.0 within **2 weeks** at ~60 h/week (**~120 h budget**).

## 3. Requirements

### 3.1 Confirmed (decided by the project owner)

| Area | Requirement |
|---|---|
| Distribution | Public open-source gem on RubyGems, **MIT**, hosted on **GitHub** |
| Name | Gem `network_manager`, namespace `NetworkManager::` (name verified free on RubyGems 2026-12-09) |
| Team / timeline | Solo developer, 2 weeks, ~60 h/week ≈ 120 h |
| F1 Inspect + global control | Daemon version/state/connectivity; devices, device state, IP config; toggle networking and Wi-Fi radio |
| F2 Wi-Fi | Scan, list access points, connect, disconnect |
| F3 Connection profiles | Create / read / update / delete Ethernet and Wi-Fi profiles; activate / deactivate |
| F4 Monitoring | Subscribe to change signals, e.g. `on(:state_changed)` |
| Platform | NetworkManager **>= 1.30**; Ruby **>= 3.2**; Linux |
| D-Bus library | **`ruby-dbus`** (pure Ruby; current 0.25.0) |
| Event delivery | Blocking `run` loop **plus** managed background-thread helper; no event-framework dependency |
| API style | **Live proxy objects** (read from D-Bus, cache invalidated by `PropertiesChanged`) |
| Errors | **Typed exceptions** mapped from D-Bus error names |
| Permissions | Detect + raise clear `PermissionDenied`; expose `permissions` (NM `GetPermissions`); document polkit; gem does **not** configure polkit |
| Testing | Mocked-bus unit tests **+** real-daemon integration tests, both run **locally** |
| CI | **None for v1** (deferred) |
| Docs / release | YARD API docs, README with examples, CHANGELOG, CONTRIBUTING, `examples/`; **manual** `rake release` with checklist |
| Deferred to v1.x+ | Enterprise Wi-Fi (802.1X/EAP), VPN, mobile broadband, bridge/bond/VLAN, hotspot; secret agent; bundled CLI; GitHub Actions CI and release automation; Async/EventMachine adapters |

### 3.2 Assumptions (approved; revisit if they prove wrong)

- A1 Wi-Fi security in v1: **open, WPA2-Personal (PSK), WPA3-Personal (SAE)** only.
- A2 Linux only; developed and tested against Ruby 3.4 locally, with 3.2 compatibility
  maintained by avoiding newer syntax (spot-checked before release).
- A3 Integration tests use throwaway devices only: `dummy`/`veth` for Ethernet,
  `mac80211_hwsim` + `hostapd` for Wi-Fi. Test profiles are prefixed `nmrb-test-` and
  always removed.
- A4 Tests that change global state (networking / Wi-Fi radio on/off) are **opt-in**
  via `NM_DESTRUCTIVE=1` and restore the original state.
- A5 Changes made outside the gem (`nmcli`, GUI) are reflected via D-Bus signals /
  `PropertiesChanged`.
- A6 First release is **0.9.0**, for feedback before 1.0.0 (decided 2026-12-10; was 1.0.0).
- A7 Runtime dependency is `ruby-dbus` only; no Rails / ActiveSupport.

### 3.3 Non-functional requirements

- **Correctness of D-Bus typing:** settings round-trip (Ruby → NM → Ruby) without
  loss for all supported setting keys.
- **Safety:** library never logs or exposes secrets unless explicitly requested
  (`secrets` call); integration suite never touches the developer's real interfaces
  (e.g. `wlo1`) without opt-in.
- **Thread safety:** documented and tested behaviour when calling the API while the
  background event loop runs.
- **Usability:** every public method documented (YARD), with runnable examples.
- **Quality gates:** `standardrb` clean; unit suite runs without NetworkManager.
- **Footprint:** pure Ruby, no native extensions.

## 4. Environment findings (developer machine, 2026-12-09)

- Ruby 3.4.2, NetworkManager 1.46.0 running on the system bus.
- Kernel modules `dummy` and `mac80211_hwsim` available.
- Real Wi-Fi device `wlo1` present, plus many Docker bridges → test harness must
  filter strictly to its own devices.
- `hostapd` and `iw` **not installed** → required for Wi-Fi integration tests
  (Task 2).

## 5. Architecture decisions

- **AD1 Layering.** `Bus` (ruby-dbus connection) → `DBusObject` base (properties,
  caching, signal hookup, error translation) → domain wrappers (`Client`, `Device`,
  `AccessPoint`, `Settings`, `Connection`, `ActiveConnection`, `IPConfig`) → facades
  (`client.wifi`, `client.settings`).
- **AD2 Live proxies with property cache.** Properties are fetched via `GetAll` on first
  access and kept current through `PropertiesChanged`; while no event loop runs, the cache
  is bypassed (always read live) so values are never silently stale.
- **AD3 Explicit settings codec.** A schema-driven codec converts Ruby hashes
  (`{ipv4: {method: :manual, addresses: ["10.0.0.5/24"]}}`) to NM's `a{sa{sv}}` with
  exact D-Bus types (`ay` SSID, `aa{sv}` address-data, …). Settings are read with
  `Bus#call(exact: true)`: ruby-dbus `:exact` decoding of the raw reply bytes, kept by
  `Bus::RawCapture` on the gem's own connections. This keeps unknown keys as
  `RawValue`s with their exact D-Bus type, so nothing is lost on update. NM's
  deprecated duplicates (`addresses`/`routes` next to `address-data`/`route-data`,
  `dns` next to `dns-data`) are dropped on read, because NM regenerates them. DNS is
  written to the legacy `dns` key, which exists on NM 1.30, unless an entry needs
  `dns-data` (`ip#server-name`). Secrets decode to `Secret` (redacted `inspect`).
- **AD4 Enums as symbols.** NM numeric states/reasons/flags map to symbols
  (`:activated`, `:no_secrets`), with the raw integer still available.
- **AD5 Error hierarchy.** `NetworkManager::Error` (with `#dbus_name`) → `PermissionDenied`, `NotFound`,
  `InvalidArguments`, `InvalidSettings`, `InvalidState`, `NotSupported`, `ActivationFailed(reason)`, `Timeout`, `UnsupportedVersion`,
  `DaemonUnavailable`; unknown D-Bus errors wrap as `NetworkManager::DBusError`.
- **AD6 Events.** `on(event) { … }` returns a subscription handle (`#cancel`).
  `client.run` blocks; `client.run_in_background` starts one managed thread;
  `client.stop` ends either. Callback exceptions are caught and routed to a
  configurable error handler, never killing the loop.
- **AD7 Version gate.** Connecting to NM < 1.30 raises `UnsupportedVersion`
  (overridable for experimentation).
- **AD8 Threading model** ([ADR 0001](../decisions/0001-threading.md), decided by the T3
  spike): two dedicated connections per client. A **call connection** serialised by a FIFO
  lock handles all method calls and property reads. A **signal connection** is owned
  exclusively by the gem's own event loop (`IO.select` + self-pipe; not `DBus::Main`).
  Subscriptions run on the loop thread. Sharing one connection between the loop and
  callers deadlocks in ruby-dbus 0.25.

### Module map

```
lib/network_manager.rb                 entry point, NetworkManager.connect
lib/network_manager/version.rb
lib/network_manager/errors.rb          hierarchy + D-Bus error-name mapping
lib/network_manager/bus.rb             ruby-dbus wrapper, proxy factory
lib/network_manager/dbus_object.rb     base proxy: properties, cache, signals
lib/network_manager/enums.rb           states, reasons, flags → symbols
lib/network_manager/settings_codec.rb  Ruby hash <-> a{sa{sv}}
lib/network_manager/client.rb          root NM object, global control
lib/network_manager/device.rb          + device/wired.rb, device/wireless.rb, device/generic.rb
lib/network_manager/ip_config.rb       IP4Config / IP6Config
lib/network_manager/access_point.rb
lib/network_manager/settings.rb        profile collection (Settings object)
lib/network_manager/connection.rb      one saved profile (Settings.Connection)
lib/network_manager/active_connection.rb
lib/network_manager/wifi.rb            scan / connect facade
lib/network_manager/event_loop.rb      run / run_in_background / stop
lib/network_manager/subscription.rb
```

### Dependency graph

```
T1 skeleton ── T2 integration harness
     │
     T3 threading spike ─────────────────────────────┐
     │                                               │
     T4 bus + base object + errors                   │
     │        │                                      │
     │        T5 settings codec                      │
     │        │                                      │
     T6 client root ── T7 devices + IP config        │
     │                       │                       │
     T8 profiles read ── T9 profiles CRUD            │
              │                                      │
              T10 activate/deactivate                │
                       │                             │
                       T11 event loop ◄──────────────┘
                       │
                       T12 subscriptions ── T13 activation wait
                                                 │
                       T14 Wi-Fi scan ── T15 Wi-Fi connect
                                                 │
                       T16 docs/examples ── T17 release
```

## 6. Phases, milestones and estimates

| Phase | Tasks | Hours | Milestone |
|---|---|---|---|
| 0 Foundation | T1–T2 | 6 | Gem builds; integration harness creates/cleans test devices |
| 1 Core D-Bus layer | T3–T5 | 18 | **M1:** threading decision recorded; settings round-trip proven |
| 2 Inspect + control | T6–T7 | 12 | Read state of NM and devices; toggle radios |
| 3 Connection profiles | T8–T10 | 20 | **M2:** full profile lifecycle on dummy Ethernet |
| 4 Monitoring | T11–T13 | 16 | **M3:** live events + activation wait |
| 5 Wi-Fi | T14–T15 | 16 | **M4:** scan and join WPA2/WPA3/open on hwsim AP |
| 6 Docs + release | T16–T17 | 10 | **M5:** 1.0.0 on RubyGems |
| Contingency | — | 22 | ~18 % buffer |
| **Total** | 17 tasks | **120** | |

Monitoring (Phase 4) deliberately precedes Wi-Fi (Phase 5): reporting Wi-Fi connect
success/failure (e.g. wrong password) needs the activation-wait helper, and building
the event loop earlier surfaces the threading risk sooner.

### Suggested calendar (≈10 h/day, 6 days/week)

| Day | Work | Cumulative planned h |
|---|---|---|
| W1 D1 | T1, T2, T3 | 9 |
| W1 D2 | T4, start T5 | 20 |
| W1 D3 | finish T5, T6 | 29 |
| W1 D4 | T7, T8 | 42 |
| W1 D5 | T9, T10 | 56 |
| W1 D6 | buffer / checkpoint M2 review | 56 |
| W2 D1 | T11, T12 | 68 |
| W2 D2 | T13, T14 | 78 |
| W2 D3 | T15 | 88 |
| W2 D4 | T16, T17 prep | 96 |
| W2 D5 | T17 release | 98 |
| W2 D6 | buffer | 98 (+22 contingency) |

**Descope order if behind schedule:** (1) Wi-Fi integration tests → manual checks
on real Wi-Fi; (2) `run_in_background` → document using `run` in a user thread;
(3) WPA3-SAE → WPA2 only; (4) IPv6 config detail → IPv4 only.

## 7. Risks and mitigations

| # | Risk | Impact | Likelihood | Mitigation |
|---|---|---|---|---|
| R1 | ruby-dbus not safe for concurrent method calls while a background loop reads the socket | High | **Confirmed (T3)** — mitigated by ADR 0001 | T3 spike on day 1; fallback: single-thread loop with a command queue, or separate bus connections for loop and calls |
| R2 | D-Bus variant typing of settings (`ay`, `aa{sv}`, `au`) is error-prone | High | High | Schema-driven codec (T5) with round-trip tests against real NM |
| R3 | Integration tests disrupt developer's real network (`wlo1`, Docker bridges) | High | Med | Harness filters to own devices; `nmrb-test-` profiles; destructive tests opt-in (A4); cleanup in `ensure` |
| R4 | `hostapd` + `mac80211_hwsim` Wi-Fi setup is fiddly; NM may grab both hwsim radios | Med | Med | T2 marks one radio unmanaged for hostapd; fallback = manual Wi-Fi checklist (descope #1) |
| R5 | NM behaviour differs between 1.30 and 1.46 | Med | Med | Use only APIs present in 1.30; document tested version; optional manual run in a Debian 12 / Ubuntu 22.04 container or VM before release |
| R6 | polkit denies operations during local tests | Med | High | T2 installs a polkit rule for the developer's group; `PermissionDenied` path unit-tested |
| R7 | 2-week, 60 h/week pace → fatigue, late-week quality drop | Med | Med | 22 h buffer; checkpoints; descope order defined |
| R8 | No CI → regressions slip through; Ruby 3.2 incompatibility unnoticed | Low | Med | `rake` default runs lint + unit tests; pre-release checklist includes a Ruby 3.2 run (e.g. via a container) |
| R9 | Public API mistakes are expensive once 1.0.0 is published | Med | Med | API review at checkpoint M3; option to release 0.9.0 first if unsure |

## 8. Open questions (non-blocking)

- Q1 Is releasing **1.0.0** straight away still right, or would a 0.9.x period for
  feedback be preferred? (Assumption A6: 1.0.0; decide at checkpoint M4.)
- Q2 GitHub repository URL/owner, for gemspec metadata (needed by T17).
- Q3 Install `hostapd` and `iw` on the dev machine (`sudo apt install hostapd iw`) —
  needed for T2/T15.
