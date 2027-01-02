#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <string.h>

bool kn_gui_preview_start(void) { return false; }
bool kn_gui_preview_inventory_changed(void) { return false; }
void kn_gui_preview_stop(void) {}
int32_t kn_gui_preview_poll(uint8_t *out_bgra, size_t cap,
                            uint64_t *seq_io, size_t seq_len,
                            uint32_t *meta_out, size_t meta_len) {
    (void)out_bgra; (void)cap; (void)seq_io; (void)seq_len;
    if (meta_out && meta_len >= 7) memset(meta_out, 0, sizeof(uint32_t) * 7);
    return 0;
}
bool kn_gui_preview_set_res(int32_t idx) { (void)idx; return false; }
int32_t kn_gui_pick_file(const uint8_t *kind, size_t kn, uint8_t *out, size_t cap) {
    (void)kind; (void)kn; (void)out; (void)cap;
    return -1;
}
bool kn_gui_preview_image_size(const uint8_t *path, size_t n, uint32_t *wh_out, size_t wh_len) {
    (void)path; (void)n;
    if (wh_out && wh_len >= 2) { wh_out[0] = 0; wh_out[1] = 0; }
    return false;
}
int32_t kn_gui_update_version(uint8_t *out, size_t cap) { (void)out; (void)cap; return 0; }
bool kn_gui_update_start(bool install) { (void)install; return false; }
int32_t kn_gui_update_poll(uint8_t *out, size_t cap) { (void)out; (void)cap; return -1; }
bool kn_gui_update_open_url(const uint8_t *url, size_t n) { (void)url; (void)n; return false; }
bool kn_gui_update_relaunch(const uint8_t *config, size_t n) { (void)config; (void)n; return false; }
