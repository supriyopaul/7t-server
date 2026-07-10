# Next Steps — Native Docker on OnePlus 7T

## Current State

Your OnePlus 7T runs **Termux** on the stock Android 12 kernel (`4.14.180-perf+`). Termux provides a Linux userland (bash, package manager, SSH) but operates **without root** and within Android's security sandbox.

**Docker requires**:
- Root access (to manage cgroups, namespaces, overlay filesystem)
- Kernel support for specific features (cgroups v2, namespaces, overlayfs, veth, bridge networking)
- The ability to create and manage Linux containers at the kernel level

**The stock OnePlus 7T kernel lacks** several of these features. This document outlines the path to getting native Docker running.

---

## Phase 1 — Root the Phone

> **⚠️ WARNING**: Rooting will wipe your phone data. Back up everything first.

### Steps

1. **Unlock the Bootloader**
   - Go to **Settings → About Phone → tap "Build number" 7 times** to enable Developer Options
   - Go to **Settings → Developer Options → Enable "OEM Unlocking"**
   - Reboot to bootloader: `adb reboot bootloader`
   - Unlock: `fastboot oem unlock`
   - The phone will factory reset

2. **Install Magisk (Root Manager)**
   - Download the latest [Magisk APK](https://github.com/topjohnwu/Magisk/releases)
   - Extract the `boot.img` from your current OxygenOS firmware
   - Patch `boot.img` through the Magisk app
   - Flash the patched image: `fastboot flash boot magisk_patched_boot.img`
   - Reboot and verify root: `adb shell su -c id` should show `uid=0(root)`

3. **Re-run Termux Setup**
   - After factory reset, re-install Termux and re-run `setup.sh`
   - Re-configure static IP
   - Re-install Termux:Boot

### Risk Assessment
| Risk | Mitigation |
|------|------------|
| Bricking the phone | Keep stock firmware downloaded; use MSM tool to unbrick |
| Losing data | Full backup before starting |
| Breaking OTA updates | OTA updates will fail after rooting; manual updates needed |
| SafetyNet failure | Some apps (banking, etc.) may detect root |

---

## Phase 2 — Check/Build a Docker-Compatible Kernel

The stock kernel (`4.14.180`) may not have all Docker-required configs enabled. You need to verify this.

### Check Current Kernel Config

After rooting, check what's available:
```bash
# On the phone (with root):
su -c "zcat /proc/config.gz" | grep -E "(CGROUP|NAMESPACE|OVERLAY|VETH|BRIDGE|NETFILTER)"
```

### Required Kernel Features for Docker

```
CONFIG_CGROUPS=y
CONFIG_CGROUP_CPUACCT=y
CONFIG_CGROUP_DEVICE=y
CONFIG_CGROUP_FREEZER=y
CONFIG_CGROUP_SCHED=y
CONFIG_CPUSETS=y
CONFIG_MEMCG=y
CONFIG_NAMESPACES=y
CONFIG_UTS_NS=y
CONFIG_IPC_NS=y
CONFIG_PID_NS=y
CONFIG_NET_NS=y
CONFIG_USER_NS=y
CONFIG_OVERLAY_FS=y
CONFIG_VETH=y
CONFIG_BRIDGE=y
CONFIG_BRIDGE_NETFILTER=y
CONFIG_NF_NAT=y
CONFIG_NF_NAT_IPV4=y
CONFIG_IP_NF_TARGET_MASQUERADE=y
CONFIG_NETFILTER_XT_MATCH_ADDRTYPE=y
CONFIG_NETFILTER_XT_MATCH_CONNTRACK=y
CONFIG_NETFILTER_XT_MATCH_IPVS=y
```

### Option A: Use Docker's check-config script
```bash
# Download and run Docker's official kernel check:
curl -fsSL https://raw.githubusercontent.com/moby/moby/master/contrib/check-config.sh -o check-config.sh
chmod +x check-config.sh
su -c "bash check-config.sh"
```

### Option B: Build a Custom Kernel (if needed)

If the stock kernel is missing features:

1. **Get the kernel source** for OnePlus 7T (`msm8998` / `sm8150`):
   - [OnePlus Open Source](https://github.com/OnePlusOSS/android_kernel_oneplus_sm8150)
2. **Download the matching toolchain** (aarch64 GCC or Clang from Android NDK)
3. **Modify the defconfig** to enable all missing Docker features
4. **Build the kernel**:
   ```bash
   export ARCH=arm64
   export CROSS_COMPILE=aarch64-linux-android-
   make hotdog_defconfig  # OnePlus 7T codename is "hotdogb"
   # Edit .config to enable missing options
   make -j$(nproc)
   ```
5. **Flash the new kernel** via fastboot or AnyKernel3 zip

---

## Phase 3 — Install Docker Engine

Once rooted with a compatible kernel:

### Install Docker via Termux (with root)

```bash
# Inside Termux (with Magisk root):
pkg install tsu  # Termux su wrapper

# Mount cgroups (required for Docker)
su -c "mount -t tmpfs -o uid=0,gid=0,mode=0755 cgroup /sys/fs/cgroup"
su -c "mkdir -p /sys/fs/cgroup/memory"
su -c "mount -t cgroup -o memory cgroup /sys/fs/cgroup/memory"

# Download Docker static binaries (arm64)
curl -fsSL https://download.docker.com/linux/static/stable/aarch64/docker-27.5.1.tgz -o docker.tgz
tar xzf docker.tgz
su -c "cp docker/* /usr/local/bin/"
rm -rf docker docker.tgz

# Start Docker daemon
su -c "dockerd --iptables=false --bridge=none &"

# Test Docker
su -c "docker run hello-world"
```

### Alternative: Install via proot-distro + tsu

```bash
# Install Ubuntu via proot-distro
pkg install proot-distro
proot-distro install ubuntu

# Login to Ubuntu with root access from Magisk
su -c "proot-distro login ubuntu"

# Inside Ubuntu:
apt update && apt install -y docker.io
dockerd &
docker run hello-world
```

---

## Phase 4 — Make Docker Persistent

### Create a Docker boot script

Update `~/.termux/boot/start-sshd`:
```bash
#!/usr/bin/env bash
termux-wake-lock
sshd

# Mount cgroups for Docker
su -c "mount -t tmpfs -o uid=0,gid=0,mode=0755 cgroup /sys/fs/cgroup 2>/dev/null || true"
su -c "mkdir -p /sys/fs/cgroup/memory"
su -c "mount -t cgroup -o memory cgroup /sys/fs/cgroup/memory 2>/dev/null || true"

# Start Docker daemon
su -c "dockerd --iptables=false --bridge=none &"
```

---

## Phase 5 — Advanced Setup (Optional)

### Docker Compose
```bash
# Download docker-compose for arm64
su -c "curl -L https://github.com/docker/compose/releases/latest/download/docker-compose-linux-aarch64 -o /usr/local/bin/docker-compose"
su -c "chmod +x /usr/local/bin/docker-compose"
```

### Portainer (Web UI for Docker)
```bash
su -c "docker volume create portainer_data"
su -c "docker run -d -p 9000:9000 --name portainer --restart=always \
  -v /var/run/docker.sock:/var/run/docker.sock \
  -v portainer_data:/data \
  portainer/portainer-ce:latest"
```
Access at: `http://<phone-ip>:9000`

### Run a Web Server
```bash
su -c "docker run -d -p 80:80 --name nginx nginx:alpine"
```
Access at: `http://<phone-ip>`

---

## Summary of Requirements

| Phase | Requirement | Difficulty | Data Loss? |
|-------|------------|------------|------------|
| 1. Root | Unlock bootloader + Magisk | Medium | **Yes** (factory reset) |
| 2. Kernel | Check/build Docker-compatible kernel | Hard (if rebuild needed) | No |
| 3. Docker | Install Docker static binaries | Easy (once rooted) | No |
| 4. Persist | Boot scripts | Easy | No |
| 5. Advanced | Compose, Portainer, etc. | Easy | No |

---

## Resources

- [Magisk Documentation](https://topjohnwu.github.io/Magisk/)
- [OnePlus 7T Kernel Source](https://github.com/OnePlusOSS/android_kernel_oneplus_sm8150)
- [Docker Static Binaries](https://download.docker.com/linux/static/stable/aarch64/)
- [Termux Wiki — Root](https://wiki.termux.com/wiki/Rooted_phone)
- [Docker check-config.sh](https://github.com/moby/moby/blob/master/contrib/check-config.sh)
- [XDA Developers — OnePlus 7T](https://xdaforums.com/c/oneplus-7t.9249/)
- [MSM Download Tool (Unbrick)](https://xdaforums.com/t/op7t-latest-collection-of-unbrick-tools.4192893/)
