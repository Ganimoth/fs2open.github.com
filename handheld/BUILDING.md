# Building the fs2open handheld port

This builds the PortMaster port of fs2open for aarch64 Linux handhelds (RK3326, RK3566, H700 and similar), from the `handheld-port` branch of https://github.com/Ganimoth/fs2open.github.com. You get:

- `fs2open.aarch64`: the game, with the GLES renderer (default) and the Vulkan renderer (`-vulkan`).
- `libSDL3.so.0`: an SDL3-on-SDL2 shim. The game is built against SDL3, but handheld firmwares only ship SDL2.
- The port folder, with the libraries the game needs, their licenses and the launch script.

The FreeSpace 2 game data is not included: players copy their own retail files into the port folder.

The build is a cross build on an x86_64 PC. These steps were used on Ubuntu 22.04 (also works under WSL2), with GCC 11 and CMake 4.5.

## 1. Build machine

Use Ubuntu 22.04. The binaries require the glibc of the system they are built on, and 22.04's glibc 2.35 is what the port supports. A newer distro gives binaries that won't start on older firmwares.

Enable arm64 packages. On Ubuntu they come from `ports.ubuntu.com`, so first limit the existing package sources to amd64. This edits `/etc/apt/sources.list`; on a machine you use for other things, check it first:

```bash
sudo dpkg --add-architecture arm64
```

```bash
sudo sed -i 's/^deb http/deb [arch=amd64] http/' /etc/apt/sources.list
```

```bash
printf 'deb [arch=arm64] http://ports.ubuntu.com/ubuntu-ports jammy%s main restricted universe multiverse\n' "" -updates -security | sudo tee /etc/apt/sources.list.d/arm64-ports.list
```

Install the cross compiler, the build tools and the few arm64 libraries the build links against:

```bash
sudo apt update && sudo apt install gcc-aarch64-linux-gnu g++-aarch64-linux-gnu g++ make git python3-pip libx11-dev:arm64 libxext-dev:arm64
```

Ubuntu 22.04's own CMake is older than the one these steps were tested with. Install a current one for your user:

```bash
pip3 install --user cmake && export PATH="$HOME/.local/bin:$PATH" && cmake --version
```

## 2. Source

```bash
git clone --recursive -b handheld-port https://github.com/Ganimoth/fs2open.github.com.git fs2open && cd fs2open
```

`--recursive` also fetches `lib/libRocket`, a submodule the build needs. All commands below run from this `fs2open` folder unless they say otherwise.

## 3. The game

The build embeds shaders and tables into the binary with a small tool, `embedfile`, which has to run on the build machine. Build it for the host first:

```bash
mkdir -p build/host-embedfile && g++ -O2 -std=c++17 -o build/host-embedfile/embedfile tools/embedfile/embedfile.cpp
```

Configure the cross build. The first configure downloads fs2open's prebuilt arm64 libraries (SDL3 headers, FFmpeg, OpenAL Soft, shaderc) into `build/aarch64-vulkan/lib/prebuilt/`:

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

Build. The first build takes a while; later ones only rebuild what changed:

```bash
make -j$(nproc) Freespace2
```

The result is `bin/fs2_open_<version>_arm64`, here `bin/fs2_open_26_3_0_arm64`.

A build without Vulkan, for GLES only, is smaller and doesn't need shaderc. Configure it the same way in another folder, replacing `-DFSO_BUILD_WITH_VULKAN=ON -DVULKAN_USE_PRECOMPILED=ON` with `-DFSO_BUILD_WITH_VULKAN=OFF`. The released port uses the Vulkan-enabled build, so that players can try `-vulkan`.

## 4. The SDL3 shim

The shim is SDL3 rebuilt to run on top of the firmware's SDL2. It is bmdhacks's `sdl2-backend` branch at a fixed commit, plus the port's patch (`handheld/sdl3-shim/sdl3-shim-vulkan.patch`), which adds Vulkan windows and fixes for several firmwares. Ship only this shim as `libSDL3.so.0`, never a real SDL3: the firmwares' SDL2 has to stay in charge of the display and input.

From the folder that contains `fs2open`:

```bash
git clone -b sdl2-backend https://github.com/bmdhacks/SDL.git sdl3-shim && git -C sdl3-shim checkout 6057d79 && git -C sdl3-shim apply ../fs2open/handheld/sdl3-shim/sdl3-shim-vulkan.patch
```

```bash
git clone https://github.com/KhronosGroup/SPIRV-Cross.git && git -C SPIRV-Cross checkout 41c2648c7d1d45b9c97922af2f6ad75e26802c29
```

```bash
mkdir -p shim-build && cd shim-build && cmake ../sdl3-shim -G "Unix Makefiles" \
  -DCMAKE_TOOLCHAIN_FILE=$PWD/../fs2open/handheld/toolchain-aarch64.cmake -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_C_FLAGS="-mcpu=cortex-a35" -DCMAKE_CXX_FLAGS="-mcpu=cortex-a35" \
  -DSDL_SDL2_BACKEND=ON -DSDL_SPIRV_CROSS_DIR=$PWD/../SPIRV-Cross -DSDL_UNIX_CONSOLE_BUILD=ON \
  -DSDL_X11=OFF -DSDL_WAYLAND=OFF -DSDL_KMSDRM=OFF -DSDL_PIPEWIRE=OFF -DSDL_PULSEAUDIO=OFF -DSDL_ALSA=OFF \
  -DSDL_SNDIO=OFF -DSDL_OSS=OFF -DSDL_JACK=OFF -DSDL_OFFSCREEN=OFF -DSDL_DUMMYVIDEO=OFF \
  -DSDL_DUMMYAUDIO=OFF -DSDL_DISKAUDIO=OFF -DSDL_VULKAN=ON -DSDL_RENDER_VULKAN=OFF \
  -DSDL_GPU=ON -DSDL_RENDER_GPU=ON -DSDL_TESTS=OFF -DSDL_EXAMPLES=OFF -DSDL_STATIC=OFF && make -j$(nproc)
```

The result is `shim-build/libSDL3.so.0.5.0`. `-mcpu=cortex-a35` tunes it for the RK3326's cores, the slowest supported; it still runs on the others.

## 5. The port folder

From the folder that contains `fs2open`, `sdl3-shim` and `shim-build`:

```bash
P=port/fs2open && B=fs2open/build/aarch64-vulkan && L=$B/lib/prebuilt && mkdir -p $P/libs.aarch64 $P/licenses
```

```bash
aarch64-linux-gnu-strip -o $P/fs2open.aarch64 $B/bin/fs2_open_26_3_0_arm64 && aarch64-linux-gnu-strip -o $P/libs.aarch64/libSDL3.so.0 shim-build/libSDL3.so.0.5.0
```

```bash
for f in ffmpeg/lib/libavcodec.so.57 ffmpeg/lib/libavformat.so.57 ffmpeg/lib/libavutil.so.55 ffmpeg/lib/libswresample.so.2 ffmpeg/lib/libswscale.so.4 openal/lib/libopenal.so.1 shaderc/lib/libshaderc_shared.so.1; do cp -L $L/$f $P/libs.aarch64/; done
```

```bash
cp fs2open/handheld/licenses/* $P/licenses/ && cp fs2open/Copying.md $P/licenses/LICENSE.fs2open.txt && cp fs2open/handheld/fs2open.sh port/
```

`cp -L` copies the library files themselves rather than the symlinks in the prebuilt folders. Leave out `libshaderc_shared.so.1` for a GLES-only build. The result:

```
port/
  fs2open.sh                    the launch script
  fs2open/
    fs2open.aarch64
    libs.aarch64/               libSDL3.so.0 (the shim), FFmpeg, OpenAL Soft, libshaderc_shared.so.1
    licenses/                   licenses of the game and of every library in libs.aarch64/
```

The released port also has a gptokeyb2 controls file (`fs2open/controls.ini`) that maps the device's buttons to keys and mouse clicks; it isn't built.

Players copy the `.vp` files of a retail FreeSpace 2 install (`root_fs2.vp`, `sparky_fs2.vp` and the others; GOG and Steam versions work) into `port/fs2open/`. Settings, pilots and logs go in `port/fs2open/conf/`. `fs2_open.log` there is the first place to look when something goes wrong.

## Notes

- **What the port changes in the engine**, and why, is in [README.md](README.md).
- **Default controls for new pilots** come from `code/def_files/data/tables/controlconfigdefaults.tbl`, which is built into the binary. To change them, bind the controls in game, copy the preset the game saves (`conf/data/players/presets/<name>.json`) off the device, run `handheld/preset-to-tbl.py <name>.json` and rebuild.
- **Library versions:** FFmpeg 3.4.13, OpenAL Soft 1.23.1 and shaderc v2026.1 come from fs2open's prebuilt package (`bin-linux_arm64.tar.gz`, release `bin-b561f6e8` of https://github.com/scp-fs2open/scp-prebuilt). If an fs2open update changes the package, update `handheld/licenses/` to match.
