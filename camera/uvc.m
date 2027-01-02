#import "uvc.h"

#import <Foundation/Foundation.h>
#import <IOKit/IOCFPlugIn.h>
#import <IOKit/IOKitLib.h>
#import <IOKit/usb/IOUSBLib.h>
#include <libkern/OSByteOrder.h>
#include <stdlib.h>
#include <string.h>

enum {
    UVC_DESC_INTERFACE = 0x04,
    UVC_DESC_CS_INTERFACE = 0x24,
    UVC_CLASS_VIDEO = 0x0E,
    UVC_SUBCLASS_VIDEOCONTROL = 0x01,

    UVC_VC_INPUT_TERMINAL = 0x02,
    UVC_VC_PROCESSING_UNIT = 0x05,
    UVC_VC_EXTENSION_UNIT = 0x06,
    UVC_ITT_CAMERA = 0x0201,

    UVC_REQ_TYPE_SET = 0x21,
    UVC_REQ_TYPE_GET = 0xA1,

    UVC_SET_CUR = 0x01,
    UVC_GET_CUR = 0x81,
    UVC_GET_MIN = 0x82,
    UVC_GET_MAX = 0x83,
    UVC_GET_RES = 0x84,
    UVC_GET_INFO = 0x86,
    UVC_GET_DEF = 0x87,

    UVC_INFO_GET = 0x01,
    UVC_INFO_SET = 0x02,
};

typedef struct {
    const char *name;
    bool is_ct;
    uint8_t selector;
    uint8_t bit;
    uint8_t size;
    bool is_signed;
    bool is_bool;
} ControlSpec;

static const ControlSpec kControls[KN_UVC_CONTROL_COUNT] = {
    [KN_UVC_AUTO_EXPOSURE]      = {"auto_exposure",      true,  0x02,  1, 1, false, true},
    [KN_UVC_EXPOSURE]           = {"exposure",           true,  0x04,  3, 4, false, false},
    [KN_UVC_AUTO_FOCUS]         = {"auto_focus",         true,  0x08, 17, 1, false, true},
    [KN_UVC_FOCUS]              = {"focus",              true,  0x06,  5, 2, false, false},
    [KN_UVC_ZOOM]               = {"zoom",               true,  0x0B,  9, 2, false, false},
    [KN_UVC_BRIGHTNESS]         = {"brightness",         false, 0x02,  0, 2, true,  false},
    [KN_UVC_CONTRAST]           = {"contrast",           false, 0x03,  1, 2, false, false},
    [KN_UVC_HUE]                = {"hue",                false, 0x06,  2, 2, true,  false},
    [KN_UVC_SATURATION]         = {"saturation",         false, 0x07,  3, 2, false, false},
    [KN_UVC_SHARPNESS]          = {"sharpness",          false, 0x08,  4, 2, false, false},
    [KN_UVC_POWER_LINE]         = {"power_line",         false, 0x05, 10, 1, false, false},
    [KN_UVC_AUTO_WHITE_BALANCE] = {"auto_white_balance", false, 0x0B, 12, 1, false, true},
    [KN_UVC_WHITE_BALANCE]      = {"white_balance",      false, 0x0A,  6, 2, false, false},
};

struct KnUvcDevice {
    IOUSBDeviceInterface300 **usb;
    KnUvcTopology topology;
    void *queue; // retained dispatch_queue_t
};

static uint32_t read_le_mask(const uint8_t *d, size_t bLength, size_t start, uint8_t size) {
    uint32_t mask = 0;
    uint8_t n = size > 4 ? 4 : size;
    for (uint8_t i = 0; i < n && start + i < bLength; i++) {
        mask |= (uint32_t)d[start + i] << (i * 8);
    }
    return mask;
}

bool kn_uvc_parse_config_descriptor(const uint8_t *desc, size_t len, KnUvcTopology *out) {
    if (!out) return false;
    memset(out, 0, sizeof(*out));
    if (!desc || len < 2) return false;

    bool found_vc = false;
    bool in_vc = false;
    size_t offset = 0;

    while (offset < len) {
        if (offset + 2 > len) return false;
        uint8_t bLength = desc[offset];
        uint8_t bDescriptorType = desc[offset + 1];
        if (bLength < 2 || offset + bLength > len) return false;

        const uint8_t *d = desc + offset;

        if (bDescriptorType == UVC_DESC_INTERFACE) {
            if (in_vc) in_vc = false;
            if (!found_vc && bLength >= 9 &&
                d[5] == UVC_CLASS_VIDEO && d[6] == UVC_SUBCLASS_VIDEOCONTROL) {
                found_vc = true;
                in_vc = true;
                out->vc_interface = d[2];
            }
        } else if (in_vc && bDescriptorType == UVC_DESC_CS_INTERFACE && bLength >= 3) {
            uint8_t subtype = d[2];
            if (subtype == UVC_VC_INPUT_TERMINAL) {
                if (bLength >= 6) {
                    uint16_t term_type = (uint16_t)(d[4] | ((uint16_t)d[5] << 8));
                    if (term_type == UVC_ITT_CAMERA) {
                        if (bLength < 15) return false;
                        uint8_t ctrl_size = d[14];
                        if (15u + ctrl_size > bLength) return false;
                        out->ct_id = d[3];
                        out->ct_controls = read_le_mask(d, bLength, 15, ctrl_size);
                    }
                }
            } else if (subtype == UVC_VC_PROCESSING_UNIT) {
                if (bLength < 8) return false;
                uint8_t ctrl_size = d[7];
                if (8u + ctrl_size > bLength) return false;
                out->pu_id = d[3];
                out->pu_controls = read_le_mask(d, bLength, 8, ctrl_size);
            } else if (subtype == UVC_VC_EXTENSION_UNIT) {
                if (bLength < 24) return false;
                size_t nr_pins = d[21];
                if (22u + nr_pins >= bLength) return false;
                uint8_t ctrl_size = d[22 + nr_pins];
                size_t ctrl_off = 23 + nr_pins;
                if (ctrl_off + ctrl_size > bLength) return false;
                if (out->xu_count < 8) {
                    KnUvcXuInfo *xu = &out->xus[out->xu_count++];
                    xu->unit_id = d[3];
                    memcpy(xu->guid, d + 4, 16);
                    xu->num_controls = d[20];
                    xu->bm_controls = read_le_mask(d, bLength, ctrl_off, ctrl_size);
                }
            }
        }

        offset += bLength;
    }

    return found_vc && (out->ct_id != 0 || out->pu_id != 0);
}

static int hex_digit(char c) {
    if (c >= '0' && c <= '9') return c - '0';
    if (c >= 'a' && c <= 'f') return 10 + (c - 'a');
    if (c >= 'A' && c <= 'F') return 10 + (c - 'A');
    return -1;
}

bool kn_uvc_location_from_unique_id(const char *unique_id, uint32_t *location_out) {
    if (!unique_id || !location_out) return false;
    size_t len = strlen(unique_id);
    if (len < 11 || len > 18) return false;
    if (unique_id[0] != '0' || (unique_id[1] != 'x' && unique_id[1] != 'X')) return false;

    uint32_t loc = 0;
    for (size_t i = 2; i < len; i++) {
        int d = hex_digit(unique_id[i]);
        if (d < 0) return false;
        if (i < len - 8) loc = (loc << 4) | (uint32_t)d;
    }
    *location_out = loc;
    return true;
}

int32_t kn_uvc_clamp_value(int32_t value, const KnUvcRange *range) {
    if (!range) return value;
    int64_t lo = range->min;
    int64_t hi = range->max;
    if (lo > hi) {
        int64_t tmp = lo;
        lo = hi;
        hi = tmp;
    }
    int64_t v = value;
    if (v < lo) v = lo;
    if (v > hi) v = hi;
    if (range->step > 1) {
        int64_t step = range->step;
        int64_t offset = v - lo;
        int64_t snapped = lo + ((offset + step / 2) / step) * step;
        if (snapped < lo) snapped = lo;
        if (snapped > hi) snapped = hi;
        v = snapped;
    }
    return (int32_t)v;
}

KnUvcDevice *kn_uvc_open(uint32_t location_id) {
    io_iterator_t iter = IO_OBJECT_NULL;
    if (IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOUSBHostDevice"), &iter))
        return NULL;

    io_service_t match = IO_OBJECT_NULL;
    io_service_t service = IO_OBJECT_NULL;
    while ((service = IOIteratorNext(iter))) {
        CFTypeRef prop = IORegistryEntryCreateCFProperty(service, CFSTR("locationID"), kCFAllocatorDefault, 0);
        if (prop) {
            if (CFGetTypeID(prop) == CFNumberGetTypeID()) {
                int64_t val = 0;
                if (CFNumberGetValue((CFNumberRef)prop, kCFNumberSInt64Type, &val) &&
                    (uint32_t)val == location_id) {
                    match = service;
                    CFRelease(prop);
                    break;
                }
            }
            CFRelease(prop);
        }
        IOObjectRelease(service);
    }
    IOObjectRelease(iter);
    if (!match) return NULL;

    IOCFPlugInInterface **plugIn = NULL;
    SInt32 score = 0;
    kern_return_t kr = IOCreatePlugInInterfaceForService(
        match, kIOUSBDeviceUserClientTypeID, kIOCFPlugInInterfaceID, &plugIn, &score);
    IOObjectRelease(match);
    if (kr != KERN_SUCCESS || !plugIn) return NULL;

    IOUSBDeviceInterface300 **usb = NULL;
    HRESULT hr = (*plugIn)->QueryInterface(
        plugIn, CFUUIDGetUUIDBytes(kIOUSBDeviceInterfaceID300), (LPVOID *)&usb);
    (*plugIn)->Release(plugIn);
    if (hr != S_OK || !usb) return NULL;

    IOUSBConfigurationDescriptorPtr confDesc = NULL;
    kr = (*usb)->GetConfigurationDescriptorPtr(usb, 0, &confDesc);
    if (kr != kIOReturnSuccess || !confDesc) {
        (*usb)->Release(usb);
        return NULL;
    }

    uint16_t totalLen = OSSwapLittleToHostInt16(confDesc->wTotalLength);
    KnUvcTopology topo;
    if (!kn_uvc_parse_config_descriptor((const uint8_t *)confDesc, totalLen, &topo)) {
        (*usb)->Release(usb);
        return NULL;
    }

    KnUvcDevice *dev = calloc(1, sizeof(*dev));
    if (!dev) {
        (*usb)->Release(usb);
        return NULL;
    }
    dispatch_queue_t q = dispatch_queue_create("knurl.uvc", DISPATCH_QUEUE_SERIAL);
    if (!q) {
        free(dev);
        (*usb)->Release(usb);
        return NULL;
    }
    dev->usb = usb;
    dev->topology = topo;
    dev->queue = (void *)CFBridgingRetain(q);
    return dev;
}

void kn_uvc_close(KnUvcDevice *dev) {
    if (!dev) return;
    if (dev->queue) {
        dispatch_queue_t q = (__bridge dispatch_queue_t)dev->queue;
        dispatch_sync(q, ^{});
        CFRelease(dev->queue);
        dev->queue = NULL;
    }
    if (dev->usb) {
        (*dev->usb)->Release(dev->usb);
        dev->usb = NULL;
    }
    free(dev);
}

const KnUvcTopology *kn_uvc_topology(const KnUvcDevice *dev) {
    return dev ? &dev->topology : NULL;
}

static bool uvc_request(KnUvcDevice *dev, uint8_t req_type, uint8_t req_code,
                        uint16_t wValue, uint16_t wIndex, void *data, uint16_t len) {
    if (!dev || !dev->usb || !dev->queue) return false;
    __block IOReturn kr = kIOReturnError;
    __block uint32_t done = 0;
    dispatch_queue_t q = (__bridge dispatch_queue_t)dev->queue;
    dispatch_sync(q, ^{
        IOUSBDevRequest req = {
            .bmRequestType = req_type,
            .bRequest = req_code,
            .wValue = wValue,
            .wIndex = wIndex,
            .wLength = len,
            .pData = data,
            .wLenDone = 0,
        };
        kr = (*dev->usb)->DeviceRequest(dev->usb, &req);
        done = req.wLenDone;
    });
    if (kr != kIOReturnSuccess) return false;
    if (req_type == UVC_REQ_TYPE_GET && done != len) return false;
    return true;
}

static bool control_target(const KnUvcDevice *dev, KnUvcControl ctrl,
                           const ControlSpec **spec_out, uint8_t *entity_out) {
    if (!dev || ctrl < 0 || ctrl >= KN_UVC_CONTROL_COUNT) return false;
    const ControlSpec *spec = &kControls[ctrl];
    uint8_t entity = spec->is_ct ? dev->topology.ct_id : dev->topology.pu_id;
    uint32_t mask = spec->is_ct ? dev->topology.ct_controls : dev->topology.pu_controls;
    if (!entity || !(mask & (1u << spec->bit))) return false;
    *spec_out = spec;
    *entity_out = entity;
    return true;
}

static int32_t decode_value(const uint8_t *buf, uint8_t size, bool is_signed) {
    if (size == 1) return is_signed ? (int32_t)(int8_t)buf[0] : (int32_t)buf[0];
    if (size == 2) {
        uint16_t u = (uint16_t)(buf[0] | ((uint16_t)buf[1] << 8));
        return is_signed ? (int32_t)(int16_t)u : (int32_t)u;
    }
    uint32_t u = (uint32_t)buf[0] | ((uint32_t)buf[1] << 8) |
                 ((uint32_t)buf[2] << 16) | ((uint32_t)buf[3] << 24);
    return (int32_t)u;
}

static void encode_value(uint8_t *buf, uint8_t size, int32_t value) {
    uint32_t u = (uint32_t)value;
    for (uint8_t i = 0; i < size && i < 4; i++) {
        buf[i] = (uint8_t)((u >> (i * 8)) & 0xFFu);
    }
}

static bool uvc_get_int(KnUvcDevice *dev, uint8_t entity, const ControlSpec *spec,
                        uint8_t req_code, int32_t *out) {
    uint8_t buf[4] = {0};
    uint16_t wValue = (uint16_t)((uint16_t)spec->selector << 8);
    uint16_t wIndex = (uint16_t)(((uint16_t)entity << 8) | dev->topology.vc_interface);
    if (!uvc_request(dev, UVC_REQ_TYPE_GET, req_code, wValue, wIndex, buf, spec->size))
        return false;
    *out = decode_value(buf, spec->size, spec->is_signed);
    return true;
}

static bool uvc_set_int(KnUvcDevice *dev, uint8_t entity, const ControlSpec *spec, int32_t value) {
    uint8_t buf[4] = {0};
    encode_value(buf, spec->size, value);
    uint16_t wValue = (uint16_t)((uint16_t)spec->selector << 8);
    uint16_t wIndex = (uint16_t)(((uint16_t)entity << 8) | dev->topology.vc_interface);
    return uvc_request(dev, UVC_REQ_TYPE_SET, UVC_SET_CUR, wValue, wIndex, buf, spec->size);
}

static bool uvc_get_info(KnUvcDevice *dev, uint8_t entity, uint8_t selector, uint8_t *info_out) {
    uint8_t info = 0;
    uint16_t wValue = (uint16_t)((uint16_t)selector << 8);
    uint16_t wIndex = (uint16_t)(((uint16_t)entity << 8) | dev->topology.vc_interface);
    if (!uvc_request(dev, UVC_REQ_TYPE_GET, UVC_GET_INFO, wValue, wIndex, &info, 1))
        return false;
    *info_out = info;
    return true;
}

bool kn_uvc_query(KnUvcDevice *dev, KnUvcControl ctrl, KnUvcRange *out) {
    if (!out) return false;
    memset(out, 0, sizeof(*out));

    const ControlSpec *spec = NULL;
    uint8_t entity = 0;
    if (!control_target(dev, ctrl, &spec, &entity)) return false;

    uint8_t info = 0;
    if (!uvc_get_info(dev, entity, spec->selector, &info)) return false;
    if ((info & (UVC_INFO_GET | UVC_INFO_SET)) != (UVC_INFO_GET | UVC_INFO_SET)) return false;

    if (spec->is_bool) {
        int32_t raw_cur = 0;
        if (!uvc_get_int(dev, entity, spec, UVC_GET_CUR, &raw_cur)) return false;
        int32_t raw_def = raw_cur;
        uvc_get_int(dev, entity, spec, UVC_GET_DEF, &raw_def);

        out->min = 0;
        out->max = 1;
        out->step = 1;
        if (ctrl == KN_UVC_AUTO_EXPOSURE) {
            out->cur = (raw_cur == 2 || raw_cur == 8) ? 1 : 0;
            out->def = (raw_def == 2 || raw_def == 8) ? 1 : 0;
        } else {
            out->cur = raw_cur ? 1 : 0;
            out->def = raw_def ? 1 : 0;
        }
    } else {
        if (!uvc_get_int(dev, entity, spec, UVC_GET_CUR, &out->cur)) return false;
        if (!uvc_get_int(dev, entity, spec, UVC_GET_MIN, &out->min)) return false;
        if (!uvc_get_int(dev, entity, spec, UVC_GET_MAX, &out->max)) return false;
        int32_t step = 1;
        if (uvc_get_int(dev, entity, spec, UVC_GET_RES, &step) && step > 0) out->step = step;
        else out->step = 1;
        int32_t def = out->cur;
        if (uvc_get_int(dev, entity, spec, UVC_GET_DEF, &def)) out->def = def;
        else out->def = out->cur;
    }

    out->is_signed = spec->is_signed;
    out->is_bool = spec->is_bool;
    out->supported = true;
    return true;
}

bool kn_uvc_set(KnUvcDevice *dev, KnUvcControl ctrl, int32_t value) {
    const ControlSpec *spec = NULL;
    uint8_t entity = 0;
    if (!control_target(dev, ctrl, &spec, &entity)) return false;

    uint8_t info = 0;
    if (!uvc_get_info(dev, entity, spec->selector, &info)) return false;
    if (!(info & UVC_INFO_SET)) return false;

    if (ctrl == KN_UVC_AUTO_EXPOSURE) {
        if (value) {
            if (uvc_set_int(dev, entity, spec, 0x08)) return true;
            return uvc_set_int(dev, entity, spec, 0x02);
        }
        return uvc_set_int(dev, entity, spec, 0x01);
    }

    if (spec->is_bool) return uvc_set_int(dev, entity, spec, value ? 1 : 0);
    return uvc_set_int(dev, entity, spec, value);
}

void kn_uvc_apply_json(KnUvcDevice *dev, const char *json_utf8) {
    if (!dev || !json_utf8) return;
    @autoreleasepool {
        NSData *data = [NSData dataWithBytes:json_utf8 length:strlen(json_utf8)];
        id parsed = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
        if (![parsed isKindOfClass:NSDictionary.class]) return;
        NSDictionary *dict = (NSDictionary *)parsed;

        static const KnUvcControl order[] = {
            KN_UVC_AUTO_FOCUS,
            KN_UVC_AUTO_WHITE_BALANCE,
            KN_UVC_AUTO_EXPOSURE,
            KN_UVC_FOCUS,
            KN_UVC_WHITE_BALANCE,
            KN_UVC_EXPOSURE,
            KN_UVC_ZOOM,
            KN_UVC_BRIGHTNESS,
            KN_UVC_CONTRAST,
            KN_UVC_SATURATION,
            KN_UVC_SHARPNESS,
            KN_UVC_HUE,
            KN_UVC_POWER_LINE,
        };

        for (size_t i = 0; i < sizeof(order) / sizeof(order[0]); i++) {
            KnUvcControl ctrl = order[i];
            id val = dict[@(kControls[ctrl].name)];
            if (!val || val == NSNull.null || ![val isKindOfClass:NSNumber.class]) continue;
            KnUvcRange range;
            if (!kn_uvc_query(dev, ctrl, &range) || !range.supported) continue;
            int32_t raw = range.is_bool ? ([val boolValue] ? 1 : 0) : (int32_t)[val integerValue];
            int32_t clamped = kn_uvc_clamp_value(raw, &range);
            kn_uvc_set(dev, ctrl, clamped);
        }
    }
}

int32_t kn_uvc_controls_json(KnUvcDevice *dev, char *buf, size_t cap) {
    if (!dev || !buf || cap == 0) return -1;
    @autoreleasepool {
        NSMutableDictionary *root = [NSMutableDictionary dictionary];
        for (int i = 0; i < KN_UVC_CONTROL_COUNT; i++) {
            KnUvcRange r;
            if (!kn_uvc_query(dev, (KnUvcControl)i, &r) || !r.supported) continue;
            root[@(kControls[i].name)] = @{
                @"min": @(r.min),
                @"max": @(r.max),
                @"step": @(r.step),
                @"def": @(r.def),
                @"cur": @(r.cur),
                @"is_bool": @(r.is_bool),
            };
        }
        NSData *json = [NSJSONSerialization dataWithJSONObject:root
                                                       options:NSJSONWritingSortedKeys
                                                         error:nil];
        if (!json || json.length + 1 > cap) return -1;
        memcpy(buf, json.bytes, json.length);
        buf[json.length] = '\0';
        return (int32_t)json.length;
    }
}

static const KnUvcXuInfo *find_xu(const KnUvcTopology *topo, const uint8_t guid[16]) {
    if (!topo || !guid) return NULL;
    for (uint8_t i = 0; i < topo->xu_count; i++) {
        if (memcmp(topo->xus[i].guid, guid, 16) == 0) return &topo->xus[i];
    }
    return NULL;
}

bool kn_uvc_xu_get(KnUvcDevice *dev, const uint8_t guid[16], uint8_t selector, void *data, uint16_t len) {
    if (!dev || !guid || (!data && len > 0)) return false;
    const KnUvcXuInfo *xu = find_xu(&dev->topology, guid);
    if (!xu) return false;
    uint16_t wValue = (uint16_t)((uint16_t)selector << 8);
    uint16_t wIndex = (uint16_t)(((uint16_t)xu->unit_id << 8) | dev->topology.vc_interface);
    return uvc_request(dev, UVC_REQ_TYPE_GET, UVC_GET_CUR, wValue, wIndex, data, len);
}

bool kn_uvc_xu_set(KnUvcDevice *dev, const uint8_t guid[16], uint8_t selector, const void *data, uint16_t len) {
    if (!dev || !guid || (!data && len > 0)) return false;
    const KnUvcXuInfo *xu = find_xu(&dev->topology, guid);
    if (!xu) return false;
    uint16_t wValue = (uint16_t)((uint16_t)selector << 8);
    uint16_t wIndex = (uint16_t)(((uint16_t)xu->unit_id << 8) | dev->topology.vc_interface);
    return uvc_request(dev, UVC_REQ_TYPE_SET, UVC_SET_CUR, wValue, wIndex, (void *)data, len);
}
