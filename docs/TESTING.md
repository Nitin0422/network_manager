# Testing

The gem has two test suites.

| Suite | Command | Needs |
|---|---|---|
| Unit | `bundle exec rake test` (also part of the default `rake`) | Nothing; the D-Bus layer is faked |
| Integration | `bundle exec rake test:integration` | A running NetworkManager >= 1.30 and the local harness below |

Lint with `bundle exec standardrb`.

## Integration harness

The integration tests talk to the **real NetworkManager on your machine**. To keep
them away from your actual network, they only use throwaway devices created by a
setup script.

### Prerequisites

- Linux with NetworkManager >= 1.30 running
- `hostapd` and `iw` (`sudo apt install hostapd iw`)
- Kernel modules `dummy` and `mac80211_hwsim` (shipped with standard distro kernels)
- `sudo` access to run the setup script

### Set up and tear down

```sh
sudo bin/setup-integration      # once per boot (state lives in /run)
bundle exec rake test:integration
sudo bin/teardown-integration   # when you are done
```

Setup creates:

| Device | Purpose | Managed by NM |
|---|---|---|
| `nmrb-dummy0` | Dummy link for simple device/profile tests | yes |
| `nmrb-veth0` / `nmrb-veth1` | veth pair; Ethernet profiles activate on `nmrb-veth0` | veth0 yes, veth1 no |
| `nmrb-wlan0` | Simulated Wi-Fi client (`mac80211_hwsim`) | yes |
| `nmrb-ap0`–`nmrb-ap2` | Simulated radios running `hostapd` | no |

The access points are `nmrb-test-open` (open), `nmrb-test-wpa2` (WPA2-PSK) and
`nmrb-test-wpa3` (WPA3-SAE). Both secured ones use the password `nmrb-test-pass`.
The simulated radios share a virtual medium. Real Wi-Fi hardware cannot see them,
and they cannot see real networks.

Setup also installs:

- `/etc/polkit-1/rules.d/49-nmrb-test.rules`, which lets the invoking user perform
  all `org.freedesktop.NetworkManager.*` actions without a password prompt.
- `/etc/NetworkManager/conf.d/99-nmrb-test.conf`, which marks the `nmrb-*` devices
  managed or unmanaged regardless of distro defaults (Ubuntu leaves non-Wi-Fi
  devices unmanaged by default).

Teardown removes all of this and deletes any leftover `nmrb-test-*` profiles. If
setup fails partway, it rolls back on its own.

Without the harness, the integration suite skips with a message telling you to
run setup.

**After a suspend or resume,** the simulated radios come back down and `hostapd`
stops serving them. The smoke test reports this. Rebuild the harness with
`sudo bin/teardown-integration && sudo bin/setup-integration`.

## Safety rules for integration tests

1. **Throwaway devices only.** Use the `nmrb-*` devices (constants in
   `test/integration_helper.rb`). Never use real interfaces such as `wlo1`,
   `eth0` or Docker bridges.
2. **Prefix every profile** with `nmrb-test-` (`PROFILE_PREFIX`). The base class
   deletes all such profiles after each test, even when the test fails.
3. **Global state changes are opt-in.** Turning networking or the Wi-Fi radio off
   affects the whole machine. Such tests must call `destructive!` first and
   restore the original state in an `ensure`. They only run with:

   ```sh
   NM_DESTRUCTIVE=1 bundle exec rake test:integration
   ```

Write integration tests by subclassing `NetworkManager::IntegrationTest`:

```ruby
require "integration_helper"

class DeviceIntegrationTest < NetworkManager::IntegrationTest
  def test_dummy_device_is_listed
    # ...
  end
end
```
