#!/bin/bash

XDG_DATA_HOME=${XDG_DATA_HOME:-$HOME/.local/share}

if [ -d "/opt/system/Tools/PortMaster/" ]; then
  controlfolder="/opt/system/Tools/PortMaster"
elif [ -d "/opt/tools/PortMaster/" ]; then
  controlfolder="/opt/tools/PortMaster"
elif [ -d "$XDG_DATA_HOME/PortMaster/" ]; then
  controlfolder="$XDG_DATA_HOME/PortMaster"
else
  controlfolder="/roms/ports/PortMaster"
fi

source $controlfolder/control.txt
[ -f "${controlfolder}/mod_${CFW_NAME}.txt" ] && source "${controlfolder}/mod_${CFW_NAME}.txt"

get_controls

GAMEDIR=/$directory/ports/fs2open
CONFDIR="$GAMEDIR/conf/"

> "$GAMEDIR/log.txt" && exec > >(tee "$GAMEDIR/log.txt") 2>&1

cd $GAMEDIR

export LD_LIBRARY_PATH="$GAMEDIR/libs.${DEVICE_ARCH}:$LD_LIBRARY_PATH"
export SDL_GAMECONTROLLERCONFIG="$sdl_controllerconfig"
export FSO_PREFERENCES_PATH="$GAMEDIR/conf/"
# The bundled SDL3 is a shim over the firmware's SDL2 and has only its "sdl2" video driver. SDL3 also
# reads SDL2's SDL_VIDEODRIVER (e.g. "wayland" on ROCKNIX), which stays as it is for the SDL2 below.
export SDL_VIDEO_DRIVER=sdl2
# The game draws its own cursor (-software_cursor): keep the firmware's SDL2 cursor hidden, or a
# compositor (sway on ROCKNIX) shows it whenever mouse events arrive, e.g. clicks from gptokeyb2
export SDL3SHIM_HIDE_CURSOR=1

mkdir -p "$GAMEDIR/conf"

# --- Settings -------------------------------------------------------------------------------------
# FS2_VULKAN       auto (default): the system's Vulkan driver, else malisx2, else GLES
#                  system / malisx2: only that driver, else GLES;  off: always GLES
# SDL3SHIM_VULKAN  how the SDL shim gets Vulkan windows: unset (default) tries SDL2's own Vulkan first,
#                  then presents straight to the display; "sdl2" or "display" forces one
# FS2_VK_DEBUG     1: the Vulkan loader logs which drivers it finds and loads
FS2_VULKAN=${FS2_VULKAN:-auto}

# --- Renderer selection ---------------------------------------------------------------------------
# A Vulkan driver is only used once vkprobe has shown it working here, with the setup the game would
# get: a driver file on the system proves nothing (e.g. dArkOS ships the Mali blob's Vulkan also with
# kernels it doesn't run on). Should Vulkan still fail to start, the game is run again with GLES.
RENDERER_ARGS=""
RENDERER_NAME="GLES"

# Whether the system has a library: in a folder already on LD_LIBRARY_PATH (firmwares add their own,
# e.g. /opt/muos/extra/lib or /usr/lib/compat), in the usual folders, or in the linker's cache.
# The port's own folders don't count.
have_lib() {
  local dir IFS=:
  for dir in $LD_LIBRARY_PATH /usr/lib /usr/lib64 /lib /lib64 /usr/lib/aarch64-linux-gnu /lib/aarch64-linux-gnu; do
    case "$dir" in ""|"$GAMEDIR"|"$GAMEDIR"/*) continue ;; esac
    [ -e "$dir/$1" ] && return 0
  done
  command -v ldconfig >/dev/null 2>&1 && ldconfig -p 2>/dev/null | grep -qE "^[[:space:]]+$1 " && return 0
  return 1
}

# The environment for each Vulkan driver. Each succeeds only if the driver can be tried at all.
setup_system_vulkan() {
  have_lib libvulkan.so.1 || { echo "fs2open: system Vulkan: no Vulkan loader on the system"; return 1; }
  # Mesa's device_select layer isn't needed next to a vendor driver. Other implicit layers stay:
  # on ROCKNIX, Wayland swapchains come from Arm's vulkan-wsi-layer
  export VK_LOADER_LAYERS_DISABLE='VK_LAYER_MESA_device_select'
}

# malisx2 drives the GPU through Arm's kbase kernel driver (/dev/mali0), not panfrost/panthor
setup_malisx2() {
  [ -f "$GAMEDIR/malisx2/malisx2_icd.json" ] || { echo "fs2open: malisx2: not in the port folder"; return 1; }
  [ -e /dev/mali0 ] || { echo "fs2open: malisx2: no /dev/mali0 (kernel doesn't run kbase)"; return 1; }
  # The bundled Vulkan loader: its own folder (kept off the library path unless malisx2 is used), or
  # among the port's other libraries. The firmware may have none, or one too old for the variables below.
  local loader_dir
  if [ -f "$GAMEDIR/libs.aarch64.vulkan-loader/libvulkan.so.1" ]; then
    loader_dir="$GAMEDIR/libs.aarch64.vulkan-loader"
  elif [ -f "$GAMEDIR/libs.${DEVICE_ARCH}/libvulkan.so.1" ]; then
    loader_dir="$GAMEDIR/libs.${DEVICE_ARCH}"
  else
    echo "fs2open: malisx2: the bundled Vulkan loader is in neither libs.aarch64.vulkan-loader nor libs.${DEVICE_ARCH}"
    return 1
  fi
  # Only malisx2, for this process: the loader ignores the system's drivers and implicit layers
  export VK_DRIVER_FILES="$GAMEDIR/malisx2/malisx2_icd.json"
  export VK_ICD_FILENAMES="$VK_DRIVER_FILES"
  unset VK_ADD_DRIVER_FILES
  export VK_LOADER_LAYERS_DISABLE='~implicit~'
  # malisx2 links libdrm and libgbm. Framebuffer-only firmwares (knulli, muOS on the H700) have neither,
  # others keep GBM inside the Mali blob (AmberELEC): the bundled ones stand in only where the
  # system has no such file, and the libgbm stand-in forwards to the system's GBM when it finds one.
  # (have_lib runs before the loader folder goes on the path, so the bundled loader can't count.)
  local drm_missing=0 gbm_missing=0
  have_lib libdrm.so.2 || drm_missing=1
  have_lib libgbm.so.1 || gbm_missing=1
  export LD_LIBRARY_PATH="$loader_dir:$LD_LIBRARY_PATH"
  [ $drm_missing = 1 ] && export LD_LIBRARY_PATH="$GAMEDIR/malisx2/libs/drm:$LD_LIBRARY_PATH"
  [ $gbm_missing = 1 ] && export LD_LIBRARY_PATH="$GAMEDIR/malisx2/libs/gbm:$LD_LIBRARY_PATH"
  return 0
}

# Runs vkprobe in the environment set up so far. Without a compositor the SDL shim presents straight to
# the display (VK_KHR_display), so the GPU must have one; under Wayland or X11 that's the compositor's job.
probe_vulkan() {
  local probe="$GAMEDIR/vkprobe.aarch64" args="" out
  [ -x "$probe" ] || { echo "fs2open: $1: vkprobe.aarch64 is missing, can't check it"; return 1; }
  [ -z "$WAYLAND_DISPLAY$DISPLAY" ] && args="--display"
  if command -v timeout >/dev/null 2>&1; then
    out=$(timeout 20 "$probe" $args 2>/dev/null)
  else
    out=$("$probe" $args 2>/dev/null)
  fi
  local rc=$?
  echo "fs2open: $1: ${out:-vkprobe failed without an answer (exit $rc)}"
  return $rc
}

# Probes a driver in a subshell, so a failed candidate leaves nothing behind; applies it if it works
try_vulkan() {
  local name="$1" setup="$2"
  ( $setup && probe_vulkan "$name" ) || return 1
  $setup >/dev/null
  RENDERER_ARGS="-vulkan"
  RENDERER_NAME="Vulkan ($name)"
  return 0
}

case "$FS2_VULKAN" in
  system)  try_vulkan "system Vulkan" setup_system_vulkan ;;
  malisx2) try_vulkan "malisx2" setup_malisx2 ;;
  off) ;;
  *)       try_vulkan "system Vulkan" setup_system_vulkan || try_vulkan "malisx2" setup_malisx2 ;;
esac
echo "fs2open: renderer $RENDERER_NAME"

# --- Diagnostics ----------------------------------------------------------------------------------
if grep -q SDL3SHIM_VULKAN "$GAMEDIR/libs.${DEVICE_ARCH}/libSDL3.so.0" 2>/dev/null; then
  echo "fs2open: SDL3 is the SDL2 shim with Vulkan support"
else
  echo "fs2open: WARNING: libs.${DEVICE_ARCH}/libSDL3.so.0 is not the patched SDL2 shim"
fi
[ "$FS2_VK_DEBUG" = "1" ] && export VK_LOADER_DEBUG=error,warn,info,driver
echo "fs2open: LD_LIBRARY_PATH=$LD_LIBRARY_PATH"

# --- Run ------------------------------------------------------------------------------------------
GAME_LOG="$GAMEDIR/conf/data/fs2_open.log"
GAME_ARGS="-software_cursor -shadow_quality 0"

$GPTOKEYB2 "fs2open" -c "controls.ini" &

pm_platform_helper "$GAMEDIR/fs2open.aarch64"

rm -f "$GAME_LOG"
./fs2open.aarch64 $GAME_ARGS $RENDERER_ARGS
GAME_EXIT=$?
echo "fs2open: game exited with code $GAME_EXIT"

# The game logs "Initializing path renderer" once its graphics backend is up. If it stopped before
# that with Vulkan, Vulkan failed to start: run it again with GLES. (Not after a crash in play.)
if [ -n "$RENDERER_ARGS" ] && [ $GAME_EXIT -ne 0 ] && ! grep -q "Initializing path renderer" "$GAME_LOG" 2>/dev/null; then
  echo "fs2open: Vulkan failed to start, running the game again with GLES"
  cp "$GAME_LOG" "$GAMEDIR/conf/data/fs2_open_vulkan_failed.log" 2>/dev/null
  ./fs2open.aarch64 $GAME_ARGS
  echo "fs2open: game exited with code $?"
fi

pm_finish
