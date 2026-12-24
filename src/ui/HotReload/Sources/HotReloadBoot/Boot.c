#include "Boot.h"

extern void hotreload_start(void);

__attribute__((constructor)) static void boot(void) {
    hotreload_start();
}
