# Changelog

This project follows [Semantic Versioning](https://semver.org). Until 1.0.0, a new
minor version (0.x) may change the API; such changes are listed here.

## 0.9.0 - 2026-12-10

First release.

- Inspect NetworkManager: state, connectivity, devices, IP configuration, permissions
- Turn networking and Wi-Fi on and off; disconnect devices
- List, create, change and delete connection profiles; read their passwords on request
- Activate and deactivate profiles, and wait for the result with the reason of a failure
- Scan for Wi-Fi networks, and join open, WPA2 and WPA3 networks
- Events for devices, profiles and connections, with a blocking or background event loop
