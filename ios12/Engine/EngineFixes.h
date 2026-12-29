#ifndef ENGINE_FIXES_H
#define ENGINE_FIXES_H

#include <stdbool.h>

/// How a video stores its brightness. The numbers are the ones that video files use for it.
enum { AirTVTransferPQ = 16, AirTVTransferHLG = 18 };

/// Changes two things in VLC's engine while the app runs. The engine's own file stays as VideoLAN made it.
/// 1. VLC asks whether the chip can decode HEVC, and skips Apple's decoder if not. It is told yes, because
///    Apple's decoder also works without the chip on iOS 12, and is much faster than VLC's.
/// 2. VLC shows HDR colors as if they were ordinary ones, which looks washed out. They are converted on the graphics chip.
/// Returns how many of the two were found. Safe to call again.
int AirTVFixEngine(void);

/// Whether VLC may use Apple's decoder for HEVC. Set it before a video opens.
void AirTVSetUsesAppleHEVC(bool uses);

/// The transfer of the next video: `AirTVTransferPQ`, `AirTVTransferHLG`, or 0 for ordinary colors.
void AirTVSetTransfer(int transfer);

/// How many times HDR conversion was put in place since `AirTVSetTransfer`.
int AirTVConversions(void);

/// VLC's picture code with the conversion added, or NULL if it is not for a picture that needs it. The caller frees it.
char *AirTVConvertedShader(const char *source, int transfer);

#endif
