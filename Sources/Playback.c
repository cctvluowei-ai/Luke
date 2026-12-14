#include "Playback.h"

#include <dlfcn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

typedef struct MPVHandle MPVHandle;
typedef struct MPVRender MPVRender;

// Local declarations for the subset of libmpv API v2 used by the player.
enum { MPV_STRING = 1, MPV_FLAG = 3, MPV_DOUBLE = 5 };
enum {
    RENDER_END, RENDER_API, RENDER_GL_INIT, RENDER_GL_FBO, RENDER_FLIP_Y,
    RENDER_WITHOUT_WAITING = 12
};

typedef struct { int type; void *data; } RenderParameter;
typedef struct { void *(*resolve)(void *, const char *); void *context; } GLFunctions;
typedef struct { int id, width, height, format; } Framebuffer;
typedef struct { int type, error; uint64_t reply; void *data; } MPVEvent;
typedef struct { int reason, error; } EndFile;

struct LPPlayer {
    void *library;
    void *opengl;
    MPVHandle *handle;
    MPVRender *render;
    unsigned long (*version)(void);
    MPVHandle *(*create)(void);
    int (*initialize)(MPVHandle *);
    void (*terminate)(MPVHandle *);
    int (*option)(MPVHandle *, const char *, const char *);
    int (*command)(MPVHandle *, uint64_t, const char **);
    const MPVEvent *(*wait)(MPVHandle *, double);
    int (*property)(MPVHandle *, const char *, int, void *);
    void (*release)(void *);
    int (*prepare)(MPVRender **, MPVHandle *, RenderParameter *);
    int (*draw)(MPVRender *, RenderParameter *);
    void (*update)(MPVRender *, void (*)(void *), void *);
    void (*free_render)(MPVRender *);
};

static char error_message[512];
const char *lp_error(void) { return error_message; }

LPPlayer *lp_create(const char *library) {
    LPPlayer *player = calloc(1, sizeof(*player));
    if (!player) return NULL;
    player->library = dlopen(library, RTLD_NOW | RTLD_LOCAL | RTLD_FIRST);
    if (!player->library) {
        snprintf(error_message, sizeof(error_message), "%s", dlerror());
        free(player);
        return NULL;
    }
#define LOAD(field, name) do { \
    player->field = (__typeof__(player->field))dlsym(player->library, name); \
    if (!player->field) { snprintf(error_message, sizeof(error_message), "Missing %s", name); goto failure; } \
} while (0)
    LOAD(version, "mpv_client_api_version");
    LOAD(create, "mpv_create");
    LOAD(initialize, "mpv_initialize");
    LOAD(terminate, "mpv_terminate_destroy");
    LOAD(option, "mpv_set_option_string");
    LOAD(command, "mpv_command_async");
    LOAD(wait, "mpv_wait_event");
    LOAD(property, "mpv_get_property");
    LOAD(release, "mpv_free");
    LOAD(prepare, "mpv_render_context_create");
    LOAD(draw, "mpv_render_context_render");
    LOAD(update, "mpv_render_context_set_update_callback");
    LOAD(free_render, "mpv_render_context_free");
#undef LOAD
    if ((player->version() >> 16) != 2) {
        snprintf(error_message, sizeof(error_message), "Unsupported libmpv client API");
        goto failure;
    }
    player->handle = player->create();
    if (!player->handle) goto initialization_failed;
    const char *options[][2] = {
        {"config", "no"},
        {"idle", "yes"},
        {"vo", "libmpv"},
        {"hwdec", "videotoolbox-copy"},
        {"save-position-on-quit", "no"},
        {"resume-playback", "no"},
        {"watch-later-options", ""},
        {"load-scripts", "no"},
        {"osc", "no"},
        {"input-default-bindings", "no"},
        {"keep-open", "yes"},
        {"target-prim", "bt.709"},
        {"target-trc", "srgb"},
        {"target-peak", "100"},
        {"sub-auto", "fuzzy"},
        {"autoload-files", "no"},
        {"ytdl", "no"}
    };
    for (size_t index = 0; index < sizeof(options) / sizeof(options[0]); ++index) {
        int result = player->option(player->handle, options[index][0], options[index][1]);
        if (result < 0 && index < 8) {
            snprintf(error_message, sizeof(error_message), "Option %s failed (%d)", options[index][0], result);
            goto failure;
        }
    }
    if (player->initialize(player->handle) >= 0) return player;

initialization_failed:
    snprintf(error_message, sizeof(error_message), "Could not initialize libmpv");
failure:
    if (player->handle) player->terminate(player->handle);
    dlclose(player->library);
    free(player);
    return NULL;
}

static void *gl_symbol(void *context, const char *name) {
    return dlsym(context, name);
}

int lp_prepare_video(LPPlayer *player, void (*update)(void *), void *context) {
    player->opengl = dlopen("/System/Library/Frameworks/OpenGL.framework/OpenGL", RTLD_LAZY | RTLD_LOCAL);
    if (!player->opengl) return -1;
    GLFunctions functions = {gl_symbol, player->opengl};
    RenderParameter arguments[] = {
        {RENDER_API, "opengl"},
        {RENDER_GL_INIT, &functions},
        {RENDER_END, NULL},
    };
    int result = player->prepare(&player->render, player->handle, arguments);
    if (result >= 0) {
        player->update(player->render, update, context);
    } else {
        dlclose(player->opengl);
        player->opengl = NULL;
    }
    return result;
}

void lp_render(LPPlayer *player, int framebuffer, int width, int height) {
    if (!player->render || width < 1 || height < 1) return;
    Framebuffer target = {framebuffer, width, height, 0};
    int flip = 1;
    int block = 0;
    RenderParameter parameters[] = {
        {RENDER_GL_FBO, &target},
        {RENDER_FLIP_Y, &flip},
        {RENDER_WITHOUT_WAITING, &block},
        {RENDER_END, NULL},
    };
    player->draw(player->render, parameters);
}

void lp_destroy_video(LPPlayer *player) {
    if (!player->render) return;
    player->update(player->render, NULL, NULL);
    player->free_render(player->render);
    player->render = NULL;
    dlclose(player->opengl);
    player->opengl = NULL;
}

void lp_destroy(LPPlayer *player) {
    if (!player) return;
    player->terminate(player->handle);
    dlclose(player->library);
    free(player);
}

int lp_command(LPPlayer *player, uint64_t reply, const char *a, const char *b, const char *c) {
    const char *parameters[] = {a, b, c, NULL};
    return player->command(player->handle, reply, parameters);
}

LPEvent lp_event(LPPlayer *player) {
    const MPVEvent *source = player->wait(player->handle, 0);
    LPEvent event = {source->type, 0, source->error, source->reply};
    if (source->type == 7 && source->data) {
        const EndFile *end = source->data;
        event.reason = end->reason;
        event.error = end->error;
    }
    return event;
}

double lp_number(LPPlayer *player, const char *key, double default_value) {
    double value = default_value;
    return player->property(player->handle, key, MPV_DOUBLE, &value) >= 0 ? value : default_value;
}

int lp_flag(LPPlayer *player, const char *key, int default_value) {
    int value = default_value;
    return player->property(player->handle, key, MPV_FLAG, &value) >= 0 ? value : default_value;
}

char *lp_string(LPPlayer *player, const char *key) {
    char *value = NULL;
    if (player->property(player->handle, key, MPV_STRING, &value) < 0) return NULL;
    char *copy = value ? strdup(value) : NULL;
    player->release(value);
    return copy;
}
