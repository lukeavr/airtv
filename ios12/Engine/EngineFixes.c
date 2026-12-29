#include "EngineFixes.h"

#include <CoreMedia/CoreMedia.h>
#include <VideoToolbox/VideoToolbox.h>
#include <mach-o/dyld.h>
#include <mach-o/loader.h>
#include <mach-o/nlist.h>
#include <mach/mach.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>

static atomic_bool usesApple = true;
static atomic_int transfer = 0;
static atomic_int conversions = 0;

void AirTVSetUsesAppleHEVC(bool uses) { atomic_store(&usesApple, uses); }

void AirTVSetTransfer(int value)
{
    atomic_store(&transfer, value);
    atomic_store(&conversions, 0);
}

int AirTVConversions(void) { return atomic_load(&conversions); }

static Boolean isDecodeSupported(CMVideoCodecType codec)
{
    if (codec == kCMVideoCodecType_HEVC) return atomic_load(&usesApple);
    return VTIsHardwareDecodeSupported(codec);
}

#if TARGET_OS_IPHONE
#define GLES_SILENCE_DEPRECATION
#include <OpenGLES/ES2/gl.h>

static void shaderSource(GLuint shader, GLsizei count, const GLchar *const *parts, const GLint *lengths)
{
    char *whole = NULL;
    if (count == 1 && parts && parts[0]) {
        whole = lengths && lengths[0] >= 0 ? strndup(parts[0], (size_t)lengths[0]) : strdup(parts[0]);
    }
    char *changed = whole ? AirTVConvertedShader(whole, atomic_load(&transfer)) : NULL;
    free(whole);
    if (!changed) return glShaderSource(shader, count, parts, lengths);
    const GLchar *only = changed;
    glShaderSource(shader, 1, &only, NULL);
    free(changed);
    atomic_fetch_add(&conversions, 1);
}
#endif

/// Points one image's own table entry for a system function at ours. Nothing outside that image changes.
static bool redirect(const struct mach_header_64 *image, intptr_t slide, const char *name, void *ours)
{
    const struct segment_command_64 *linkedit = NULL;
    const struct symtab_command *symtab = NULL;
    const struct dysymtab_command *dysymtab = NULL;
    const struct load_command *command = (const void *)(image + 1);
    for (uint32_t i = 0; i < image->ncmds; i++, command = (const void *)((const char *)command + command->cmdsize)) {
        if (command->cmd == LC_SEGMENT_64 && !strcmp(((const struct segment_command_64 *)command)->segname, SEG_LINKEDIT)) linkedit = (const void *)command;
        if (command->cmd == LC_SYMTAB) symtab = (const void *)command;
        if (command->cmd == LC_DYSYMTAB) dysymtab = (const void *)command;
    }
    if (!linkedit || !symtab || !dysymtab) return false;
    const char *base = (const char *)(slide + (intptr_t)linkedit->vmaddr - (intptr_t)linkedit->fileoff);
    const struct nlist_64 *symbols = (const void *)(base + symtab->symoff);
    const char *names = base + symtab->stroff;
    const uint32_t *indirect = (const void *)(base + dysymtab->indirectsymoff);

    bool found = false;
    command = (const void *)(image + 1);
    for (uint32_t i = 0; i < image->ncmds; i++, command = (const void *)((const char *)command + command->cmdsize)) {
        if (command->cmd != LC_SEGMENT_64) continue;
        const struct segment_command_64 *segment = (const void *)command;
        const struct section_64 *section = (const void *)(segment + 1);
        for (uint32_t j = 0; j < segment->nsects; j++, section++) {
            uint32_t type = section->flags & SECTION_TYPE;
            if (type != S_LAZY_SYMBOL_POINTERS && type != S_NON_LAZY_SYMBOL_POINTERS) continue;
            void **entries = (void **)(slide + (intptr_t)section->addr);
            for (uint64_t k = 0; k < section->size / sizeof(void *); k++) {
                uint32_t symbol = indirect[section->reserved1 + k];
                if (symbol & (INDIRECT_SYMBOL_LOCAL | INDIRECT_SYMBOL_ABS)) continue;
                const char *text = names + symbols[symbol].n_un.n_strx;
                if (text[0] != '_' || strcmp(text + 1, name)) continue;
                if (vm_protect(mach_task_self(), (vm_address_t)&entries[k], sizeof(void *), false, VM_PROT_READ | VM_PROT_WRITE | VM_PROT_COPY) != KERN_SUCCESS) continue;
                entries[k] = ours;
                found = true;
            }
        }
    }
    return found;
}

int AirTVFixEngine(void)
{
    static const char ending[] = "/MobileVLCKit";
    for (uint32_t i = 0; i < _dyld_image_count(); i++) {
        const char *path = _dyld_get_image_name(i);
        size_t length = path ? strlen(path) : 0;
        if (length < sizeof(ending) - 1 || strcmp(path + length - (sizeof(ending) - 1), ending)) continue;
        const struct mach_header_64 *image = (const void *)_dyld_get_image_header(i);
        intptr_t slide = _dyld_get_image_vmaddr_slide(i);
        int count = redirect(image, slide, "VTIsHardwareDecodeSupported", (void *)isDecodeSupported);
#if TARGET_OS_IPHONE
        count += redirect(image, slide, "glShaderSource", (void *)shaderSource);
#endif
        return count;
    }
    return 0;
}
