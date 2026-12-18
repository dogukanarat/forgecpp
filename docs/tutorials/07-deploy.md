# 7. Deploying: systemd, forge-hub, Yocto

**systemd.** The restart policy is part of the build:

```cmake
forge_add_app(pump SOURCES src/main.cpp src/pump.cpp
    CONFIG pump.toml                                   # -> /etc/pump/pump.toml
    RESTART on-failure MAX_RESTARTS 3 WATCHDOG 30)     # -> pump.service
```

`cmake --install` puts the binary, its configuration and the generated unit
in place: `Type=notify`, the watchdog (a hung main loop is killed and
restarted), at most 3 restarts in 10 minutes, then the unit stays failed. `TEMPLATE`
adds `pump@.service` for several instances (`/etc/pump/<instance>.toml`).

```sh
sudo systemctl enable --now pump
journalctl -u pump -f
```

**One-command install (Debian, Ubuntu).** `forge_add_package` makes a `.deb`
of the application:

```cmake
forge_add_package(pump
    DESCRIPTION "pump controller"
    MAINTAINER "Me <me@example.com>"
    [DEPENDS iproute2]          # beyond the shared libraries, which dpkg-shlibdeps finds
    [COMPONENTS pump_extras]    # more install components (install(... COMPONENT pump) needs none)
    [ENABLE])                   # enable and start the unit at install
```

```sh
cmake -S . -B build -DCMAKE_INSTALL_PREFIX=/usr
cmake --build build --target pump-install     # builds build/packages/pump_<v>_<arch>.deb, apt installs it
```

The package carries the binary, its TOML (a conffile: kept on upgrade), the
unit and the libraries of forgecpp's own directory (`libforgecpp`, its
`libzmq`, ...) in `/usr/lib/<triplet>/pump`, found through the binary's RPATH,
so the target machine needs no forgecpp. Everything else comes from the
distribution (`Depends:` from dpkg-shlibdeps). Installing it reloads systemd
and makes the unit's `USER`; removing it stops and disables the unit.
`pump-deb` only writes the package (copy it and `sudo apt install ./pump_*.deb`).
`NO_BUNDLE` depends on an installed forgecpp instead. Needs `dpkg-dev`.
A project from `forgecpp-new` already calls `forge_add_package` and puts its
proto files, Python modules and clients in the package; its Python clients
still import forgecpp's own Python package (`nanopb_pb2`), installed with
forgecpp on the machine that runs them.

**forge-hub** (optional, `forgecpp-hub` package) is the device's dashboard on
port 80. Every forgecpp application registers by itself (`[hub]`); the hub
shows health, alarms, CPU and memory, the unit's state, restarts and why it
failed, starts / stops / restarts units, and serves each application's pages
under `http://<device>/apps/pump/`.

**Yocto.** `yocto/` is a layer (`meta-forgecpp`). An application recipe:

```bitbake
DEPENDS = "forgecpp protobuf-native python3-protobuf-native"
inherit cmake systemd python3-dir python3native
EXTRA_OECMAKE += "-DFORGE_PROTOC=${STAGING_BINDIR_NATIVE}/protoc \
                  -DFORGE_SYSTEMD_UNIT_DIR=${systemd_system_unitdir} \
                  -DFORGE_PYTHON_SITEDIR=${PYTHON_SITEPACKAGES_DIR}"
SYSTEMD_SERVICE:${PN} = "pump.service"
```

Try a whole image in QEMU: `FORGECPP_SRC=$PWD kas build yocto/kas/qemuarm64.yml`.
Cross builds without Yocto: `install.sh --toolchain
cmake/toolchains/zynq7000-armhf.cmake --package`. Before production: the
security work in [docs/ROADMAP.md](../ROADMAP.md).
