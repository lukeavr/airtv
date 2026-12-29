#include "EngineFixes.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

/// The pieces of VLC's picture code that the app looks for.
#define MAIN "void main(void) {\n vec4 result = color0;\n gl_FragColor = result * FillColor;\n}"

int main(void)
{
    const char *picture = "uniform vec4 Coefficients[4];\n" MAIN;
    char *converted = AirTVConvertedShader(picture, AirTVTransferPQ);
    int good = converted && strstr(converted, "result = vec4(airtv_screen(") && strstr(converted, "gl_FragColor = result * FillColor;\n}")
        && strstr(converted, "vec3 airtv_light(") < strstr(converted, "void main(void)");
    free(converted);
    converted = AirTVConvertedShader(picture, AirTVTransferHLG);
    good = good && converted;
    free(converted);
    // Ordinary video, and subtitles, stay as they are.
    good = good && !AirTVConvertedShader(picture, 0) && !AirTVConvertedShader(picture, 1) && !AirTVConvertedShader(MAIN, AirTVTransferPQ);
    puts(good ? "PASSED" : "FAILED");
    return !good;
}
