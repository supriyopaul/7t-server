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
3. ** rUnc Wrapper Interceptor:** We placed a custom Python-based interceptor script at `/usr/bin/runc` (symlinked from `/usr/sbin/runc` where containerd invokes it). This interceptor dynamically edits the container's OCI `config.json` before launch:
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
ssh -p 8022 u0_a250@192.168.0.12
```
*(Replace `u0_a250` with your Termux username, and `192.168.0.12` with the phone's current Wi-Fi IP address).*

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
http://192.168.0.12/
```

---

## 5. Boot Auto-Start Configuration

The phone is configured to automatically mount the chroot, start the SSH daemon, and launch Docker whenever it boots up:
1. **Termux:Boot:** An Android background service extension that triggers Termux scripts at boot.
2. **Start Script:** Placed at `~/.termux/boot/start-chroot`. This script automatically locks the wake state (preventing the CPU from sleeping), starts `sshd`, and mounts the Ubuntu rootfs cleanly.
3. **Battery Optimization:** Ensure Termux and Termux:Boot are excluded from Android battery optimization settings (Settings → Apps → Termux → Battery → Unrestricted) to prevent Android from reaping background container runtimes.
