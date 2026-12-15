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
# panfrost (Mesa) offers only GLES 3.1 on these Mali GPUs; the game needs GLES 3.2 and GLSL ES 320.
# Only Mesa drivers read these, the Mali blob ignores them.
export MESA_GLES_VERSION_OVERRIDE=3.2
export MESA_GLSL_VERSION_OVERRIDE=320

mkdir -p "$GAMEDIR/conf"

# --- Settings -------------------------------------------------------------------------------------
# The game runs with GLES. To use Vulkan instead, on firmwares with a working Vulkan driver (e.g. the
# Mali blob on dArkOS and ROCKNIX, or panvk), add -vulkan to GAME_ARGS:
#   GAME_ARGS="-software_cursor -shadow_quality 0 -vulkan"
# If the game then fails to start, it is run again with GLES.
GAME_ARGS="-software_cursor -shadow_quality 0"
# RENDER_RES       the resolution the game renders at, whatever the screen's resolution. The frame is
#                  scaled to the screen keeping its 4:3 shape, with black bars on other screens.
#                  Empty: the game's own Resolution setting is used (Options, advanced graphics settings);
#                  it starts at the screen's resolution, but keeps whatever it was last set to.
RENDER_RES="640x480"
# SDL3SHIM_VULKAN  how the SDL shim gets Vulkan windows: unset (default) tries SDL2's own Vulkan first,
#                  then presents straight to the display; "sdl2" or "display" forces one
# FS2_VK_DEBUG     1: the Vulkan loader logs which drivers it finds and loads

# Mesa's device_select layer isn't needed next to a vendor driver. Other implicit layers stay:
# on ROCKNIX, Wayland swapchains come from Arm's vulkan-wsi-layer
export VK_LOADER_LAYERS_DISABLE='VK_LAYER_MESA_device_select'
[ "$FS2_VK_DEBUG" = "1" ] && export VK_LOADER_DEBUG=error,warn,info,driver

[ -n "$RENDER_RES" ] && GAME_ARGS="$GAME_ARGS -render_res $RENDER_RES"

# --- Diagnostics ----------------------------------------------------------------------------------
echo "fs2open: render resolution ${RENDER_RES:-from the in-game setting}"
case " $GAME_ARGS " in *" -vulkan "*) echo "fs2open: renderer Vulkan" ;; *) echo "fs2open: renderer GLES" ;; esac
if grep -q SDL3SHIM_VULKAN "$GAMEDIR/libs.${DEVICE_ARCH}/libSDL3.so.0" 2>/dev/null; then
  echo "fs2open: SDL3 is the SDL2 shim with Vulkan support"
else
  echo "fs2open: WARNING: libs.${DEVICE_ARCH}/libSDL3.so.0 is not the patched SDL2 shim"
fi
echo "fs2open: LD_LIBRARY_PATH=$LD_LIBRARY_PATH"

# --- Run ------------------------------------------------------------------------------------------
GAME_LOG="$GAMEDIR/conf/data/fs2_open.log"

$GPTOKEYB2 "fs2open" -c "controls.ini" &

pm_platform_helper "$GAMEDIR/fs2open.aarch64"

rm -f "$GAME_LOG"
./fs2open.aarch64 $GAME_ARGS
GAME_EXIT=$?
echo "fs2open: game exited with code $GAME_EXIT"

# The game can't fall back to GLES by itself. It logs "Initializing path renderer" once its graphics
# backend is up; if a Vulkan run stopped before that, run it again without -vulkan.
case " $GAME_ARGS " in *" -vulkan "*)
  if [ $GAME_EXIT -ne 0 ] && ! grep -q "Initializing path renderer" "$GAME_LOG" 2>/dev/null; then
    echo "fs2open: Vulkan failed to start, running the game again with GLES"
    cp "$GAME_LOG" "$GAMEDIR/conf/data/fs2_open_vulkan_failed.log" 2>/dev/null
    ./fs2open.aarch64 $(echo " $GAME_ARGS " | sed 's/ -vulkan / /')
    echo "fs2open: game exited with code $?"
  fi ;;
esac

pm_finish
