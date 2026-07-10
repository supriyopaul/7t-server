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

## Phase 3 — Install Docker Engine (Native)

Once the phone is rooted (Phase 1) and your kernel has the required configs enabled (Phase 2), follow these instructions to install and configure Native Docker inside Termux.

### 1. Install `tsu` (Termux Superuser Wrapper)
To run Docker, you need to execute commands as root. The `tsu` package is the standard tool in Termux to execute commands with root privileges while preserving the correct environment paths.

Log in to Termux via SSH or open the app directly and run:
```bash
# Update repositories and install tsu
pkg update && pkg install tsu -y
```
To verify, run `sudo id` or `tsu`. You should see `uid=0(root)`.

### 2. Download and Install Docker Static Binaries
Since official Termux packages do not distribute Docker, we use the official static binaries compiled for the ARM64 (`aarch64`) architecture.

```bash
# Create and move to a temporary directory
mkdir -p ~/docker-temp && cd ~/docker-temp

# Download Docker static binaries (example uses stable v27.5.1)
curl -fsSL https://download.docker.com/linux/static/stable/aarch64/docker-27.5.1.tgz -o docker.tgz

# Extract the archive
tar -xzf docker.tgz

# Copy all extracted binaries into the Termux bin directory using sudo/tsu
sudo cp docker/* $PREFIX/bin/

# Clean up temporary files
cd ~ && rm -rf ~/docker-temp

# Verify that the docker binary is available and executable
docker --version
```

### 3. Mount Control Groups (cgroups)
Android kernels do not mount control groups (`cgroups`) automatically to the locations expected by the Docker daemon. You must remount the `/sys/fs/cgroup` directory and mount all subsystems required by Docker (`cpu`, `cpuacct`, `cpuset`, `devices`, `freezer`, `memory`, `pids`).

Run the following commands in Termux:
```bash
# Remount cgroup parent directory as read-write, or mount as tmpfs if needed
sudo mount -o remount,rw /sys/fs/cgroup 2>/dev/null || sudo mount -t tmpfs -o uid=0,gid=0,mode=0755 cgroup /sys/fs/cgroup

# Mount each required subsystem
for sys in cpu cpuacct cpuset devices freezer memory pids; do
    sudo mkdir -p "/sys/fs/cgroup/$sys"
    sudo mount -t cgroup -o "$sys" "$sys" "/sys/fs/cgroup/$sys" 2>/dev/null || true
done
```

### 4. Start the Docker Daemon (with Bypass Configurations)
Start the Docker daemon in the background with specific parameters to bypass Android routing/kernel constraints:
```bash
sudo dockerd --iptables=false --bridge=none &
```

> [!IMPORTANT]
> **Why these bypass flags are required on Android:**
> - `--iptables=false`: Stops Docker from adding rules to the host iptables. Android uses standard and custom routing tables that conflicts with Docker’s standard rules, which would otherwise fail to boot the daemon or disrupt your phone's network connectivity.
> - `--bridge=none`: Disables the default `docker0` bridge network. Standard bridging and virtual ethernet (`veth`) configurations are often blocked or unconfigured in the default Android system routing.
>
> **Implication**: Since bridging is disabled, you **cannot** run containers on the default bridge network. All containers requiring network access must use host networking by passing the `--net=host` flag.

### 5. Run a Hello-World Container
To test your installation, run the official hello-world container. You must specify `--net=host` for the container to function:
```bash
sudo docker run --net=host hello-world
```
If successful, you will see the *"Hello from Docker!"* message.

---

### Alternative: Install via proot-distro + tsu
If you encounter persistent issues with native execution, you can run Docker inside a proot-distro environment (which simulates a traditional Linux distribution like Ubuntu):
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

## Phase 4 — Automate Startup using Termux:Boot

To ensure the Docker daemon and your cgroups are configured automatically whenever the device boots up, you can use the `Termux:Boot` extension.

### 1. Install Termux:Boot App
If you haven't already, install the `Termux:Boot` app. You can find the APK in your workspace: [termux-boot-app_v0.8.1+github.debug.apk](file:///Users/supriyopaul/Documents/code/planyovacations/phone-server/termux-boot-app_v0.8.1%2Bgithub.debug.apk).
Run from your host machine (Mac) via ADB:
```bash
adb install termux-boot-app_v0.8.1+github.debug.apk
```

> [!IMPORTANT]
> **Crucial Setup Action:** After installation, you **must** open the "Termux:Boot" app once manually on the phone's screen. This registers the boot receiver with Android. Additionally, ensure Termux and Termux:Boot are excluded from Android battery optimizations so they are not killed in the background.

### 2. Create the Boot Script
Termux:Boot will execute any script placed in the `~/.termux/boot/` directory upon device boot.

Create the script `~/.termux/boot/start-docker`:
```bash
# Create directory if it doesn't exist
mkdir -p ~/.termux/boot

# Create the start-docker script
cat << 'EOF' > ~/.termux/boot/start-docker
#!/usr/bin/env bash

# Prevent CPU from sleeping
termux-wake-lock

# Start SSH daemon if not already running
if ! pgrep -x "sshd" >/dev/null; then
    sshd
fi

# Mount cgroups for Docker (requires root via su)
su -c "mount -o remount,rw /sys/fs/cgroup 2>/dev/null || mount -t tmpfs -o uid=0,gid=0,mode=0755 cgroup /sys/fs/cgroup"

for sys in cpu cpuacct cpuset devices freezer memory pids; do
    su -c "mkdir -p /sys/fs/cgroup/$sys"
    su -c "mount -t cgroup -o $sys $sys /sys/fs/cgroup/$sys 2>/dev/null || true"
done

# Start the Docker daemon in the background and redirect output to a log file
su -c "dockerd --iptables=false --bridge=none > /data/data/com.termux/files/usr/var/log/dockerd.log 2>&1 &"
EOF
```

### 3. Set Execution Permissions
Make the boot script executable so that Termux:Boot can run it:
```bash
chmod +x ~/.termux/boot/start-docker
```

### 4. Verify Setup
Verify that the script runs successfully without syntax or execution errors:
```bash
# Test manually:
bash ~/.termux/boot/start-docker
```
Check if the Docker daemon is running by calling:
```bash
docker ps
```
Or check the logs at `/data/data/com.termux/files/usr/var/log/dockerd.log`.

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
