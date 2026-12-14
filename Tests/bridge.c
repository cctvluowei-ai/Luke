#include <assert.h>
#include <string.h>
#include "../Sources/Playback.c"

static int mock_command(MPVHandle *h, uint64_t tag, const char **args) {
    assert(!h && tag == 42);
    assert(!strcmp(args[0], "frame-step") && !args[1]);
    return 0;
}
static int unavailable(MPVHandle *h, const char *key, int format, void *data) {
    (void)h; (void)key; (void)format; (void)data;
    return -1;
}
int main(void) {
    assert(!lp_create("/nonexistent/luma-test/missing.dylib"));
    assert(strlen(lp_error()) > 0);
    LPPlayer player = {.command = mock_command, .property = unavailable};
    assert(lp_command(&player, 42, "frame-step", NULL, NULL) == 0);
    assert(lp_number(&player, "duration", -1) == -1);
    assert(lp_flag(&player, "pause", 1) == 1);
    assert(!lp_string(&player, "media-title"));
    return 0;
}
