// Built twice: as a stand-in for the engine, and as a program that changes it with the app's own code.
#include <VideoToolbox/VideoToolbox.h>

#ifdef LIBRARY
Boolean engineAsks(CMVideoCodecType codec);
Boolean engineAsks(CMVideoCodecType codec) { return VTIsHardwareDecodeSupported(codec); }
#else
#include "EngineFixes.h"
#include <stdio.h>

extern Boolean engineAsks(CMVideoCodecType codec);

int main(void)
{
    // The shader part exists only on iOS, so one change is right here.
    int count = AirTVFixEngine();
    AirTVSetUsesAppleHEVC(false);
    Boolean off = engineAsks(kCMVideoCodecType_HEVC);
    AirTVSetUsesAppleHEVC(true);
    Boolean on = engineAsks(kCMVideoCodecType_HEVC);
    Boolean other = engineAsks(kCMVideoCodecType_H264) == VTIsHardwareDecodeSupported(kCMVideoCodecType_H264);
    printf("changes %d, HEVC off %d, on %d, H.264 as before %d\n", count, off, on, other);
    return !(count == 1 && !off && on && other);
}
#endif
