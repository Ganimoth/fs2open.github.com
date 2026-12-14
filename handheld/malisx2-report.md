# malisx2 in the fs2open handheld port: what it took

This report records how malisx2 was made to work as a bundled Vulkan driver, firmware by firmware, and why it was dropped. It is for whoever picks it up again.

## Summary

- [malisx2](https://github.com/bmdhacks/malisx2) is an open Vulkan driver for Mali Bifrost GPUs. It talks to Arm's kbase kernel driver (`/dev/mali0`) directly, so it needs neither the Mali blob nor panfrost.
- The port shipped it as a fallback Vulkan driver for firmwares without one: AmberELEC on the RK3326, and knulli and muOS on the H700. On those it beat GLES, but the setup grew a lot of moving parts. Each firmware failed in its own way, and every distro update could break it again.
- It was dropped on 2026-12-14. The GLES renderer had become fast enough after the Mali-specific speedups (RK3326 GLES went from 13–14 to 40–45 fps), so the gain no longer justified the upkeep.
- What stays: the Vulkan-enabled build, and the SDL3 shim with Vulkan support (both of its window paths). Users opt in with `-vulkan`, and the firmware's own Vulkan driver is used.

The removed files are in commit `ac1938b9f` on branch `handheld-port`:
- `handheld/fs2open.sh`: the launch script with driver probing and malisx2 setup.
- `handheld/malisx2/malisx2_icd.json` and `handheld/malisx2/gbm_stub.c`.
- `handheld/vkprobe/vkprobe.c`.
- `handheld/README.md`: build commands for vkprobe and the libgbm stand-in, and the port folder layout.

## Results

Same scene and settings each time. GLES figures are from before the GLES speedups.

| Device | Firmware | Vulkan driver | Vulkan fps | GLES fps then |
|---|---|---|---|---|
| RK3566 / Mali-G52 | dArkOS | Mali blob | ~60 | 27 |
| RK3326 / Mali-G31 | dArkOS (5.10 kernel) | Mali blob | 45–50 | 13–14 |
| RK3326 / Mali-G31 | AmberELEC | malisx2 | ~40 | 13–14 |
| H700 / Mali-G31 | knulli (fbdev) | malisx2 | ~50 | 30 |
| H700 / Mali-G31 | muOS (fbdev) | malisx2 | ran, like knulli | – |
| RK3566 | ROCKNIX (libmali or panfrost) | blob, or panvk | ran | – |

malisx2 was never compared with the blob on the same device. The fairest test would have been the RK3566 on dArkOS, where both drivers present the same way.

## What malisx2 needs

- **Version used:** 0.7.0 release. Library SHA-256: `da775a58085f37b77fe2666752136a25e47377586628a01782c40abcbd456842`. The release's `MANIFEST.json` was shipped for tracking.
- **Kernel:** kbase, so `/dev/mali0` must exist. It doesn't work on panfrost or panthor kernels.
- **Vulkan:** 1.1 on the G31 and G52, which is the game's minimum.
- **glibc:** 2.34 or newer. The port's baseline is 2.35 anyway.
- **Libraries:** it links `libdrm.so.2` and `libgbm.so.1`. The release notes call both hard requirements, but in fbdev mode neither is actually called (see knulli).
- **A Vulkan loader:** AmberELEC, knulli and muOS have none, so one had to be bundled.
- **Display:**
  - On DRM firmwares it presents through `VK_KHR_display`, using Mesa's display code.
  - On fbdev firmwares (the H700's 4.9 BSP kernels: `/dev/fb0` and no `/dev/dri`) it has its own mode. It renders into CPU-readable memory, and a background thread copies each frame to `/dev/fb0`, synced to refresh. Rotated panels are handled.

## How it was loaded

All of this was in `fs2open.sh` (commit `ac1938b9f`).

1. **Relocatable driver file.** The release's JSON hard-codes `/storage/malisx2/...`, and its wrapper script writes a temp file under `/tmp` when the folder lives elsewhere. Instead, the port used a JSON whose `library_path` is relative to the JSON itself, which the loader supports:

   ```json
   { "file_format_version": "1.0.1",
     "ICD": { "library_path": "./libvulkan_malisx2.so", "library_arch": "64", "api_version": "1.3.0" } }
   ```

2. **Only malisx2, only for the game process:**
   - `VK_DRIVER_FILES`, plus the older name `VK_ICD_FILENAMES`, both pointing at that JSON;
   - `unset VK_ADD_DRIVER_FILES`;
   - `VK_LOADER_LAYERS_DISABLE='~implicit~'`, so the firmware's layers stay out.

3. **Bundled loader in its own folder.** The loader from the prebuilt package went in `libs.aarch64.vulkan-loader/libvulkan.so.1`, which was added to `LD_LIBRARY_PATH` only in malisx2 mode. Putting it in `libs.aarch64/` would replace the firmware's loader in every mode. The script accepted both places, after muOS testing put it in the wrong one.

4. **libdrm and libgbm stand-ins, only where missing:**
   - `malisx2/libs/drm/libdrm.so.2`: the real libdrm from the Ubuntu 22.04 arm64 package `libdrm2_2.4.113-2~ubuntu0.22.04.1`. It needs only libc.
   - `malisx2/libs/gbm/libgbm.so.1`: a stand-in, `gbm_stub.c`. It forwards every call to a real GBM when it finds one, in this order:
     1. `FS2_GBM_LIB`;
     2. a GBM already loaded in the process (for example by SDL2);
     3. `libgbm.so`, then the Mali blob's usual library names.
     
     Otherwise it fails each call cleanly. The real libgbm would have pulled in Wayland and Mesa.
   - Each was added only when the system had no such library. "Has" meant any folder on `LD_LIBRARY_PATH`, the usual system folders, or `ldconfig -p`. The port's own folders didn't count.

5. **Probe before use** (`vkprobe.aarch64`, 10 KB). Each candidate driver (system first, then malisx2) was set up in a subshell and probed with exactly the game's environment. The probe required:
   - a real GPU, not llvmpipe;
   - Vulkan 1.1 and a graphics queue;
   - a device that could be created;
   - a display, when there was no Wayland or X11 (`--display`).

   It ran under `timeout 20`.

6. **GLES rerun.** If a Vulkan run exited non-zero before the log said `Initializing path renderer`, the script ran the game again with GLES. The failed log was kept as `conf/data/fs2_open_vulkan_failed.log`.

## Firmware by firmware

### knulli on the H700 (fbdev)
- **No `libdrm.so.2` or `libgbm.so.1`.** malisx2 wouldn't even load. Shipping both fixed it: on fbdev malisx2 never calls them, because those calls only happen once a DRM display is found.
- **`/dev/mali0` exists and is world-writable.** The H700's older kbase interface was accepted.
- **knulli's SDL2 there has no Vulkan,** so the shim falls back to its `VK_KHR_display` path, and malisx2's fbdev mode provides the display.
- **Setup mistakes that cost time,** each with a recognisable error:
  - `Vulkan support is either not configured in SDL or not available in current SDL video driver (sdl2)`: an old, unpatched shim was still in `libs.aarch64/`.
  - `Failed loading libvulkan.so.1`: the bundled loader folder hadn't been copied.
  - `Installed Vulkan doesn't implement the VK_KHR_surface extension`: the loader ran but malisx2 didn't load. Here the libs were in the wrong folders. This error always means the driver failed to load, leaving only the loader's own extensions.
- **Result:** ~50 fps against 30 on GLES at the time. Part of the gap to the blob is built in: the per-frame CPU copy to `/dev/fb0`.

### muOS on the H700 (fbdev)
- Same hardware and needs as knulli.
- **Extra pitfall:** muOS keeps libraries in `/opt/muos/extra/lib`, and ROCKNIX uses `/usr/lib/compat`. A check that looked only in the standard folders would wrongly decide a library was missing. The bundled copy would then go first on the path for the whole process, the firmware's SDL2 included. That's why `have_lib` searched `LD_LIBRARY_PATH` and `ldconfig`.
- The same "doesn't implement VK_KHR_surface" error appeared until `malisx2/libs/drm` and `malisx2/libs/gbm` were in place.

### AmberELEC on the RK3326 (DRM, Mali blob r13p0, no Vulkan driver)
The hardest one. It needed two shim changes and a smarter libgbm.

1. **"No plane supports the selected resolution."** SDL's `VK_KHR_display` code looks for a display plane that is already showing the display. malisx2 on DRM uses Mesa's display code, which reports that only after it has set the mode itself, and it sets the mode after the surface exists. The shim now also accepts planes that aren't attached to any display yet but support it (`SDL_vulkan_utils.c`). The dArkOS blob reports planes earlier, and fbdev mode has its own code, so only AmberELEC hit this.
2. **DRM master.** AmberELEC's SDL2 (KMSDRM) opens the screen first and holds DRM master, which malisx2 needs to set the mode. SDL2 hands it over for its own Vulkan windows, but this SDL2 has no Vulkan. The shim now drops master on SDL2's own DRM file descriptors: those open when Vulkan is loaded, before malisx2 opens any. It does this at load time and again after SDL2 creates its window. Log line: `SDL2 backend: released DRM master on SDL2's display fd N`.
3. **GBM lives in the blob.** The script found no `libgbm.so.1` and added the first stand-in, which always failed: `gbm_create_device failed: Function not implemented`. That stand-in became the forwarding version described above, and it found the blob's GBM.
4. **Old kernel interface.** malisx2 accepted kbase `UK 11.7`, but logged:
   - the kernel refused `MEM_JIT_INIT`; it carries on without it;
   - `kbase without sync files`; it signals frame completion to the display another way.
   
   These are the likely reasons it ran ~40 fps against 45–50 for the blob on dArkOS on the same chip.

### dArkOS (RK3326 and RK3566)
- **Uses the Mali blob's own Vulkan.** Here the shim gets Vulkan windows either from SDL2 or through `VK_KHR_display`.
- **A first failure that wasn't the driver:** the device was running the real SDL3 (`Initializing SDL 3.4.18`; the shim reports 3.5.0 and logs `SDL2 backend:` lines). The fix was to make the shim the only SDL3 in the builds, plus a script check that warns when `libSDL3.so.0` isn't the patched shim.
- **Mesa's `device_select` implicit layer** was loaded in front of the blob. The script disabled just that layer for the system driver.
- **The 4.4-kernel variant** (official dArkOS on RK3326, and selectable in darkos4clone) still installs the blob's Vulkan driver file, but that driver can't run on 4.4. The game then died with `No usable displays found or requested display out of range`. This is what led to vkprobe: a driver file on the system proves nothing.

### ROCKNIX (RK3566)
- **Runs sway (Wayland) and sets `SDL_VIDEODRIVER=wayland`.** SDL3 reads that SDL2-era variable and asked the shim for a driver it doesn't have. Fixed in two places:
  - the script sets `SDL_VIDEO_DRIVER=sdl2`;
  - the shim now falls back to `sdl2` for unknown driver names.
- **Implicit layers can't be disabled wholesale for the system driver.** Mali Vulkan on Wayland needs Arm's `vulkan-wsi-layer`. That's why only `device_select` was disabled there, and `~implicit~` only for malisx2.
- **Don't force `SDL3SHIM_VULKAN=display` under a compositor:** sway owns the screen.
- **panfrost and panvk:** with panfrost selected, panvk worked. On the H700, panfrost offers only GLES 3.1, so GLES there needs a version override.
- **sway's cursor** showed on gptokeyb2 clicks. The fix was the shim's `SDL3SHIM_HIDE_CURSOR=1`, which is unrelated to malisx2 but found in the same round.

## Lessons

- **The game can't fall back to GLES by itself.** Once Vulkan fails at startup it exits with an error, so any fallback has to live in the launch script.
- **Check what each firmware really has, not what its files suggest.** A driver file, `/dev/mali0` or a library in one folder all proved misleading on at least one firmware. A real probe with the exact environment was the only check that held up.
- **The quickest diagnosis is `VK_LOADER_DEBUG=error,warn,info,driver`** (the script's `FS2_VK_DEBUG=1`). It names the driver file, the path tried and why `dlopen` failed.
- **Most device failures were copy mistakes:** a missing folder, a library one folder off, an old shim. Every new requirement needed a check that says exactly what is missing.
- **Ideas never tried:**
  - hand malisx2 frames in B8G8R8A8, which `/dev/fb0` uses, to make its fbdev copy cheaper;
  - compare malisx2 with the blob on the RK3566 under dArkOS.
- **Worth sending upstream to bmdhacks:**
  - the shim's Vulkan patch;
  - a note that the release runs on fbdev once `libdrm.so.2` and `libgbm.so.1` exist;
  - a note that a relative `library_path` avoids the wrapper's temp file.

## If it comes back

1. Restore from commit `ac1938b9f`:
   - the `setup_malisx2`, `have_lib`, `probe_vulkan` and `try_vulkan` parts of `handheld/fs2open.sh`;
   - `handheld/malisx2/`;
   - `handheld/vkprobe/`.
2. Rebuild `vkprobe.aarch64` and the libgbm stand-in. The commands are in that commit's `handheld/README.md`.
3. Port folder:
   - `malisx2/`: the driver, the relative JSON, `MANIFEST.json`, `libs/drm/libdrm.so.2` and `libs/gbm/libgbm.so.1`;
   - `libs.aarch64.vulkan-loader/libvulkan.so.1`;
   - `vkprobe.aarch64`;
   - licences for malisx2 and libdrm.
4. The shim needs nothing more: the plane and DRM master changes are still in `sdl3-shim-vulkan.patch`.
5. Check a newer malisx2 release first. Its requirements may have changed, for example around GBM or the kbase versions it accepts.
