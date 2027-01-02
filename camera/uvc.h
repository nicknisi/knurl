#ifndef KNURL_UVC_H
#define KNURL_UVC_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

typedef enum {
    KN_UVC_AUTO_EXPOSURE = 0,
    KN_UVC_EXPOSURE,
    KN_UVC_AUTO_FOCUS,
    KN_UVC_FOCUS,
    KN_UVC_ZOOM,
    KN_UVC_BRIGHTNESS,
    KN_UVC_CONTRAST,
    KN_UVC_HUE,
    KN_UVC_SATURATION,
    KN_UVC_SHARPNESS,
    KN_UVC_POWER_LINE,
    KN_UVC_AUTO_WHITE_BALANCE,
    KN_UVC_WHITE_BALANCE,
    KN_UVC_CONTROL_COUNT
} KnUvcControl;

typedef struct {
    bool supported;
    bool is_signed;
    bool is_bool;
    int32_t min;
    int32_t max;
    int32_t step;
    int32_t def;
    int32_t cur;
} KnUvcRange;

typedef struct {
    uint8_t unit_id;
    uint8_t guid[16];
    uint8_t num_controls;
    uint32_t bm_controls;
} KnUvcXuInfo;

typedef struct {
    uint8_t vc_interface;
    uint8_t ct_id;
    uint32_t ct_controls;
    uint8_t pu_id;
    uint32_t pu_controls;
    uint8_t xu_count;
    KnUvcXuInfo xus[8];
} KnUvcTopology;

typedef struct KnUvcDevice KnUvcDevice;

bool kn_uvc_parse_config_descriptor(const uint8_t *desc, size_t len, KnUvcTopology *out);
bool kn_uvc_location_from_unique_id(const char *unique_id, uint32_t *location_out);
int32_t kn_uvc_clamp_value(int32_t value, const KnUvcRange *range);

KnUvcDevice *kn_uvc_open(uint32_t location_id);
void kn_uvc_close(KnUvcDevice *dev);

const KnUvcTopology *kn_uvc_topology(const KnUvcDevice *dev);
bool kn_uvc_query(KnUvcDevice *dev, KnUvcControl ctrl, KnUvcRange *out);
bool kn_uvc_set(KnUvcDevice *dev, KnUvcControl ctrl, int32_t value);
void kn_uvc_apply_json(KnUvcDevice *dev, const char *json_utf8);
int32_t kn_uvc_controls_json(KnUvcDevice *dev, char *buf, size_t cap);

bool kn_uvc_xu_get(KnUvcDevice *dev, const uint8_t guid[16], uint8_t selector, void *data, uint16_t len);
bool kn_uvc_xu_set(KnUvcDevice *dev, const uint8_t guid[16], uint8_t selector, const void *data, uint16_t len);

#endif
