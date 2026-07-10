# OnePlus 7T Linux Phone-Server

A guide and set of automated scripts to turn a OnePlus 7T (HD1901) running OxygenOS (Android 12) into a fully functional, rooted, head-less Linux server with native Docker support.

---

## 1. Accomplished Setup & Rooting Workflow

We completed the process of unlocking, rooting, and validating the OnePlus 7T. Here are the exact steps and commands executed:

### Phase 1: Bootloader Unlocking
1. Enabled **Developer Options** (Settings → About Phone → Tap "Build number" 7 times).
2. Enabled **OEM Unlocking** and **USB Debugging** inside Developer Options.
3. Rebooted the phone into bootloader mode:
   ```bash
   adb reboot bootloader
   ```
4. Unlocked the bootloader (wipes all user data):
   ```bash
   fastboot oem unlock
   ```

### Phase 2: Firmware Download & Image Extraction
1. Installed **Oxygen Updater** app on the phone to fetch the official full OTA zip (`8d05d569851e4499b8c14ad9993c97b0.zip` for firmware version `HD1901_11_F.22`).
2. Pulled the 4.00 GB zip package from phone storage to Mac:
   ```bash
   adb pull /sdcard/8d05d569851e4499b8c14ad9993c97b0.zip ./tmp_rom/rom.zip
   ```
3. Extracted `payload.bin` from the zip package using Python:
   ```python
   import zipfile
   z = zipfile.ZipFile('tmp_rom/rom.zip')
   z.extract('payload.bin', 'tmp_rom/')
   ```
4. Extracted the stock kernel `boot.img` using the `payload-dumper-go` utility:
   ```bash
   ./payload-dumper-go -p boot -o tmp_rom/ tmp_rom/payload.bin
   ```
5. Pushed the stock `boot.img` to the phone's Download folder:
   ```bash
   adb push tmp_rom/boot.img /sdcard/Download/boot.img
   ```

### Phase 3: Patching and Permanent Flashing
1. Sideloaded and installed the **Magisk v27.0** APK:
   ```bash
   adb install Magisk-v27.0.apk
   ```
2. Opened Magisk on the phone, selected **Install → Select and Patch a File**, selected `/sdcard/Download/boot.img`, and tapped **LET'S GO**.
3. Pulled the patched boot image (`magisk_patched-27000_DXI8o.img`) back to the Mac:
   ```bash
   adb pull /sdcard/Download/magisk_patched-27000_DXI8o.img tmp_rom/magisk_patched.img
   ```
4. Rebooted the phone to bootloader:
   ```bash
   adb reboot bootloader
   ```
5. Temporarily booted the patched image to verify safety and boot stability:
   ```bash
   fastboot boot tmp_rom/magisk_patched.img
   ```
6. Once the phone booted successfully with Magisk, rebooted back to bootloader and flashed the patched boot image permanently:
   ```bash
   adb reboot bootloader
   fastboot flash boot tmp_rom/magisk_patched.img
   fastboot reboot
   ```

### Phase 4: Superuser Configuration
1. Launched Magisk, clicked the popup **"Requires Additional Setup"**, and let the phone reboot automatically one last time.
2. Opened Magisk, went to the **Superuser** tab (shield icon), and toggled **[SharedUID] Shell** to **ON** (enabling root command execution over ADB).

### Risk Assessment
| Risk | Mitigation |
|------|------------|
| Bricking the phone | Keep stock firmware downloaded; use MSM tool to unbrick |
| Losing data | Full backup before starting |
| Breaking OTA updates | OTA updates will fail after rooting; manual updates needed |
| SafetyNet failure | Some apps (banking, etc.) may detect root |

---

## 2. Server Configuration & Subsystem Verification

To verify that the server is healthy and Termux subsystems are functional, run the verification script:
```bash
./scripts/test_connection.sh
```

This validates ADB connectivity, superuser/root permissions, termux package installs, Wi-Fi IP addressing, and the SSH daemon.

---

## 3. Ubuntu Chroot & Docker Architecture

The stock OnePlus 7T kernel (`4.14.180-perf+`) has strict security configurations (no user namespaces, no PID namespaces, missing POSIX Message Queues, and no cgroup v2 BPF devices controller support). 

To achieve full Docker containerization on the stock kernel with zero emulation overhead, we implemented a custom architecture:
1. **Ubuntu Chroot:** Sitting in Termux's local storage filesystem (`ext4` on `/data`) for maximum performance, mounted dynamically using a safe, loop-free mount detection algorithm in [chroot-ubuntu.sh](file:///Users/supriyopaul/Documents/code/planyovacations/phone-server/scripts/chroot-ubuntu.sh).
2. **Docker v20.10.24:** We deployed official static Docker binaries inside the chroot, bypassing the BuildKit startup dependency of newer Docker releases.
3. **rUnc Wrapper Interceptor:** We placed a custom Python-based interceptor script at `/usr/bin/runc` (symlinked from `/usr/sbin/runc` where containerd invokes it). This interceptor dynamically edits the container's OCI `config.json` before launch:
   * Removes unsupported `pid`, `ipc`, and `user` namespaces.
   * Strips the unsupported `mqueue` filesystem mount.
   * Clears `cgroupsPath` and device restrictions to bypass BPF devices cgroup programming.
   * Injects `--rootless true` and `--no-pivot` flags to run container processes natively under root without cgroup or pivot_root jail errors.

---

## 4. How to Use & Access Remotely

Since the server is fully configured with headless autostart, you can access and manage it from any machine on your local Wi-Fi network.

### 1. SSH into the Phone (Android/Termux Host)
Connect to the phone using Termux's SSH daemon (runs on port `8022` by default):
```bash
ssh -p 8022 <termux-username>@<phone-ip>
```
*(Replace `<termux-username>` with your Termux username, and `<phone-ip>` with the phone's current Wi-Fi IP address from your config).*

### 2. Enter the Ubuntu Chroot
Once logged into Termux, run the chroot command using Android's native superuser binary (`su -c`) with Termux's absolute bash path to enter the Ubuntu chroot:
```bash
su -c "/data/data/com.termux/files/usr/bin/bash /data/data/com.termux/files/home/scripts/chroot-ubuntu.sh"
```
You are now in a full Ubuntu environment running on your phone!

### 3. Run and Manage Docker Containers
Inside the chroot, you can run standard Docker commands. Containers **must** be run using host networking (`--net=host`) to bypass Android's virtual network interface constraints:
```bash
# Verify daemon is running
docker version

# Run a test container
docker run --net=host --rm hello-world

# Run a background service (e.g., Nginx web server)
docker run -d --net=host --name web-server nginx
```

### 4. Access Services Over Wi-Fi
Since containers share the host network stack, any service started inside a container binds directly to the phone's IP address.
For example, if you run a service binding to port `80` (like the Nginx container above), it is immediately accessible from your Mac, phone, or tablet browser at:
```text
http://<phone-ip>/
```

---

## 5. Boot Auto-Start Configuration (Chroot Path)

The phone is configured to automatically mount the chroot, start the SSH daemon, and launch Docker whenever it boots up:
1. **Termux:Boot:** An Android background service extension that triggers Termux scripts at boot.
2. **Start Script:** Placed at `~/.termux/boot/start-chroot`. This script automatically locks the wake state (preventing the CPU from sleeping), starts `sshd`, and mounts the Ubuntu rootfs cleanly.
3. **Battery Optimization:** Ensure Termux and Termux:Boot are excluded from Android battery optimization settings (Settings → Apps → Termux → Battery → Unrestricted) to prevent Android from reaping background container runtimes.

---

## 6. Docker Kernel Compatibility & Custom Compilation

The stock kernel (`4.14.180-perf+`) lacks several features required for standard Docker containerization. Before attempting native Docker setup, verify kernel configuration and explore compiling options if needed.

### Checking Current Kernel Config
After rooting, check which options are enabled in your kernel:
```bash
su -c "zcat /proc/config.gz" | grep -E "(CGROUP|NAMESPACE|OVERLAY|VETH|BRIDGE|NETFILTER)"
```

### Required Kernel Features for Docker
Standard Docker engines require these configuration flags:
```text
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
Download and run Docker's official kernel check:
```bash
curl -fsSL https://raw.githubusercontent.com/moby/moby/master/contrib/check-config.sh -o check-config.sh
chmod +x check-config.sh
su -c "bash check-config.sh"
```

### Option B: Build a Custom Kernel (if needed)
If the stock kernel lacks critical features, you can build a custom kernel:
1. **Get the kernel source** for OnePlus 7T (`msm8998` / `sm8150`):
   - [OnePlus Open Source](https://github.com/OnePlusOSS/android_kernel_oneplus_sm8150)
2. **Download the matching toolchain** (aarch64 GCC or Clang from Android NDK).
3. **Modify the defconfig** to enable all missing Docker features.
4. **Build the kernel**:
   ```bash
   export ARCH=arm64
   export CROSS_COMPILE=aarch64-linux-android-
   make hotdog_defconfig  # OnePlus 7T codename is "hotdogb"
   # Edit .config to enable missing options
   make -j$(nproc)
   ```
5. **Flash the new kernel** via fastboot or AnyKernel3 zip.

---

## 7. Native Docker Engine Setup (Directly in Termux)

If your kernel has the required configurations enabled, you can run Docker natively directly inside Termux (as an alternative to the Ubuntu Chroot architecture).

### 1. Install `tsu` (Termux Superuser Wrapper)
Run the following inside Termux to execute commands as root:
```bash
pkg update && pkg install tsu -y
```

### 2. Download and Install Docker Static Binaries
Since official Termux packages do not distribute Docker, we use the official static binaries compiled for the ARM64 (`aarch64`) architecture:
```bash
mkdir -p ~/docker-temp && cd ~/docker-temp
curl -fsSL https://download.docker.com/linux/static/stable/aarch64/docker-27.5.1.tgz -o docker.tgz
tar -xzf docker.tgz
sudo cp docker/* $PREFIX/bin/
cd ~ && rm -rf ~/docker-temp
docker --version
```

### 3. Mount Control Groups (cgroups)
Android kernels do not mount control groups (`cgroups`) automatically to the locations expected by the Docker daemon:
```bash
sudo mount -o remount,rw /sys/fs/cgroup 2>/dev/null || sudo mount -t tmpfs -o uid=0,gid=0,mode=0755 cgroup /sys/fs/cgroup
for sys in cpu cpuacct cpuset devices freezer memory pids; do
    sudo mkdir -p "/sys/fs/cgroup/$sys"
    sudo mount -t cgroup -o "$sys" "$sys" "/sys/fs/cgroup/$sys" 2>/dev/null || true
done
```

### 4. Start the Docker Daemon (with Bypass Configurations)
Start the Docker daemon with specific parameters to bypass Android routing/kernel constraints:
```bash
sudo dockerd --iptables=false --bridge=none &
```

> [!IMPORTANT]
> **Why these bypass flags are required on Android:**
> - `--iptables=false`: Stops Docker from adding rules to the host iptables. Android uses standard and custom routing tables that conflict with Docker’s standard rules, which would otherwise fail to boot the daemon or disrupt your phone's network connectivity.
> - `--bridge=none`: Disables the default `docker0` bridge network. Standard bridging and virtual ethernet (`veth`) configurations are often blocked or unconfigured in the default Android system routing.
>
> **Implication**: Since bridging is disabled, you **cannot** run containers on the default bridge network. All containers requiring network access must use host networking by passing the `--net=host` flag.

### 5. Run a Hello-World Container
Test the installation using host networking:
```bash
sudo docker run --net=host hello-world
```

---

### 6. Automate Startup using Termux:Boot (Native Path)
To automate native Docker startup on phone boot, configure `Termux:Boot`.
1. Sideload the `Termux:Boot` app:
   ```bash
   adb install termux-boot-app_v0.8.1+github.debug.apk
   ```
2. Create the boot script `~/.termux/boot/start-docker`:
   ```bash
   mkdir -p ~/.termux/boot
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

   # Start the Docker daemon in the background
   su -c "dockerd --iptables=false --bridge=none > /data/data/com.termux/files/usr/var/log/dockerd.log 2>&1 &"
   EOF
   ```
3. Make the script executable:
   ```bash
   chmod +x ~/.termux/boot/start-docker
   ```

---

### 7. Advanced Setup (Optional)

#### Docker Compose
Download `docker-compose` for arm64:
```bash
su -c "curl -L https://github.com/docker/compose/releases/latest/download/docker-compose-linux-aarch64 -o /usr/local/bin/docker-compose"
su -c "chmod +x /usr/local/bin/docker-compose"
```

#### Portainer (Web UI for Docker)
```bash
su -c "docker volume create portainer_data"
su -c "docker run -d -p 9000:9000 --name portainer --restart=always \
  -v /var/run/docker.sock:/var/run/docker.sock \
  -v portainer_data:/data \
  portainer/portainer-ce:latest"
```
Access at: `http://<phone-ip>:9000`

#### Run a Web Server
```bash
su -c "docker run -d -p 80:80 --name nginx nginx:alpine"
```
Access at: `http://<phone-ip>`

---

## 8. Reference Resources

- [Magisk Documentation](https://topjohnwu.github.io/Magisk/)
- [OnePlus 7T Kernel Source](https://github.com/OnePlusOSS/android_kernel_oneplus_sm8150)
- [Docker Static Binaries](https://download.docker.com/linux/static/stable/aarch64/)
- [Termux Wiki — Root](https://wiki.termux.com/wiki/Rooted_phone)
- [Docker check-config.sh](https://github.com/moby/moby/blob/master/contrib/check-config.sh)
- [XDA Developers — OnePlus 7T](https://xdaforums.com/c/oneplus-7t.9249/)
- [MSM Download Tool (Unbrick)](https://xdaforums.com/t/op7t-latest-collection-of-unbrick-tools.4192893/)
