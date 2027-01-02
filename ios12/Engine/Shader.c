#include "EngineFixes.h"

#include <stdlib.h>
#include <string.h>

// 1.0 is ordinary white, taken as 203 nits, the level HDR videos are made around.
// Everything up to 0.3 stays exactly as it is. Above that, brightness bends so that 1000 nits lands on the screen's white.
static const char *const shared =
    "vec3 airtv_screen(vec3 l) {\n"
    " float s = max(max(l.r, l.g), max(l.b, 0.000001));\n"
    " const float j = 0.3; const float p = 4.926;\n"
    " const float a = -j * j * (p - 1.0) / (j * j - 2.0 * j + p);\n"
    " const float b = (j * j - 2.0 * j * p + p) / (p - 1.0);\n"
    " float t = s <= j ? s : (b * b + 2.0 * b * j + j * j) / (b - a) * (s + a) / (s + b);\n"
    " l *= min(t, 1.0) / s;\n"
    " vec3 o = vec3(dot(l, vec3(1.6605, -0.5876, -0.0728)), dot(l, vec3(-0.1246, 1.1329, -0.0083)), dot(l, vec3(-0.0182, -0.1006, 1.1187)));\n"
    " return pow(clamp(o, 0.0, 1.0), vec3(1.0 / 2.2));\n"
    "}\n";

static const char *const pq =
    "vec3 airtv_light(vec3 c) {\n"
    " vec3 e = pow(clamp(c, 0.0, 1.0), vec3(1.0 / 78.84375));\n"
    " return pow(max(e - 0.8359375, 0.0) / (18.8515625 - 18.6875 * e), vec3(1.0 / 0.1593017578125)) * 49.261;\n"
    "}\n";

static const char *const hlg =
    "vec3 airtv_light(vec3 c) {\n"
    " c = clamp(c, 0.0, 1.0);\n"
    " vec3 e = mix(c * c / 3.0, (exp((c - 0.55991073) / 0.17883277) + 0.28466892) / 12.0, step(0.5, c));\n"
    " float y = max(dot(e, vec3(0.2627, 0.6780, 0.0593)), 0.000001);\n"
    " return e * pow(y, 0.2) * 4.926;\n"
    "}\n";

static const char *const begin = "void main(void) {";
static const char *const end = " gl_FragColor = result * FillColor;";

/// Leaves out VLC's own conversion, a line such as " result = _color_map(result);", so that colors are not converted twice.
static void copyWithoutConversion(char *to, const char *from, const char *last)
{
    static const char start[] = " result = ", finish[] = "(result);\n";
    while (from < last) {
        const char *line = memchr(from, '\n', (size_t)(last - from));
        size_t length = line ? (size_t)(line + 1 - from) : (size_t)(last - from);
        bool isOld = length > sizeof(start) + sizeof(finish) - 2 && !strncmp(from, start, sizeof(start) - 1)
            && !strncmp(from + length - (sizeof(finish) - 1), finish, sizeof(finish) - 1);
        if (!isOld) strncat(to, from, length);
        from += length;
    }
}

char *AirTVConvertedShader(const char *source, int transfer)
{
    if (transfer != AirTVTransferPQ && transfer != AirTVTransferHLG) return NULL;
    // Subtitles are drawn by the same code, but without the step from video colors.
    if (!strstr(source, "Coefficients")) return NULL;
    const char *main = strstr(source, begin);
    const char *last = main ? strstr(main, end) : NULL;
    if (!last) return NULL;

    const char *const light = transfer == AirTVTransferPQ ? pq : hlg;
    static const char *const change = " result = vec4(airtv_screen(airtv_light(result.rgb)), 1.0);\n";
    char *code = malloc(strlen(source) + strlen(shared) + strlen(light) + strlen(change) + 1);
    if (!code) return NULL;
    size_t at = (size_t)(main - source);
    memcpy(code, source, at);
    code[at] = 0;
    strcat(strcat(code, light), shared);
    copyWithoutConversion(code, main, last);
    strcat(strcat(code, change), last);
    return code;
}
