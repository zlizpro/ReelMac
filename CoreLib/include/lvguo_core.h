#ifndef LVGUO_CORE_H
#define LVGUO_CORE_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

uint32_t lvguo_core_abi_version(void);
const char *lvguo_core_version(void);
char *lvguo_init(const char *config_json_ptr);
char *lvguo_call(const char *action_ptr, const char *params_json_ptr);
void lvguo_free(char *ptr);
void lvguo_shutdown(void);

#ifdef __cplusplus
}
#endif

#endif
