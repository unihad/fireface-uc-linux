# RME Fireface UC on Linux

Linux support for the RME Fireface UC (USB, "Mac" mode, USB ID `2a39:3fc6`) as a quirk in the
ALSA driver `snd-usb-audio`, modelled on the RME Digiface USB quirk. It is based on the reverse
engineering in [agfline/RME-Fireface-UC-Drivers](https://github.com/agfline/RME-Fireface-UC-Drivers)
(see [Credits](#credits)).

This is an independent project. It is not affiliated with, endorsed by or supported by RME.
"RME" and "Fireface" are only used to name the device the driver supports.

Open work: [TODO.md](TODO.md). Decisions (license, publication):
[docs/decisions/](docs/decisions/README.md). Protocol notes: [notes/init-sequenz.md](notes/init-sequenz.md).

## What works

- Playback 18 channels and capture 18 channels at 32/44.1/48/64/88.2/96/128/192 kHz. The
  device carries fewer ADAT channels at double and quad speed (14 at 64–96 kHz, 12 at
  128/192 kHz); the missing channels stay silent. 176.4 kHz is blocked (the device plays
  choppy there).
- Named PipeWire devices (output 1/2 … 7/8, S/PDIF, ADAT, input 1 … 8); input and output
  are clocked as one device. Pass-through via PipeWire at quantum 64 and app buffer 64×2:
  11.7 ms (60 s without xrun).
- Input controls: gain, Hi-Z and +4dBu for input 3/4 measured on the device; mic gain 1/2 and
  48 V phantom power checked with a microphone.
- Output levels: controls for line out 1–6 and phones (+6 dB … −58 dB, mute), measured.
- Hardware monitoring: the full TotalMix matrix as ALSA controls (648 crosspoints + 18
  faders). Turning the knob on the device updates the ALSA controls.
- Level meters (peak and RMS) as ALSA controls.
- Clock source and sync status (internal, S/PDIF, optical, word clock) as ALSA controls.
- MIDI: 2 ports, both confirmed via cable loopback (incl. 2 KB SysEx).
- Latency: signal path output → input fixed at 227 frames (4.73 ms at 48 kHz); pass-through
  in an app 6.7 ms (32×3) or 7.4 ms (64×2). Smallest stable buffer 32×3 / 64×2.
- Survives unplug/replug, suspend/resume and sample rate changes; 10 min without xrun.
- Scenes: `bin/uc-mix` saves/loads all controls; an optional user service restores the last
  state after boot and after plug-in.

All of this was tested with one device on one machine (Ubuntu, kernel 7.0).

## Requirements

- The device in **Mac mode** (USB ID `2a39:3fc6`). The mode is chosen on the device itself
  (see the agfline README); the Windows mode (`2a39:3fc5`) is not supported.
- **Linux kernel 7.0.x.** The patch is made against `sound/usb` of Linux v7.0.14 (the base of
  Ubuntu's 7.0.0 kernels). Other kernel series need the patch rebased.
- Kernel headers for the running kernel, `make` and `gcc`, `git`, `dkms`, `alsa-utils`;
  PipeWire with WirePlumber for the named devices.
- **Only with Secure Boot on:** a Machine Owner Key (MOK) to sign the module, and `openssl`
  and `mokutil` to create and enroll it. With Secure Boot on, the kernel only loads signed
  modules. With Secure Boot off, the scripts do not sign and need no key.
- On Debian/Ubuntu (`apt-get`), `dkms/install.sh` installs missing packages itself. On other
  distributions it names what is missing; install it with your package manager.

On Ubuntu:

```bash
sudo apt install build-essential git dkms openssl mokutil alsa-utils linux-headers-$(uname -r)
```

To check whether Secure Boot is on: `mokutil --sb-state`.

## Install

1. Get the sources and the kernel tree (sparse clone of `sound/usb`, then the patch is applied):

   ```bash
   git clone https://github.com/unihad/fireface-uc-linux
   cd fireface-uc-linux
   kernel/setup.sh
   ```

2. **Only with Secure Boot on:** the module needs a signing key that is enrolled as MOK.

   First check whether your system already has one for DKMS (Ubuntu creates it in
   `/var/lib/shim-signed/mok/`, e.g. for the NVIDIA driver):

   ```bash
   sudo mokutil --test-key /var/lib/shim-signed/mok/MOK.der
   ```

   If this says "is already enrolled", skip the rest of this step: `dkms/install.sh` uses that
   key. If it says "is not enrolled", enroll it with
   `sudo mokutil --import /var/lib/shim-signed/mok/MOK.der` and reboot as described below.

   If the file does not exist, create your own key and enroll it as MOK (once). The key
   stays in `kernel/mok/`, which is ignored by Git:

   ```bash
   mkdir -p kernel/mok && cd kernel/mok
   openssl req -new -x509 -newkey rsa:2048 -nodes -days 36500 -sha256 \
       -subj "/CN=Fireface UC snd-usb-audio module signing/" -keyout MOK.priv -outform DER -out MOK.der
   sudo mokutil --import MOK.der
   cd ../..
   ```

   `mokutil` asks for a one-time password. Reboot; the MOK manager starts → "Enroll MOK" →
   enter the password.

3. Build and install the module with DKMS:

   ```bash
   dkms/install.sh
   ```

   This installs the module to `/lib/modules/<kernel>/updates/dkms/`. It replaces the system
   `snd-usb-audio` and is rebuilt automatically on kernel updates of the 7.0.x series. With
   Secure Boot on it is signed with your MOK: a key from `kernel/mok/` is copied to
   `/var/lib/shim-signed/mok/` (Ubuntu's default location for DKMS); without `kernel/mok/` the
   enrolled key already there is used. `/etc/dkms/framework.conf.d/fireface-uc.conf` points
   DKMS to it. If `/var/lib/shim-signed/mok/` already holds a different key, the script stops
   and overwrites nothing; if that key is enrolled, move `kernel/mok/` away and run it again.
   The new module is active after the next reboot, or right now with `kernel/restore.sh`
   (restarts PipeWire).

4. Check that the card is there:

   ```bash
   cat /proc/asound/cards     # a line with "USB-Audio - Fireface UC"
   ```

### PipeWire

```bash
mkdir -p ~/.config/pipewire/pipewire.conf.d ~/.config/wireplumber/wireplumber.conf.d
cp pipewire/51-fireface-uc-sync.conf ~/.config/wireplumber/wireplumber.conf.d/
cp pipewire/50-fireface-uc.conf ~/.config/pipewire/pipewire.conf.d/
systemctl --user restart pipewire wireplumber
```

- `51-fireface-uc-sync.conf` gives the UC's ALSA nodes fixed names (`fireface_uc.hw_output`,
  `fireface_uc.hw_input`; without it they contain the serial number) and clocks input and
  output as one device. This saves 5–12 ms of latency through PipeWire.
- `50-fireface-uc.conf` creates the named devices ("Fireface UC Output 1/2", "Fireface UC
  Input 1", …) on top of these fixed names, so it works with any UC. It is generated by
  `pipewire/make-conf.py`.

### Scenes and restore after plug-in (optional)

```bash
bin/uc-mix status            # what is routed/set (only differences from the default)
bin/uc-mix save live-set1    # save all controls as a scene (~/.config/fireface-uc/szenen/)
bin/uc-mix load live-set1    # load a scene
bin/uc-mix install           # user service: restore the last state after plug-in/boot
```

Scenes saved under an older card ID (older builds of this driver put the serial number into
it) are moved to the current ID when they are loaded.

### libusb tools (optional)

The tools in `test/` talk to the device via libusb. They need the udev rule and a Python
environment:

```bash
sudo cp udev/50-rme-fireface-uc.rules /etc/udev/rules.d/ && sudo udevadm control --reload
uv venv .venv && uv pip install --python .venv/bin/python libusb1
```

## Use

The ALSA card ID is `FirefaceUC` (a second UC gets `FirefaceUC_1`):

```bash
amixer -c FirefaceUC cset name='Phones L from Mic 1 Playback Volume' 131   # 131 = 0 dB, 0 = off
amixer -c FirefaceUC contents | less                                      # all controls
```

- Playback and capture have 18 channels: 1–6 line, 7/8 phones, 9/10 S/PDIF, 11–18 ADAT 1–8.
  The frame counter the device expects in each playback frame is filled in by the driver.
- Matrix controls are named `<output> from <input|PCM n> Playback Volume`; each output has a
  fader `<output> Mix Playback Volume`.
- Input 3/4: `Line 3 Hi-Z Switch` (+10 dB for instruments) and `Line 3 +4dBu Switch` (input
  for +4 dBu instead of −10 dBV, measured −11.5 dB; called `PAD` in earlier builds, `uc-mix`
  renames it in old scenes), likewise for line 4.
- MIDI: `hw:FirefaceUC,0,0` and `hw:FirefaceUC,0,1` ("Fireface UC Port 1" and "Port 2").
- The default matrix also routes PCM 1/2 to the phones.

## Uninstall

```bash
bin/uc-mix uninstall            # if the service was installed
dkms/uninstall.sh               # modprobe loads the system snd-usb-audio again
kernel/restore.sh               # load it right now (or reboot)
rm ~/.config/pipewire/pipewire.conf.d/50-fireface-uc.conf \
   ~/.config/wireplumber/wireplumber.conf.d/51-fireface-uc-sync.conf
```

`dkms/uninstall.sh` keeps the signing key and `/etc/dkms/framework.conf.d/fireface-uc.conf`,
because other DKMS modules may use them. To remove the MOK as well:
`sudo mokutil --delete kernel/mok/MOK.der` (confirm in the MOK manager after the reboot).

## Development

```bash
kernel/build.sh       # build (and with Secure Boot sign) the module after code changes
kernel/load-dev.sh    # load the development module until the next reboot
kernel/restore.sh     # back to the installed module
```

- `load-dev.sh` and `restore.sh` stop PipeWire, WirePlumber and `fireface-uc-mix` and start
  them again afterwards. Programs that keep the sound devices open must be closed first; the
  script lists them. More user services to stop and restart (e.g. a DAW running as a
  service) go into `~/.config/fireface-uc/restart-units`, one unit per line.
- After changes to the kernel tree, update the patch with
  `git -C kernel/linux-7.0.14 diff > kernel/0001-ALSA-usb-audio-Add-quirk-for-RME-Fireface-UC.patch`,
  commit, then run `dkms/install.sh` again.
- `bin/pw-rt-check` checks that the PipeWire audio thread has real-time priority.

## Repository layout

| Path | Content |
|---|---|
| `kernel/0001-…patch` | Changes to `sound/usb` (base Linux v7.0.14) |
| `kernel/setup.sh` | Fetch kernel sources, apply the patch, set up the build directory |
| `kernel/build.sh` | Build the module; with Secure Boot on, sign it with your MOK |
| `kernel/load-dev.sh` / `restore.sh` | Load the development module / the installed module (DKMS or system) |
| `dkms/install.sh` / `uninstall.sh` | Install / remove the module permanently via DKMS |
| `pipewire/` | Named inputs/outputs (`50-…`, generated by `make-conf.py`) and the sync rule (`51-…`) |
| `udev/50-rme-fireface-uc.rules` | libusb access without root |
| `bin/uc-mix` | Save/load scenes, show the state, service for automatic restore |
| `bin/pw-rt-check` | Check real-time priority of PipeWire's audio thread |
| `notes/init-sequenz.md` | Protocol: init, registers, sample rate, packet formats, measurements |
| `test/uc_test.py` | Userspace reference: init + streaming via libusb |
| `test/uc_ctl.py` | Set gain/Hi-Z/+4dBu/48 V via libusb |
| `test/uc_raw.py` / `uc_meters.py` | Send any vendor request / read the level meters (research) |
| `test/latency.c` / `jack_latency.c` | Measure round-trip latency via ALSA / JACK (cable output → input) |
| `test/rate_switch.c` | Check sample rate changes |
| `test/make_wav.py` | 18-channel test WAV |
| `test/test_uc_mix.sh` | Test of `bin/uc-mix` without a device (scenes with an older card ID or control names) |
| `test/test_install.sh` | Test of `dkms/install.sh` and `kernel/build.sh` without a device (Secure Boot on/off, existing DKMS key, missing packages) |
| `tools/` | usbmon pcapng parser and iso packet analysis |

## Known limits

- **Kernel 7.0.x only.** DKMS builds the module only for this series
  (`BUILD_EXCLUSIVE_KERNEL` in `dkms/dkms.conf`); on other kernels the system module stays.
- **The whole `snd-usb-audio` is replaced**, not only the Fireface UC part. All USB audio
  devices on the machine use this build.
- **176.4 kHz is blocked**; the device plays choppy at this rate.
- Builds before 2026-12-04 put the serial number into the card ID, and their MIDI port names
  are cut off.
- The PipeWire configuration supports one UC at a time (both would get the same node names).
- The installation was tested on Ubuntu with Secure Boot on. Secure Boot off and other
  distributions are only tested with stubs (`test/test_install.sh`).
- Digital output levels are untested. See [TODO.md](TODO.md) for more.

## Credits

The protocol knowledge comes from the reverse engineering by agfline in
[agfline/RME-Fireface-UC-Drivers](https://github.com/agfline/RME-Fireface-UC-Drivers): USB
captures of the macOS driver and notes on the init sequence, sample rate and registers.
Thank you!

That repository has no license file and its README states no license (checked 2026-12-04).
So this project copies no code or files from it. It uses the facts about the protocol
described and recorded there; the driver, scripts and tools here were written from scratch
and checked against the device. To follow the protocol notes, clone it next to this repo:
`git clone https://github.com/agfline/RME-Fireface-UC-Drivers vendor/agfline-RME-Fireface-UC-Drivers`
(`vendor/` is ignored by Git).

## License

GPL-2.0 for the whole repository (kernel patch, scripts, tools, configuration), see
[LICENSE](LICENSE). Source files carry `SPDX-License-Identifier: GPL-2.0-only`. The patch
changes files of the Linux kernel, which keep their own license headers.
