# Embedded EasyTier native foundation

Android builds include this module **by default** (GitHub, Play, F-Droid and
parked profiles). Inclusion does not start a node: connection selection remains
opt-in. Both the environment flag and the Dart flag default to true; an explicit
opt-out requires BOTH `ARES_EMBEDDED_EASYTIER=false`.

## How it works

- `github.com/easytier/easytier/easytier-go` runs the `wasm32-wasip1` build of
  `easytier-core` in-process through wazero (pure Go, no Rust toolchain).
- The node never creates a TUN, `VpnService`, system route, exit node or
  inbound listener. `Instance.Dial` carries traffic through the userspace
  EasyTier data plane.
- A username/password SOCKS5 listener binds a random IPv4 loopback port. Dart
  allow-lists exactly the selected `SavedConnection.host:port` before every
  CONNECT; the native listener itself is a general overlay dialer.
- Two join modes:
  - `config_server`: connects a WebClient to an EasyTier Pro config server
    (`tcp://` or `udp://` URL plus a stable machine UUID). The console must
    have a device/network config for that machine ID.
  - `manual`: `network_name`, `network_secret`, virtual `ipv4` prefix, optional
    peer URIs (for example the shared public node or the Pro relay node).
- The proxy password is 32 random bytes hex and is never persisted or logged.
- Status JSON contains only the state and the virtual IPv4 address.

## Reproducible build

Requires Go 1.27.4 and Android NDK 28.2.13676358 (the repository's pin):

```sh
scripts/build_easytier_android.sh --ndk "$ANDROID_NDK_HOME" \
  --output native/easytier/build/android
python3 tools/prepare_easytier_android.py --ndk "$ANDROID_NDK_HOME" --refresh-lock
```

Gradle's `prepareEmbeddedEasytier` task builds missing ABIs and verifies the
three hashes in `android-artifacts.lock.json`.

## Tests

```sh
go test ./...                       # offline two-node SOCKS5 test
ET_TEST_CONFIG_SERVER='tcp://host:22020/etk_...' \
ET_TEST_MACHINE_ID='<uuid>' ET_TEST_TARGET='10.144.0.4:9119' \
  go test -run TestConfigServerLive -v .   # opt-in live test
```

## Known limits

- Only IPv4-literal overlay destinations (an EasyTier overlay has no MagicDNS).
- The node lives in Ares' process and cannot defeat Doze.
- `config_server` mode waits up to 45 seconds for the console to hand over an
  instance; an unregistered machine ID ends in `start_timeout`.
