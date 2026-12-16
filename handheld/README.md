# fs2open for aarch64 Linux handhelds

A personal PortMaster-style port of fs2open for handhelds with Mali GPUs. It is not meant for upstream.

The game runs with GLES by default. Adding `-vulkan` to `GAME_ARGS` in `fs2open.sh` uses the firmware's own Vulkan driver instead. If Vulkan then fails to start, the script runs the game again with GLES.

Tested on these devices:

| Device | Firmware | GLES | Vulkan with `-vulkan` |
|---|---|---|---|
| RK3566 / Mali-G52 | dArkOS (5.10) | yes | Mali blob |
| RK3326 / Mali-G31 | dArkOS (5.10) | yes | Mali blob |
| RK3326 / Mali-G31 | dArkOS (4.4), AmberELEC | yes | no driver |
| H700 / Mali-G31 | knulli, muOS (fbdev) | yes | no driver |
| RK3566 | ROCKNIX (libmali or panfrost) | yes | Mali blob, or panvk |

Until 2026-12-14 the port also shipped malisx2 as a Vulkan driver for the firmwares without one. `malisx2-report.md` describes what that took and why it was dropped.

## What the engine changes do

- **GLES 3 renderer on Mali**
  - The ImGui loader works on GLES.
  - The Mali blob offers only 4 draw buffers, so deferred lighting and decals are disabled there.
  - The ship shader uses fewer varyings, to stay within the Mali r13p0 limit of 60.
  - X11/GLX is left out of GLES builds.
- **Software mouse cursor** with `-software_cursor`.
- **Mouse recentering** with `-mouse_recenter`, for drivers without a working relative mouse mode.
- **Controller**
  - The first connected controller is selected as Joy-0 when none is set.
  - The left stick moves the menu cursor.
- **Plain black background behind popups.** Handheld builds don't capture the screen.
- **Default controls for new pilots** come from the embedded `code/def_files/data/tables/controlconfigdefaults.tbl`, generated from a preset saved in game: bind in the controls screen, copy `conf/data/players/presets/<name>.json` off the device, run `handheld/preset-to-tbl.py <name>.json` and rebuild. The current layout keeps the controller on the Turn (Yaw) and Pitch axes only, fires with the left and right mouse buttons and puts everything else on keys, for gptokeyb2. Under that table, the engine's own defaults also drop every controller binding except those two axes. A mod that ships its own `controlconfigdefaults.tbl` replaces ours. New pilots start with Use Mouse set to Mouse (retail set Joy-0, where clicks only match Joy-0 bindings). Existing pilots keep their bindings and setting.
- **Comms menu navigation owns its buttons.** The existing Communication Menu Move Up / Move Down / Select actions (Computer tab, unbound by default) are only active while the comms menu is open, and then any other action bound to the same keys or buttons is ignored. The D-pad and a confirm button can carry both normal actions and the comms menu, and the controls screen doesn't flag them as conflicts.
- **Aspect-correct scaling.** When the render resolution differs from the screen's, the frame is scaled to fit with its own aspect ratio and black bars around it, in GLES and Vulkan, and mouse input is mapped through the same rectangle. `fs2open.sh` renders at 640x480 by default (`RENDER_RES`; empty uses the in-game Resolution setting).
- **GLES speed on Mali**
  - Small writes to the immediate vertex buffer go through an unsynchronized map instead of `glBufferSubData`.
  - The back buffer is RGBA8, and passes that overwrite a target invalidate it first.
  - The sRGB and Blinn-Phong math in fragment shaders runs at mediump. `FS2_GLES_HIGHP=1` turns this off.
  - Without S3TC, DXT1 images are decompressed to 16 bits per pixel instead of 32 (OpenGL only). `FS2_DXT1_32BIT=1` turns this off.
- **Defaults for new pilots and first launches**, built into the binary (`code/def_files/data/tables/`)
  - `handheld-mod.tbm`: new pilots start with the Medium detail preset instead of Very High.
  - `handheld-defs.tbm`: lowers the Medium preset. It also turns off post-processing, lightshafts, soft particles, deferred lighting, 3D shockwaves and motion debris, and sets bilinear filtering with no anisotropic filtering.
  - Settings already saved in a pilot or in `conf/data/*_settings.ini` keep their values.
  - `Graphics.Anisotropy` can now be set in `default_settings.tbl`.

## Files here

- `fs2open.sh`: the launch script. Its settings are described at its top.
- `toolchain-aarch64.cmake`: the CMake toolchain for the cross build.
- `malisx2-report.md`: notes on the malisx2 setup that was removed, for a future attempt.
- `sdl3-shim/sdl3-shim-vulkan.patch`: changes to the SDL3-on-SDL2 shim ([bmdhacks/SDL](https://github.com/bmdhacks/SDL/tree/sdl2-backend), branch `sdl2-backend`, base commit `6057d79`).
  - Vulkan windows, through SDL2 or `VK_KHR_display`.
  - Releasing SDL2's DRM master.
  - Falling back to its sdl2 driver when the firmware names another video driver.
  - `SDL3SHIM_HIDE_CURSOR`.

## Building

These commands were used on Ubuntu 22.04 (WSL), with `aarch64-linux-gnu-gcc` 11 and CMake 4.5. The resulting binaries need glibc 2.35.

### The game

The cross build needs the host's `embedfile` tool. Build it first:

```bash
mkdir -p build/host-embedfile && g++ -O2 -std=c++17 -o build/host-embedfile/embedfile tools/embedfile/embedfile.cpp
```

Then configure and build. For a GLES-only build, replace `-DFSO_BUILD_WITH_VULKAN=ON -DVULKAN_USE_PRECOMPILED=ON` with `-DFSO_BUILD_WITH_VULKAN=OFF`. Vulkan is on by default.

```bash
mkdir -p build/aarch64-vulkan && cd build/aarch64-vulkan && cmake ../.. -G "Unix Makefiles" \
  -DCMAKE_TOOLCHAIN_FILE=$PWD/../../handheld/toolchain-aarch64.cmake -DCMAKE_BUILD_TYPE=Release \
  -DFSO_BUILD_WITH_OPENGL=ON -DFSO_BUILD_WITH_OPENGL_ES=ON -DFSO_BUILD_WITH_VULKAN=ON -DVULKAN_USE_PRECOMPILED=ON \
  -DFSO_BUILD_WITH_FFX=OFF -DFSO_BUILD_WITH_OPENXR=OFF -DFSO_BUILD_QTFRED=OFF -DFSO_BUILD_FRED2=OFF \
  -DFSO_BUILD_TOOLS=OFF -DFSO_BUILD_TESTS=OFF -DFSO_BUILD_WITH_DISCORD=OFF \
  -DSDL3_USE_PRECOMPILED=ON -DFFMPEG_USE_PRECOMPILED=ON -DOPENAL_USE_PRECOMPILED=ON \
  -DEMBEDFILE_PATH=$PWD/../host-embedfile/embedfile -DFSO_BUILD_INCLUDED_LIBS=ON \
  -DCMAKE_EXE_LINKER_FLAGS=-Wl,--as-needed -DFSO_RELEASE_LOGGING=ON
```

```bash
make -j$(nproc)
```

The result is `bin/fs2_open_<version>_arm64`. Strip it and rename it to `fs2open.aarch64`.

### The SDL3 shim

```bash
git clone -b sdl2-backend https://github.com/bmdhacks/SDL.git sdl3-shim && git -C sdl3-shim checkout 6057d79 && git -C sdl3-shim apply ../handheld/sdl3-shim/sdl3-shim-vulkan.patch
```

```bash
git clone --depth 1 https://github.com/KhronosGroup/SPIRV-Cross.git
```

```bash
mkdir -p shim-build && cd shim-build && cmake ../sdl3-shim -G "Unix Makefiles" \
  -DCMAKE_TOOLCHAIN_FILE=/path/to/handheld/toolchain-aarch64.cmake -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_C_FLAGS="-mcpu=cortex-a35" -DCMAKE_CXX_FLAGS="-mcpu=cortex-a35" \
  -DSDL_SDL2_BACKEND=ON -DSDL_SPIRV_CROSS_DIR=/path/to/SPIRV-Cross -DSDL_UNIX_CONSOLE_BUILD=ON \
  -DSDL_X11=OFF -DSDL_WAYLAND=OFF -DSDL_KMSDRM=OFF -DSDL_PIPEWIRE=OFF -DSDL_PULSEAUDIO=OFF -DSDL_ALSA=OFF \
  -DSDL_SNDIO=OFF -DSDL_OSS=OFF -DSDL_JACK=OFF -DSDL_OFFSCREEN=OFF -DSDL_DUMMYVIDEO=OFF \
  -DSDL_DUMMYAUDIO=OFF -DSDL_DISKAUDIO=OFF -DSDL_VULKAN=ON -DSDL_RENDER_VULKAN=OFF \
  -DSDL_GPU=ON -DSDL_RENDER_GPU=ON -DSDL_TESTS=OFF -DSDL_EXAMPLES=OFF -DSDL_STATIC=OFF && make -j$(nproc)
```

Strip `libSDL3.so.0.5.0` and ship it as `libs.aarch64/libSDL3.so.0`. Only the shim can be shipped, never the real SDL3.

## Port folder layout

```
fs2open/
  fs2open.aarch64
  libs.aarch64/                 the shim as libSDL3.so.0, OpenAL, FFmpeg, libshaderc_shared.so.1 (prebuilt)
  licenses/
```

- The OpenAL, FFmpeg and shaderc libraries come from the prebuilt packages that CMake downloads into `build/*/lib/prebuilt/`.
- With `-vulkan`, the firmware's own Vulkan loader and driver are used; the port ships none.
