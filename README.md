# network_manager

Idiomatic Ruby interface to Linux [NetworkManager](https://networkmanager.dev) over its D-Bus API.

> **Status:** under development, not yet released. See `docs/project-plan/`.

- **Requirements:** Linux · NetworkManager >= 1.30 · Ruby >= 3.2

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
