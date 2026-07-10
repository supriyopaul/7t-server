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

---

## 2. Server Configuration & Verification

To verify that the server was healthy and all subsystems were functional, we wrote a test suite script:

```bash
./scripts/test_connection.sh
```

### Verification Logs & Output:
```text
====================================================
          Phone Server Verification Suite           
====================================================
[+] PASS: ADB tool is installed on Mac.
[+] PASS: Connected to device <device-id>
[*] Checking device root status...
[+] PASS: Device is ROOTED!
[*] Verifying installed packages on the phone...
[+] PASS: Termux app is installed.
[+] PASS: Termux:Boot extension is installed.
[*] Checking battery optimization exclusion...
[+] PASS: Termux is exempted from battery optimization.
[*] Checking Wi-Fi IP configuration...
[+] PASS: Interface wlan0 has IP: <phone-ip>
[*] Checking for running sshd process in Termux...
[+] PASS: sshd daemon is currently running on the phone.
[*] Verifying SSH connectivity via ADB port forward...
[+] PASS: SSH connection established successfully!
====================================================
                   Tests Complete                   
====================================================
```

Additionally, we verified that the stock OxygenOS kernel (`4.14.180-perf+`) already has **full native Docker features enabled**:
- **Namespaces**: `CONFIG_NAMESPACES`, `CONFIG_NET_NS`, `CONFIG_PID_NS` (Enabled)
- **Control Groups**: `CONFIG_CGROUPS`, `CONFIG_MEMCG` (Enabled)
- **Virtual Networking**: `CONFIG_VETH`, `CONFIG_BRIDGE` (Enabled)
- **Storage Drivers**: `CONFIG_OVERLAY_FS` (Enabled)

---

## 3. Next Steps: Native Docker Installation

Follow these steps to install and run native Docker container engines inside Termux on the phone:

### Step 1: Install `tsu` (Termux Superuser Wrapper)
Login to Termux via SSH:
```bash
ssh -p 8022 <termux-user>@localhost
```
Install the Termux `tsu` package to run commands as root easily:
```bash
pkg update && pkg install tsu -y
```

### Step 2: Download Docker Static Binaries
Download and extract the static binaries for Linux AArch64 (ARM64) inside Termux:
```bash
curl -fsSL https://download.docker.com/linux/static/stable/aarch64/docker-27.5.1.tgz -o docker.tgz
tar xzf docker.tgz
```
Move the binaries to Termux's execution path:
```bash
cp docker/* $PREFIX/bin/
rm -rf docker docker.tgz
```

### Step 3: Mount Control Groups (cgroups)
Android does not mount cgroups to standard locations expected by Docker. Run these commands as root (`tsu`) to set them up:
```bash
tsu -c "mount -t tmpfs -o uid=0,gid=0,mode=0755 cgroup /sys/fs/cgroup"
tsu -c "mkdir -p /sys/fs/cgroup/memory"
tsu -c "mount -t cgroup -o memory cgroup /sys/fs/cgroup/memory"
```

### Step 4: Run the Docker Daemon
Start the Docker daemon in the background:
```bash
tsu -c "dockerd --iptables=false --bridge=none &"
```
*(Note: `--iptables=false` and `--bridge=none` are required to bypass Android's restricted network policies unless custom routing tables are established)*.

### Step 5: Test a Container
Run the official hello-world container to verify operations:
```bash
tsu -c "docker run hello-world"
```

### Step 6: Make Docker Persistent (Termux:Boot Integration)
To start the SSH server and Docker daemon automatically when the phone boots up, edit or create `~/.termux/boot/start-sshd` inside Termux:
```bash
#!/usr/bin/env bash
termux-wake-lock
sshd

# Mount cgroups
tsu -c "mount -t tmpfs -o uid=0,gid=0,mode=0755 cgroup /sys/fs/cgroup 2>/dev/null || true"
tsu -c "mkdir -p /sys/fs/cgroup/memory"
tsu -c "mount -t cgroup -o memory cgroup /sys/fs/cgroup/memory 2>/dev/null || true"

# Start Docker daemon
tsu -c "dockerd --iptables=false --bridge=none &"
```
Ensure the boot script is executable:
```bash
chmod +x ~/.termux/boot/start-sshd
```
