Licenses of the libraries in libs.aarch64/
==========================================

The game itself is covered by LICENSE.fs2open.txt (the fs2open repository's Copying.md).

libSDL3.so.0
    SDL3-on-SDL2 compatibility shim (github.com/bmdhacks/SDL, branch sdl2-backend),
    with the port's patch from handheld/sdl3-shim/ in the fs2open handheld-port branch.
    zlib license: LICENSE.SDL3.txt

libavcodec.so.57, libavformat.so.57, libavutil.so.55, libswresample.so.2, libswscale.so.4
    FFmpeg 3.4.13, built without GPL or non-free parts, unmodified.
    GNU LGPL 2.1 or later: LICENSE.FFmpeg.md, LICENSE.FFmpeg-LGPLv2.1.txt
    Source: https://ffmpeg.org/releases/ffmpeg-3.4.13.tar.xz (tag n3.4.13 at https://git.ffmpeg.org/ffmpeg.git)

libopenal.so.1
    OpenAL Soft 1.23.1, unmodified.
    GNU LGPL 2 or later: LICENSE.OpenAL-Soft.txt; some parts BSD 3-Clause: LICENSE.OpenAL-Soft-BSD-3Clause.txt
    Source: https://github.com/kcat/openal-soft (tag 1.23.1)

libshaderc_shared.so.1
    shaderc v2026.1, unmodified, with the components it is built from:
      shaderc        Apache 2.0                 LICENSE.shaderc.txt
      glslang        BSD 3-Clause and others    LICENSE.glslang.txt         (commit f0bd0257c308)
      SPIRV-Tools    Apache 2.0                 LICENSE.SPIRV-Tools.txt     (commit fbe4f3ad913c)
      SPIRV-Headers  MIT-style                  LICENSE.SPIRV-Headers.txt   (commit 04f10f650d51)
    Source: https://github.com/google/shaderc (tag v2026.1; component commits from its DEPS file)

You may replace any of these libraries with your own build of the same library and version.
