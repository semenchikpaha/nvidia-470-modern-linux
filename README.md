# NVIDIA 470 (Kepler) for modern Linux kernels (6.8 – 7.3)

The NVIDIA 470 series is the last driver branch that supports Kepler GPUs
(GeForce 600/700 series, GT 640M/740M, Tesla K80 and friends). It is also the
branch NVIDIA stopped developing: 470.256.02 was released in 2024 and upstream
support ended there.

That is fine on an old distribution, but on a current kernel the official
installer no longer builds. Starting with Linux **6.8** the kernel changed
interfaces the 470 modules depend on, and later releases (6.9, 6.10, 6.12,
6.13, 6.14, 6.15, 6.17, 6.19, 7.0, 7.2, 7.3) each removed or changed a little
more. Typical failures:

- `conftest.sh` fails on `-Werror=implicit-function-declaration` (GCC 14+);
- `drm_gem_vmap` / `drm_gem_vunmap` API changed (6.10+);
- `vm_flags`, `address_space`, and GEM object helpers were reshuffled;
- GCC 15 and Clang builds need extra fixes;
- several 7.x patches are needed before the module compiles at all.

In practice: **the official 470.256.02 `.run` file does not build on kernels
newer than 6.8**, and NVIDIA will not fix it. You need a patched source tree,
or a distribution that ships one. There are three practical routes.

> Tested on Ubuntu 26.04 with kernel **7.2.6**, NVIDIA **470.256.02**, DKMS,
> Secure Boot off. The patch set below currently covers **6.8 through 7.4**,
> with tentative patches for the next kernel series.

---

## 1. Recommended: the maintained patch set (any distro)

[`joanbm/nvidia-470xx-linux-mainline`](https://github.com/joanbm/nvidia-470xx-linux-mainline)
tracks the kernel patches and wraps the official installer. It downloads
NVIDIA 470.256.02, applies the patches for your kernel, builds the modules and
installs them — including DKMS, so a kernel upgrade rebuilds automatically.

This repository is a thin wrapper around it:

```sh
git clone https://github.com/semenchikpaha/nvidia-470-modern-linux.git
cd nvidia-470-modern-linux
./install.sh --dry-run     # check dependencies and show the plan
./install.sh               # clones the patch set, runs ./install --dkms
```

`install.sh` checks for `git`, `make`, `gcc`, `patch`, `wget`, DKMS, kernel
headers, and warns about Secure Boot and a running X server. If the fork is
unreachable it falls back to the upstream project. It asks for `sudo` only for
the driver installation; run it as your normal user.

Manual route if you prefer to see every step:

```sh
git clone https://github.com/joanbm/nvidia-470xx-linux-mainline.git
cd nvidia-470xx-linux-mainline
./install --dkms
```

Requirements: kernel headers (`linux-headers-$(uname -r)`), `gcc`, `make`,
`dkms`, `patch`, `wget`. Stop the graphical session first
(`sudo systemctl isolate multi-user.target`, then log in on a TTY), or the
installer cannot unload the old module. Reboot afterwards.

Secure Boot: either disable it, or let the NVIDIA installer enroll a MOK key
and confirm it in the blue `mokutil` screen on the next boot.

## 2. Debian / Ubuntu: `nvidia-tesla-470-driver` from Sid

Debian packages the 470 branch for the Tesla line and carries the kernel
patches in `nvidia-tesla-470-kernel-dkms`. Recent versions
(`470.256.02-10` and newer) build on current kernels and are the least
surprising option on Debian-family systems.

```sh
# Debian testing/sid, or Ubuntu with the Sid repo enabled
sudo apt update
sudo apt install nvidia-tesla-470-driver
```

DKMS pulls `nvidia-tesla-470-kernel-dkms` automatically; install it explicitly
if you build kernels yourself. On Ubuntu the package lives in `universe` for
older releases and in Sid/unstable for current kernels — check
`apt-cache policy nvidia-tesla-470-driver` before installing. The Tesla package
is the same 470.256.02 driver; it works on GeForce Kepler cards too.

## 3. Fedora: RPM Fusion `nvidia-470xx-kmod`

RPM Fusion builds the 470 branch as an akmod, so the module is rebuilt on every
kernel update:

```sh
sudo dnf install https://mirrors.rpmfusion.org/free/fedora/rpmfusion-free-release-$(rpm -E %fedora).noarch.rpm \
                 https://mirrors.rpmfusion.org/nonfree/fedora/rpmfusion-nonfree-release-$(rpm -E %fedora).noarch.rpm
sudo dnf install akmod-nvidia-470xx xorg-x11-drv-nvidia-470xx
```

Source: [`rpmfusion/nvidia-470xx-kmod`](https://github.com/rpmfusion/nvidia-470xx-kmod).
Wait for the akmod build to finish (`akmods --force`, then check
`modinfo nvidia`) before rebooting. The same caveat applies: Secure Boot needs
a signed module or it must be disabled.

Arch and derivatives have `nvidia-470xx-dkms` in the AUR (currently
`470.256.02-8.05`, actively updated for new kernels). It is a fourth option;
the three above are the ones with distribution-level testing.

---

## After the reboot

Check that the module built for the running kernel and that the GPU is alive:

```sh
nvidia-smi
cat /proc/driver/nvidia/version     # expect 470.256.02
dkms status | grep -i nvidia
glxinfo -B | head -12               # OpenGL renderer
modinfo nvidia | head -6
```

`nvidia-smi` should list the Kepler card and the 470.256.02 version. If DKMS
reports the module as `installed` for a different kernel than `uname -r`, the
headers for the new kernel were missing when it was installed: boot the old
kernel, install the headers, then run `sudo dkms autoinstall`.

## If something goes wrong

- **Module did not build.** The compiler log is in
  `/var/lib/dkms/nvidia/*/build/make.log`; `sudo dkms autoinstall` retries.
  A failure on a very new kernel usually means the patch set is behind —
  update it (`git -C ~/.cache/nvidia-470-modern-linux/src pull`) or use the
  distro package route.
- **Module built but will not load.** `dmesg | grep -i nvidia` and
  `journalctl -k -b | grep -i nvidia` name the reason. On Secure Boot systems
  it is almost always an unsigned module: enroll the MOK key or disable
  Secure Boot.
- **Black screen or no X.** 470 has no GBM Wayland support, so choose an X11
  session at the login screen. If X does not start at all, switch to a TTY
  (`Ctrl+Alt+F3`) and check `Xorg.0.log`; `sudo nvidia-xconfig` can regenerate
  a minimal `xorg.conf`, but it is rarely needed on modern distributions.
- **A previous official `.run` install is in the way.** Remove it first with
  `sudo /usr/bin/nvidia-uninstall`, reboot, then run this installer.
- **Kernel updated and the screen is stuck at boot.** Pick the previous kernel
  in the bootloader, let DKMS rebuild for the new one (`sudo dkms autoinstall`),
  then reboot again.

## Uninstall

If the driver came from this script (the NVIDIA `.run` installer):

```sh
sudo /usr/bin/nvidia-uninstall
sudo dkms status | grep -i nvidia        # remove leftovers if any remain
sudo reboot
```

For the distribution packages use the package manager instead:

```sh
# Debian / Ubuntu
sudo apt purge 'nvidia-tesla-470*'

# Fedora
sudo dnf remove akmod-nvidia-470xx xorg-x11-drv-nvidia-470xx
```

After uninstalling, the kernel falls back to `nouveau`; keep an X11 session and
a working `nouveau` blacklist-free config until the next driver is installed.

---

## Gaming on modern kernels

Kepler still runs older titles and emulators fine, and the 470 branch keeps
OpenGL and Vulkan working. Two practical notes:

- **Proton / DXVK / VKD3D** need Vulkan 1.1+, which 470 provides. Very new
  Proton versions occasionally assume newer driver features; pin an older
  Proton if a game refuses to start.
- **Wayland**: 470 lacks GBM-based Wayland support (it only offered
  EGLStreams), so use an X11 session. Games launched through Steam generally
  work on X11; XWayland may work on a compositor that still accepts
  EGLStreams.

If a game or a compute workload still fails, the first thing to check is
`dmesg | grep -i nvidia` and `glxinfo -B` after the reboot — most failures are
a module that did not build, not the GPU.

---

## Want to run LLMs on this GPU?

A Kepler card still has usable memory bandwidth. [`kepler-llm`](https://github.com/semenchikpaha/kepler-llm)
is a small C inference engine that talks to `libcuda` directly, ships its own
PTX kernels, and needs no CUDA toolkit — a good fit for exactly these GPUs.

```sh
curl -fsSL https://raw.githubusercontent.com/semenchikpaha/kepler-llm/main/install.sh | sh
```

Install the driver from this page first, reboot, then run the engine.

---

The wrapper script and this documentation are MIT-licensed (see `LICENSE`).
The NVIDIA driver and the kernel patches keep their own licenses.
