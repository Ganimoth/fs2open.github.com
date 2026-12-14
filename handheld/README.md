# fs2open for aarch64 Linux handhelds

A personal PortMaster-style port of fs2open for handhelds with Mali GPUs. It is not meant for upstream.

Tested on these devices:

| Device | Firmware | Renderer picked |
|---|---|---|
| RK3566 / Mali-G52 | dArkOS (5.10) | Vulkan, Mali blob |
| RK3326 / Mali-G31 | dArkOS (5.10) | Vulkan, Mali blob |
| RK3326 / Mali-G31 | dArkOS (4.4), AmberELEC | Vulkan, malisx2 |
| H700 / Mali-G31 | knulli, muOS (fbdev) | Vulkan, malisx2 |
| RK3566 | ROCKNIX (libmali or panfrost/panvk) | Vulkan, system driver |

Without a usable Vulkan driver, the game runs on GLES.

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

## Files here

- `fs2open.sh`: the launch script. It picks the renderer by probing each Vulkan driver, and falls back to GLES. Its settings are described at its top.
- `toolchain-aarch64.cmake`: the CMake toolchain for the cross build.
- `vkprobe/vkprobe.c`: the Vulkan check the launch script runs before using a driver.
- `malisx2/`
  - `malisx2_icd.json`: a driver file with a path relative to itself.
  - `gbm_stub.c`: a libgbm stand-in that forwards to the system's GBM when there is one.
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

### vkprobe and the libgbm stand-in

```bash
aarch64-linux-gnu-gcc -O2 -std=c11 -D_GNU_SOURCE -I build/aarch64-vulkan/lib/prebuilt/vulkan-headers/include -o vkprobe.aarch64 handheld/vkprobe/vkprobe.c -ldl
```

```bash
aarch64-linux-gnu-gcc -O2 -shared -fPIC -fvisibility=hidden -Wl,-soname,libgbm.so.1 -o libgbm.so.1 handheld/malisx2/gbm_stub.c -ldl -lpthread
```

## Port folder layout

```
fs2open/
  fs2open.aarch64
  vkprobe.aarch64
  libs.aarch64/                 the shim as libSDL3.so.0, OpenAL, FFmpeg, libshaderc_shared.so.1 (prebuilt)
  libs.aarch64.vulkan-loader/   libvulkan.so.1 from the prebuilt package, used with malisx2 only
  malisx2/
    malisx2_icd.json            from handheld/malisx2
    libvulkan_malisx2.so        from the malisx2 release, see below
    libs/drm/libdrm.so.2        Ubuntu 22.04 arm64 libdrm2 (libdrm2_2.4.113-2~ubuntu0.22.04.1_arm64.deb)
    libs/gbm/libgbm.so.1        the stand-in built above
  licenses/
```

- The OpenAL, FFmpeg, shaderc and Vulkan loader libraries come from the prebuilt packages that CMake downloads into `build/*/lib/prebuilt/`.
- malisx2 is the 0.7.0 release from [bmdhacks/malisx2](https://github.com/bmdhacks/malisx2/releases). Its library SHA-256 is `da775a58085f37b77fe2666752136a25e47377586628a01782c40abcbd456842`.
- `libs/drm` and `libs/gbm` go on the library path only when the firmware lacks those libraries.
