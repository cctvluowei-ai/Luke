#include <stdint.h>

typedef struct LPPlayer LPPlayer;

typedef struct {
    int type;
    int reason;
    int error;
    uint64_t reply;
} LPEvent;

LPPlayer *lp_create(const char *library);
const char *lp_error(void);
int lp_prepare_video(LPPlayer *player, void (*update)(void *), void *context);
void lp_render(LPPlayer *player, int framebuffer, int width, int height);
void lp_destroy_video(LPPlayer *player);
void lp_destroy(LPPlayer *player);
int lp_command(LPPlayer *player, uint64_t reply, const char *a, const char *b, const char *c);
LPEvent lp_event(LPPlayer *player);
int lp_flag(LPPlayer *player, const char *key, int default_value);
double lp_number(LPPlayer *player, const char *key, double default_value);
char *lp_string(LPPlayer *player, const char *key);
