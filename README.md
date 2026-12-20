# One UI Dejank

**English** | [中文](README_CN.md)

Fixes for animation stutter on Samsung One UI (Snapdragon).
A root module with an app; each fix has its own switch.

| Switch | What it does | Measured¹ |
|---|---|---|
| **Render path** | | |
| Real-time scheduling | The main and render threads of System UI and the home app, and system_server's three animation threads, run as `SCHED_FIFO` 1. Google's `sys.use_fifo_ui` is turned off: it demotes an app as soon as it leaves the front. | system_server's animation threads waiting for a CPU: 538–900 → 12–51 ms per trace |
| Skip composition boost | Sets `vendor.display.enable_perf_hint_large_comp_cycle=0`. Offered only where the perf service's configuration ignores that request. | The display service waiting for the perf service: 178 ms, longest 73 ms → none per 9 s |
| **Kept in RAM** | | |
| System UI, home app, system_server | Each process in its own memory group with `memory.swap.max=0`: its heap is never swapped out, its file pages are reclaimed as usual. system_server is off by default. | |
| **Memory allocation** | | |
| GPU memory | The Adreno driver takes a smaller block instead of reclaiming memory for a large one. | Waits for a large block: 1400–2700 → about 30 per 7 s |
| Kernel | A kernel request that can fall back to `vmalloc` no longer reclaims for contiguous memory first, as in Linux 6.16. Off by default. | |

¹ One Galaxy Z Fold8 (SM-F971B, kernel 6.12 android16), Perfetto traces.

## Requirements

- Root with a module manager: KernelSU, Magisk or APatch.
- A Snapdragon phone with One UI. Only the phone above has run it.
- The GPU and kernel fixes are built for the GKI kernel series `android12-5.10` to `android16-6.12`; only `android16-6.12` has run on a phone.

A fix that cannot work on a device says why and does nothing.

## Install

1. Download the zip from [Releases](https://github.com/arcatva/oneui-dejank/releases) and flash it in your root manager. It installs the app.
2. Open **Dejank**, grant root, tap **Apply**.

Some settings are read only as Android or the display service starts. The app then shows **Restart needed** and offers a soft restart. Where root starts after boot, Skip composition boost needs that once per boot.

## Undo

Switch a fix off, or disable the module and reboot. Nothing is written to `/system` or `/vendor`.

If the phone goes down while the fixes are being applied, the next boot applies nothing until you tap **Resume**.

## How the fixes were found

Perfetto traces (scheduler, memory reclaim, binder, block I/O) while reproducing the stutter. For every late frame: what was the thread drawing it waiting for?

**A CPU.** Under load the thermal limits held the cores at about 1.6 GHz while 40 to 70 threads waited for one. Android's own switch makes only the app in front real-time; System UI drawing over another app, the home app animating while an app opens, and system_server's animation threads queued with everything else.

**The perf service.** On frames the GPU composes, Qualcomm's display service asks the perf service for higher clocks and waits for the reply before it composes. The thread that answers runs at normal priority, so under load the frame waited for it: 73 ms once. The phone's `perfboostsconfig.xml` has that request (`0x1097`) switched off for this chip, and through the 73 ms and 50 ms calls the CPU's minimum frequency stayed at 883 MHz. Turning the request off loses nothing.

**A large block of memory.** Allocation waits came in the Adreno driver's pool sizes (32 KB to 1 MB), never single pages, nearly all of them on SurfaceFlinger, System UI and the home app. A device-tree value, `qcom,mempool-retry-min-order`, makes the driver reclaim memory and retry before it settles for a smaller block. [`kgsl_nowait`](kmod/kgsl_nowait.c) sets that one number to 0 and restores it when unloaded; no code is patched.

## Not fixed

- A hot phone: thermal limits cap the CPU, and frames get less of it.
- Apps reclaiming memory themselves when many are kept alive.

## Build

CI builds everything: [`build.yml`](.github/workflows/build.yml).

```sh
bash tests/run.sh dash          # module scripts against a simulated phone
./gradlew :app:assembleRelease  # the app
```

The kernel modules are built once per GKI kernel series; see the `kmod` job.

## License

[GPL-2.0](LICENSE)
