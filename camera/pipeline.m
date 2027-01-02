#import "pipeline.h"

#import <AppKit/AppKit.h>
#import <CoreImage/CoreImage.h>
#import <Foundation/Foundation.h>
#import <ImageIO/ImageIO.h>
#import <Vision/Vision.h>
#import <os/lock.h>

#include <ctype.h>
#include <math.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

static const size_t kKnMaxFileSize = 32 * 1024 * 1024;
static const NSUInteger kKnMaxCacheEntries = 32;

static inline double kn_clamp(double v, double lo, double hi) {
    if (!isfinite(v)) return lo;
    if (v < lo) return lo;
    if (v > hi) return hi;
    return v;
}

static BOOL kn_parse_three_floats(const char *s, float out[3]) {
    char *p = (char *)s;
    for (int i = 0; i < 3; i++) {
        while (*p && isspace((unsigned char)*p)) p++;
        if (!*p) return NO;
        char *end = NULL;
        float v = strtof(p, &end);
        if (end == p || !isfinite(v)) return NO;
        if (*end && !isspace((unsigned char)*end)) return NO;
        out[i] = v;
        p = end;
    }
    while (*p && isspace((unsigned char)*p)) p++;
    return *p == '\0';
}

float *kn_pipeline_parse_cube_lut(const char *text, size_t len, int *dim_out) {
    if (dim_out) *dim_out = 0;
    if (!text || len == 0 || len > kKnMaxFileSize) return NULL;

    int dim = 0;
    size_t total = 0;
    size_t count = 0;
    float *out = NULL;
    float dmin[3] = {0.0f, 0.0f, 0.0f};
    float dmax[3] = {1.0f, 1.0f, 1.0f};

    const char *p = text;
    const char *end = text + len;

    while (p < end) {
        const char *nl = memchr(p, '\n', (size_t)(end - p));
        const char *lineEnd = nl ? nl : end;
        const char *s = p;
        const char *e = lineEnd;
        p = nl ? (nl + 1) : end;

        while (s < e && isspace((unsigned char)*s)) s++;
        while (e > s && isspace((unsigned char)*(e - 1))) e--;

        size_t lineLen = (size_t)(e - s);
        if (lineLen == 0 || s[0] == '#') continue;

        if (lineLen >= 5 && memcmp(s, "TITLE", 5) == 0 &&
            (lineLen == 5 || isspace((unsigned char)s[5]))) {
            continue;
        }

        char buf[256];
        if (lineLen >= sizeof(buf)) {
            free(out);
            return NULL;
        }
        memcpy(buf, s, lineLen);
        buf[lineLen] = '\0';

        if (strncmp(buf, "LUT_3D_SIZE", 11) == 0 && isspace((unsigned char)buf[11])) {
            if (dim != 0) {
                free(out);
                return NULL;
            }
            const char *num = buf + 11;
            while (*num && isspace((unsigned char)*num)) num++;
            if (!*num) {
                free(out);
                return NULL;
            }
            char *numEnd = NULL;
            long parsed = strtol(num, &numEnd, 10);
            if (numEnd == num) {
                free(out);
                return NULL;
            }
            while (*numEnd && isspace((unsigned char)*numEnd)) numEnd++;
            if (*numEnd != '\0' || parsed < 2 || parsed > 65) {
                free(out);
                return NULL;
            }
            dim = (int)parsed;
            total = (size_t)dim * (size_t)dim * (size_t)dim;
            out = (float *)malloc(total * 4 * sizeof(float));
            if (!out) return NULL;
            continue;
        }

        if (strncmp(buf, "DOMAIN_MIN", 10) == 0 && isspace((unsigned char)buf[10])) {
            if (!kn_parse_three_floats(buf + 10, dmin)) {
                free(out);
                return NULL;
            }
            continue;
        }

        if (strncmp(buf, "DOMAIN_MAX", 10) == 0 && isspace((unsigned char)buf[10])) {
            if (!kn_parse_three_floats(buf + 10, dmax)) {
                free(out);
                return NULL;
            }
            continue;
        }

        if (dim == 0 || count >= total) {
            free(out);
            return NULL;
        }

        float rgb[3];
        if (!kn_parse_three_floats(buf, rgb)) {
            free(out);
            return NULL;
        }

        size_t base = count * 4;
        out[base + 0] = rgb[0];
        out[base + 1] = rgb[1];
        out[base + 2] = rgb[2];
        out[base + 3] = 1.0f;
        count++;
    }

    if (dim == 0 || count != total) {
        free(out);
        return NULL;
    }

    // Per Adobe .cube spec, DOMAIN_MIN/MAX describes the input domain; V1 only supports
    // the standard [0, 1] input domain and clamps output table entries directly to [0, 1].
    for (int c = 0; c < 3; c++) {
        if (dmax[c] <= dmin[c] || fabsf(dmin[c]) > 1e-4f || fabsf(dmax[c] - 1.0f) > 1e-4f) {
            free(out);
            return NULL;
        }
    }

    for (size_t i = 0; i < total; i++) {
        size_t base = i * 4;
        for (int c = 0; c < 3; c++) {
            float v = out[base + (size_t)c];
            if (v < 0.0f) v = 0.0f;
            if (v > 1.0f) v = 1.0f;
            out[base + (size_t)c] = v;
        }
    }

    if (dim_out) *dim_out = dim;
    return out;
}

typedef NS_ENUM(NSInteger, KnBgMode) {
    KnBgModeNone = 0,
    KnBgModeBlur,
    KnBgModeColor,
    KnBgModeImage,
};

typedef NS_ENUM(NSInteger, KnFramingMode) {
    KnFramingModeManual = 0,
    KnFramingModeFollow,
    KnFramingModeAuto,
};

@interface KnOverlayConfig : NSObject
@property(nonatomic, copy, readonly) NSString *path;
@property(nonatomic, readonly) double x;
@property(nonatomic, readonly) double y;
@property(nonatomic, readonly) double scale;
@property(nonatomic, readonly) double opacity;
- (instancetype)initWithPath:(NSString *)path x:(double)x y:(double)y scale:(double)scale opacity:(double)opacity;
@end

@implementation KnOverlayConfig
- (instancetype)initWithPath:(NSString *)path x:(double)x y:(double)y scale:(double)scale opacity:(double)opacity {
    if (!(self = [super init])) return nil;
    _path = [path copy];
    _x = x;
    _y = y;
    _scale = scale;
    _opacity = opacity;
    return self;
}
@end

@interface KnPipelineConfig : NSObject
@property(nonatomic, readonly) BOOL mirror;
@property(nonatomic, readonly) KnFramingMode framingMode;
@property(nonatomic, readonly) double zoom;
@property(nonatomic, readonly) double followZoom;
@property(nonatomic, readonly) double panX;
@property(nonatomic, readonly) double panY;

@property(nonatomic, readonly) double brightness;
@property(nonatomic, readonly) double contrast;
@property(nonatomic, readonly) double saturation;
@property(nonatomic, readonly) double hue;
@property(nonatomic, readonly) double temperature;
@property(nonatomic, readonly) double tint;
@property(nonatomic, readonly) double exposure;
@property(nonatomic, readonly) double sharpness;

@property(nonatomic, copy, readonly) NSString *lutPath;
@property(nonatomic, readonly) double lutIntensity;

@property(nonatomic, readonly) KnBgMode bgMode;
@property(nonatomic, readonly) double bgStrength;
@property(nonatomic, readonly) CGFloat bgColorR;
@property(nonatomic, readonly) CGFloat bgColorG;
@property(nonatomic, readonly) CGFloat bgColorB;
@property(nonatomic, copy, readonly) NSString *bgPath;

@property(nonatomic, copy, readonly) NSArray<KnOverlayConfig *> *overlays;

+ (instancetype)defaultConfig;
+ (nullable instancetype)configFromDictionary:(NSDictionary *)dict;
@end

static BOOL kn_json_bool(NSDictionary *d, NSString *key, BOOL def) {
    id v = d[key];
    if ([v isKindOfClass:NSNumber.class]) return [v boolValue];
    return def;
}

static double kn_json_double(NSDictionary *d, NSString *key, double def) {
    id v = d[key];
    if ([v isKindOfClass:NSNumber.class]) {
        double x = [v doubleValue];
        if (isfinite(x)) return x;
    }
    return def;
}

static NSString *kn_json_string(NSDictionary *d, NSString *key) {
    id v = d[key];
    if ([v isKindOfClass:NSString.class] && ((NSString *)v).length > 0) return (NSString *)v;
    return nil;
}

static BOOL kn_parse_hex_color(NSString *hex, CGFloat *r, CGFloat *g, CGFloat *b) {
    if (![hex isKindOfClass:NSString.class]) return NO;
    NSString *s = [hex stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if ([s hasPrefix:@"#"]) s = [s substringFromIndex:1];
    if (s.length != 6) return NO;
    const char *c = s.UTF8String;
    if (!c) return NO;
    for (int i = 0; i < 6; i++) {
        if (!isxdigit((unsigned char)c[i])) return NO;
    }
    char *end = NULL;
    unsigned long val = strtoul(c, &end, 16);
    if (!end || *end != '\0') return NO;
    *r = (CGFloat)((val >> 16) & 0xFF) / 255.0;
    *g = (CGFloat)((val >> 8) & 0xFF) / 255.0;
    *b = (CGFloat)(val & 0xFF) / 255.0;
    return YES;
}

@implementation KnPipelineConfig

- (instancetype)initDefaults {
    if (!(self = [super init])) return nil;
    _mirror = NO;
    _framingMode = KnFramingModeManual;
    _zoom = 1.0;
    _followZoom = 1.5;
    _panX = 0.0;
    _panY = 0.0;
    _brightness = 0.0;
    _contrast = 1.0;
    _saturation = 1.0;
    _hue = 0.0;
    _temperature = 0.0;
    _tint = 0.0;
    _exposure = 0.0;
    _sharpness = 0.0;
    _lutPath = nil;
    _lutIntensity = 1.0;
    _bgMode = KnBgModeNone;
    _bgStrength = 12.0;
    _bgColorR = 0x1a / 255.0;
    _bgColorG = 0x22 / 255.0;
    _bgColorB = 0x30 / 255.0;
    _bgPath = nil;
    _overlays = @[];
    return self;
}

+ (instancetype)defaultConfig {
    return [[KnPipelineConfig alloc] initDefaults];
}

+ (nullable instancetype)configFromDictionary:(NSDictionary *)dict {
    if (![dict isKindOfClass:NSDictionary.class]) return nil;
    KnPipelineConfig *cfg = [[KnPipelineConfig alloc] initDefaults];
    if (!cfg) return nil;

    cfg->_mirror = kn_json_bool(dict, @"mirror", NO);
    NSString *fModeStr = kn_json_string(dict, @"framing_mode");
    double zoomVal = kn_json_double(dict, @"zoom", 1.0);
    double followZoomVal = kn_json_double(dict, @"follow_zoom", 1.5);
    double panXVal = kn_json_double(dict, @"pan_x", 0.0);
    double panYVal = kn_json_double(dict, @"pan_y", 0.0);

    NSDictionary *framing = [dict[@"framing"] isKindOfClass:NSDictionary.class] ? dict[@"framing"] : nil;
    if (framing) {
        NSString *subMode = kn_json_string(framing, @"mode");
        if (subMode) fModeStr = subMode;
        zoomVal = kn_json_double(framing, @"zoom", zoomVal);
        followZoomVal = kn_json_double(framing, @"follow_zoom", followZoomVal);
        panXVal = kn_json_double(framing, @"pan_x", panXVal);
        panYVal = kn_json_double(framing, @"pan_y", panYVal);
    }

    if ([fModeStr isEqualToString:@"follow"]) cfg->_framingMode = KnFramingModeFollow;
    else if ([fModeStr isEqualToString:@"auto"]) cfg->_framingMode = KnFramingModeAuto;
    else cfg->_framingMode = KnFramingModeManual;

    cfg->_zoom = kn_clamp(zoomVal, 1.0, 4.0);
    cfg->_followZoom = kn_clamp(followZoomVal, 1.0, 4.0);
    cfg->_panX = kn_clamp(panXVal, -1.0, 1.0);
    cfg->_panY = kn_clamp(panYVal, -1.0, 1.0);

    NSDictionary *color = [dict[@"color"] isKindOfClass:NSDictionary.class] ? dict[@"color"] : nil;
    if (color) {
        cfg->_brightness = kn_json_double(color, @"brightness", 0.0);
        cfg->_contrast = kn_json_double(color, @"contrast", 1.0);
        cfg->_saturation = kn_json_double(color, @"saturation", 1.0);
        cfg->_hue = kn_json_double(color, @"hue", 0.0);
        cfg->_temperature = kn_json_double(color, @"temperature", 0.0);
        cfg->_tint = kn_json_double(color, @"tint", 0.0);
        cfg->_exposure = kn_json_double(color, @"exposure", 0.0);
        cfg->_sharpness = kn_json_double(color, @"sharpness", 0.0);
    }

    NSDictionary *lut = [dict[@"lut"] isKindOfClass:NSDictionary.class] ? dict[@"lut"] : nil;
    if (lut) {
        cfg->_lutPath = [kn_json_string(lut, @"path") copy];
        cfg->_lutIntensity = kn_clamp(kn_json_double(lut, @"intensity", 1.0), 0.0, 1.0);
    }

    NSDictionary *bg = [dict[@"background"] isKindOfClass:NSDictionary.class] ? dict[@"background"] : nil;
    if (bg) {
        NSString *modeStr = kn_json_string(bg, @"mode");
        if ([modeStr isEqualToString:@"blur"]) cfg->_bgMode = KnBgModeBlur;
        else if ([modeStr isEqualToString:@"color"]) cfg->_bgMode = KnBgModeColor;
        else if ([modeStr isEqualToString:@"image"]) cfg->_bgMode = KnBgModeImage;
        else cfg->_bgMode = KnBgModeNone;

        cfg->_bgStrength = kn_clamp(kn_json_double(bg, @"strength", 12.0), 1.0, 40.0);
        NSString *colStr = kn_json_string(bg, @"color");
        if (colStr) {
            CGFloat r = cfg->_bgColorR, g = cfg->_bgColorG, b = cfg->_bgColorB;
            if (kn_parse_hex_color(colStr, &r, &g, &b)) {
                cfg->_bgColorR = r;
                cfg->_bgColorG = g;
                cfg->_bgColorB = b;
            }
        }
        cfg->_bgPath = [kn_json_string(bg, @"path") copy];
    }

    NSArray *rawOverlays = [dict[@"overlays"] isKindOfClass:NSArray.class] ? dict[@"overlays"] : nil;
    if (rawOverlays.count > 0) {
        NSMutableArray<KnOverlayConfig *> *parsed = [NSMutableArray arrayWithCapacity:rawOverlays.count];
        for (id item in rawOverlays) {
            if (![item isKindOfClass:NSDictionary.class]) continue;
            NSDictionary *od = (NSDictionary *)item;
            NSString *path = kn_json_string(od, @"path");
            if (!path) continue;
            double x = kn_json_double(od, @"x", 0.0);
            double y = kn_json_double(od, @"y", 0.0);
            double scale = kn_json_double(od, @"scale", 0.0);
            double opacity = kn_clamp(kn_json_double(od, @"opacity", 1.0), 0.0, 1.0);
            [parsed addObject:[[KnOverlayConfig alloc] initWithPath:path x:x y:y scale:scale opacity:opacity]];
        }
        cfg->_overlays = [parsed copy];
    }

    return cfg;
}

@end

@interface KnLutCacheEntry : NSObject
@property(nonatomic, strong) NSDate *mtime;
@property(nonatomic) int dim;
@property(nonatomic, strong) NSData *data;
@end

@implementation KnLutCacheEntry
@end

@interface KnImageCacheEntry : NSObject
@property(nonatomic, strong) NSDate *mtime;
@property(nonatomic, strong) CIImage *image;
@property(nonatomic) int svgMaxDim;
@end

@implementation KnImageCacheEntry
@end

typedef struct {
    BOOL initialized;
    BOOL hasLockedFace;
    double lockedX;
    double lockedY;
    double lockedArea;
    int switchCandidateCount;
    double switchCandX;
    double switchCandY;
    uint64_t lastSeenNs;

    BOOL hasFaceTarget;
    double targetCenterX;
    double targetCenterY;
    double targetFaceW;
    double targetFaceH;

    double smoothCenterX;
    double smoothCenterY;
    double smoothZoom;
    uint64_t lastRenderNs;
} KnFaceTracker;

static void kn_face_tracker_reset(KnFaceTracker *t, double initZoom) {
    memset(t, 0, sizeof(*t));
    t->initialized = YES;
    t->targetCenterX = 0.5;
    t->targetCenterY = 0.5;
    t->smoothCenterX = 0.5;
    t->smoothCenterY = 0.5;
    t->smoothZoom = kn_clamp(initZoom, 1.0, 4.0);
}

static void kn_face_tracker_ingest(KnFaceTracker *t, NSArray<VNFaceObservation *> *faces, uint64_t nowNs) {
    enum { kMaxFaces = 16 };
    double cx[kMaxFaces], cy[kMaxFaces], fw[kMaxFaces], fh[kMaxFaces], score[kMaxFaces];
    int count = 0;

    for (VNFaceObservation *obs in faces) {
        CGRect b = obs.boundingBox;
        if (!isfinite(b.origin.x) || !isfinite(b.origin.y) ||
            !isfinite(b.size.width) || !isfinite(b.size.height)) continue;
        if (b.size.width < 0.02 || b.size.height < 0.02) continue;

        double x = kn_clamp((double)b.origin.x + (double)b.size.width * 0.5, 0.0, 1.0);
        double y = kn_clamp((double)b.origin.y + (double)b.size.height * 0.5, 0.0, 1.0);
        double w = kn_clamp((double)b.size.width, 0.02, 1.0);
        double h = kn_clamp((double)b.size.height, 0.02, 1.0);
        double area = w * h;
        double centerDist = kn_clamp(hypot(x - 0.5, y - 0.5), 0.0, 1.0);
        double sc = area * (1.0 - 0.25 * centerDist);

        if (count < kMaxFaces) {
            cx[count] = x; cy[count] = y; fw[count] = w; fh[count] = h; score[count] = sc;
            count++;
        } else {
            int minIdx = 0;
            for (int i = 1; i < kMaxFaces; i++) {
                if (score[i] < score[minIdx]) minIdx = i;
            }
            if (sc > score[minIdx]) {
                cx[minIdx] = x; cy[minIdx] = y; fw[minIdx] = w; fh[minIdx] = h; score[minIdx] = sc;
            }
        }
    }

    if (count == 0) return;

    int bestIdx = 0;
    for (int i = 1; i < count; i++) {
        if (score[i] > score[bestIdx]) bestIdx = i;
    }

    int chosenIdx = bestIdx;
    if (t->hasLockedFace) {
        int lockIdx = -1;
        double lockDist = 0.22;
        for (int i = 0; i < count; i++) {
            double d = hypot(cx[i] - t->lockedX, cy[i] - t->lockedY);
            if (d < lockDist) {
                lockDist = d;
                lockIdx = i;
            }
        }

        if (lockIdx >= 0) {
            double lockedBonus = score[lockIdx] * 1.65;
            if (bestIdx == lockIdx || score[bestIdx] <= lockedBonus) {
                chosenIdx = lockIdx;
                t->switchCandidateCount = 0;
            } else {
                if (t->switchCandidateCount > 0 &&
                    hypot(cx[bestIdx] - t->switchCandX, cy[bestIdx] - t->switchCandY) < 0.15) {
                    t->switchCandidateCount++;
                } else {
                    t->switchCandidateCount = 1;
                }
                t->switchCandX = cx[bestIdx];
                t->switchCandY = cy[bestIdx];
                if (t->switchCandidateCount >= 5) {
                    chosenIdx = bestIdx;
                    t->switchCandidateCount = 0;
                } else {
                    chosenIdx = lockIdx;
                }
            }
        } else {
            uint64_t sinceSeen = (nowNs >= t->lastSeenNs) ? (nowNs - t->lastSeenNs) : 0;
            if (sinceSeen < 400000000ULL && t->switchCandidateCount < 4) {
                t->switchCandidateCount++;
                return;
            }
            chosenIdx = bestIdx;
            t->switchCandidateCount = 0;
        }
    }

    double rx = cx[chosenIdx];
    double ry = cy[chosenIdx];
    double rw = fw[chosenIdx];
    double rh = fh[chosenIdx];

    t->hasLockedFace = YES;
    t->lockedX = rx;
    t->lockedY = ry;
    t->lockedArea = rw * rh;
    t->lastSeenNs = nowNs;

    // Continuous deadzone damps micro-jitter without popping when crossing the threshold.
    static const double kPosDeadzone = 0.015;
    static const double kSizeDeadzone = 0.012;

    if (!t->hasFaceTarget) {
        t->hasFaceTarget = YES;
        t->targetCenterX = rx;
        t->targetCenterY = ry;
        t->targetFaceW = rw;
        t->targetFaceH = rh;
    } else {
        double dx = rx - t->targetCenterX;
        double dy = ry - t->targetCenterY;
        double dist = hypot(dx, dy);
        if (dist > kPosDeadzone) {
            double move = (dist - kPosDeadzone) / dist;
            t->targetCenterX = kn_clamp(t->targetCenterX + dx * move, 0.0, 1.0);
            t->targetCenterY = kn_clamp(t->targetCenterY + dy * move, 0.0, 1.0);
        }
        double dw = rw - t->targetFaceW;
        if (fabs(dw) > kSizeDeadzone) {
            t->targetFaceW = kn_clamp(t->targetFaceW + dw - copysign(kSizeDeadzone, dw), 0.02, 1.0);
        }
        double dh = rh - t->targetFaceH;
        if (fabs(dh) > kSizeDeadzone) {
            t->targetFaceH = kn_clamp(t->targetFaceH + dh - copysign(kSizeDeadzone, dh), 0.02, 1.0);
        }
    }
}

static void kn_face_tracker_step(KnFaceTracker *t, KnFramingMode mode, double followZoom,
                                 double srcW, double srcH, double dstW, double dstH,
                                 uint64_t nowNs, double *outZoom, double *outPanX, double *outPanY) {
    if (!t->initialized) {
        kn_face_tracker_reset(t, mode == KnFramingModeFollow ? followZoom : 1.0);
    }

    double dt = 1.0 / 30.0;
    if (t->lastRenderNs > 0 && nowNs >= t->lastRenderNs) {
        dt = kn_clamp((double)(nowNs - t->lastRenderNs) * 1e-9, 0.008, 0.045);
    }
    t->lastRenderNs = nowNs;

    static const uint64_t kDropoutHoldNs = 1500000000ULL;
    BOOL hasSeen = t->hasFaceTarget && t->lastSeenNs > 0;
    uint64_t absentNs = (hasSeen && nowNs >= t->lastSeenNs) ? (nowNs - t->lastSeenNs) : 0;
    BOOL timedOut = hasSeen && (absentNs > kDropoutHoldNs);

    double baseScale = MAX(dstW / srcW, dstH / srcH);
    double desiredX = 0.5;
    double desiredY = 0.5;
    double desiredZoom = (mode == KnFramingModeFollow) ? kn_clamp(followZoom, 1.0, 4.0) : 1.0;

    if (hasSeen && !timedOut) {
        desiredX = t->targetCenterX;
        desiredY = t->targetCenterY;
        if (mode == KnFramingModeAuto) {
            double faceFracH1 = (t->targetFaceH * srcH * baseScale) / dstH;
            double faceFracW1 = (t->targetFaceW * srcW * baseScale) / dstW;
            double byH = (faceFracH1 > 1e-4) ? (0.28 / faceFracH1) : 1.0;
            double byW = (faceFracW1 > 1e-4) ? (0.45 / faceFracW1) : 4.0;
            desiredZoom = kn_clamp(MIN(byH, byW), 1.0, 2.8);
        }
    }

    double tauPos = timedOut ? 0.85 : 0.22;
    double alphaPos = 1.0 - exp(-dt / tauPos);
    t->smoothCenterX += (desiredX - t->smoothCenterX) * alphaPos;
    t->smoothCenterY += (desiredY - t->smoothCenterY) * alphaPos;

    double effZoom;
    if (mode == KnFramingModeFollow) {
        effZoom = kn_clamp(followZoom, 1.0, 4.0);
        t->smoothZoom = effZoom;
    } else {
        double tauZoom = timedOut ? 0.90 : 0.32;
        double alphaZoom = 1.0 - exp(-dt / tauZoom);
        t->smoothZoom += (desiredZoom - t->smoothZoom) * alphaZoom;
        effZoom = kn_clamp(t->smoothZoom, 1.0, 4.0);
    }

    double totalScale = baseScale * effZoom;
    double scaledW = srcW * totalScale;
    double scaledH = srcH * totalScale;
    double slackX = MAX(0.0, scaledW - dstW);
    double slackY = MAX(0.0, scaledH - dstH);

    double effPanX = (slackX > 1e-3)
        ? kn_clamp(((t->smoothCenterX - 0.5) * scaledW) / (slackX * 0.5), -1.0, 1.0)
        : 0.0;
    double effPanY = (slackY > 1e-3)
        ? kn_clamp(((0.5 - t->smoothCenterY) * scaledH) / (slackY * 0.5), -1.0, 1.0)
        : 0.0;

    *outZoom = effZoom;
    *outPanX = effPanX;
    *outPanY = effPanY;
}

@interface KnPipelineImpl : NSObject {
    os_unfair_lock _configLock;
    KnPipelineConfig *_config;

    CIContext *_ciContext;

    dispatch_queue_t _segQueue;
    atomic_bool _segBusy;
    atomic_bool _destroyed;
    os_unfair_lock _maskLock;
    uint64_t _segEpoch;
    CVPixelBufferRef _latestMask;
    uint64_t _segRuns;
    double _lastSegMs;
    double _maxSegMs;

    dispatch_queue_t _faceQueue;
    atomic_bool _faceBusy;
    os_unfair_lock _faceLock;
    uint64_t _faceEpoch;
    KnFaceTracker _tracker;
    uint64_t _faceRuns;
    double _lastFaceMs;
    double _maxFaceMs;
    double _lastEffZoom;
    double _lastEffPanX;
    double _lastEffPanY;

    os_unfair_lock _cacheLock;
    NSMutableDictionary<NSString *, KnLutCacheEntry *> *_lutCache;
    NSMutableDictionary<NSString *, KnImageCacheEntry *> *_imageCache;
}
- (BOOL)configureWithJSON:(const char *)jsonUTF8;
- (BOOL)renderFrom:(CVPixelBufferRef)src to:(CVPixelBufferRef)dst;
- (void)readStats:(KnPipelineStats *)outStats;
- (void)shutdown;
@end

static NSDate *kn_file_mtime_if_valid(NSString *expandedPath) {
    if (!expandedPath.length) return nil;
    NSError *err = nil;
    NSDictionary<NSFileAttributeKey, id> *attrs =
        [NSFileManager.defaultManager attributesOfItemAtPath:expandedPath error:&err];
    if (!attrs || err) return nil;
    NSString *type = attrs[NSFileType];
    if (![type isEqualToString:NSFileTypeRegular]) return nil;
    unsigned long long size = [attrs[NSFileSize] unsignedLongLongValue];
    if (size == 0 || size > kKnMaxFileSize) return nil;
    NSDate *mtime = attrs[NSFileModificationDate];
    return mtime ? mtime : [NSDate distantPast];
}

static CIImage *kn_apply_geometry(CIImage *img, CGFloat dstW, CGFloat dstH,
                                  double zoomVal, double panXVal, double panYVal, BOOL mirror) {
    if (!img) return nil;
    CGRect ext = img.extent;
    if (CGRectIsEmpty(ext) || CGRectIsInfinite(ext)) return nil;
    if (ext.origin.x != 0.0 || ext.origin.y != 0.0) {
        img = [img imageByApplyingTransform:CGAffineTransformMakeTranslation(-ext.origin.x, -ext.origin.y)];
    }

    CGFloat srcW = ext.size.width;
    CGFloat srcH = ext.size.height;
    if (srcW <= 0.0 || srcH <= 0.0) return nil;

    CGFloat zoom = (CGFloat)kn_clamp(zoomVal, 1.0, 4.0);
    CGFloat baseScale = MAX(dstW / srcW, dstH / srcH);
    CGFloat totalScale = baseScale * zoom;

    CGFloat scaledW = srcW * totalScale;
    CGFloat scaledH = srcH * totalScale;
    CGFloat slackX = MAX(0.0, scaledW - dstW);
    CGFloat slackY = MAX(0.0, scaledH - dstH);

    CGFloat panX = (CGFloat)kn_clamp(panXVal, -1.0, 1.0);
    CGFloat panY = (CGFloat)kn_clamp(panYVal, -1.0, 1.0);

    CGFloat tx = (CGFloat)kn_clamp((double)(-slackX * 0.5 - panX * (slackX * 0.5)), -(double)slackX, 0.0);
    CGFloat ty = (CGFloat)kn_clamp((double)(-slackY * 0.5 + panY * (slackY * 0.5)), -(double)slackY, 0.0);

    CGAffineTransform xform = CGAffineTransformMakeTranslation(tx, ty);
    xform = CGAffineTransformScale(xform, totalScale, totalScale);

    CGRect dstRect = CGRectMake(0.0, 0.0, dstW, dstH);
    img = [[[img imageByClampingToExtent] imageByApplyingTransform:xform] imageByCroppingToRect:dstRect];

    if (mirror) {
        CGAffineTransform flip = CGAffineTransformMake(-1.0, 0.0, 0.0, 1.0, dstW, 0.0);
        img = [[[img imageByClampingToExtent] imageByApplyingTransform:flip] imageByCroppingToRect:dstRect];
    }
    return img;
}

static CIImage *kn_aspect_fill_crop(CIImage *img, CGFloat dstW, CGFloat dstH) {
    if (!img) return nil;
    CGRect ext = img.extent;
    if (CGRectIsEmpty(ext) || CGRectIsInfinite(ext)) return nil;
    if (ext.origin.x != 0.0 || ext.origin.y != 0.0) {
        img = [img imageByApplyingTransform:CGAffineTransformMakeTranslation(-ext.origin.x, -ext.origin.y)];
    }
    CGFloat srcW = ext.size.width;
    CGFloat srcH = ext.size.height;
    if (srcW <= 0.0 || srcH <= 0.0) return nil;

    CGFloat scale = MAX(dstW / srcW, dstH / srcH);
    CGFloat scaledW = srcW * scale;
    CGFloat scaledH = srcH * scale;
    CGFloat tx = -(scaledW - dstW) * 0.5;
    CGFloat ty = -(scaledH - dstH) * 0.5;

    CGAffineTransform t = CGAffineTransformMakeTranslation(tx, ty);
    t = CGAffineTransformScale(t, scale, scale);
    return [[img imageByApplyingTransform:t] imageByCroppingToRect:CGRectMake(0.0, 0.0, dstW, dstH)];
}

static CIImage *kn_fit_image(CIImage *ci, int targetW, int targetH, BOOL aspectFill) {
    if (!ci) return nil;
    CGRect ext = ci.extent;
    if (CGRectIsEmpty(ext) || ext.size.width <= 0.0 || ext.size.height <= 0.0) return nil;
    if (ext.origin.x != 0.0 || ext.origin.y != 0.0) {
        ci = [ci imageByApplyingTransform:CGAffineTransformMakeTranslation(-ext.origin.x, -ext.origin.y)];
    }

    if (targetH > 0 && aspectFill) {
        return kn_aspect_fill_crop(ci, (CGFloat)targetW, (CGFloat)targetH);
    }

    CGFloat dstW = (CGFloat)MAX(1, targetW);
    CGFloat dstH = (targetH > 0)
        ? (CGFloat)targetH
        : MAX(1.0, round(dstW * (ext.size.height / ext.size.width)));
    CGFloat sx = dstW / ext.size.width;
    CGFloat sy = dstH / ext.size.height;
    ci = [ci imageByApplyingTransform:CGAffineTransformMakeScale(sx, sy)];
    return [ci imageByCroppingToRect:CGRectMake(0.0, 0.0, dstW, dstH)];
}

static CIImage *kn_rasterize_svg_base(NSData *data, int maxDim) {
    NSImage *nsImg = [[NSImage alloc] initWithData:data];
    if (!nsImg) return nil;
    NSSize sz = nsImg.size;
    if (sz.width <= 0.0 || sz.height <= 0.0) return nil;

    CGFloat cap = (CGFloat)MAX(1, MIN(3840, maxDim));
    CGFloat scale = (sz.width >= sz.height) ? (cap / sz.width) : (cap / sz.height);
    size_t pxW = (size_t)MAX(1.0, round(sz.width * scale));
    size_t pxH = (size_t)MAX(1.0, round(sz.height * scale));

    CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    if (!cs) return nil;
    CGContextRef cgCtx = CGBitmapContextCreate(NULL, pxW, pxH, 8, pxW * 4, cs,
                                               (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(cs);
    if (!cgCtx) return nil;

    CGRect canvasRect = CGRectMake(0.0, 0.0, (CGFloat)pxW, (CGFloat)pxH);
    CGContextClearRect(cgCtx, canvasRect);

    NSGraphicsContext *gctx = [NSGraphicsContext graphicsContextWithCGContext:cgCtx flipped:NO];
    [NSGraphicsContext saveGraphicsState];
    [NSGraphicsContext setCurrentContext:gctx];
    gctx.imageInterpolation = NSImageInterpolationHigh;
    [nsImg drawInRect:canvasRect
             fromRect:NSZeroRect
            operation:NSCompositingOperationSourceOver
             fraction:1.0];
    [NSGraphicsContext restoreGraphicsState];

    CGImageRef cgImg = CGBitmapContextCreateImage(cgCtx);
    CGContextRelease(cgCtx);
    if (!cgImg) return nil;

    CIImage *ci = [CIImage imageWithCGImage:cgImg];
    CGImageRelease(cgImg);
    return ci;
}

static CIImage *kn_decode_raster_base(NSData *data) {
    CGImageSourceRef src = CGImageSourceCreateWithData((__bridge CFDataRef)data, NULL);
    if (!src) return nil;
    CGImageRef cgImg = CGImageSourceCreateImageAtIndex(src, 0, NULL);
    CFRelease(src);
    if (!cgImg) return nil;

    CIImage *ci = [CIImage imageWithCGImage:cgImg];
    CGImageRelease(cgImg);
    if (!ci) return nil;

    CGRect ext = ci.extent;
    if (CGRectIsEmpty(ext) || ext.size.width <= 0.0 || ext.size.height <= 0.0) return nil;
    if (ext.origin.x != 0.0 || ext.origin.y != 0.0) {
        ci = [ci imageByApplyingTransform:CGAffineTransformMakeTranslation(-ext.origin.x, -ext.origin.y)];
    }
    return ci;
}

@implementation KnPipelineImpl

- (instancetype)init {
    if (!(self = [super init])) return nil;
    _configLock = OS_UNFAIR_LOCK_INIT;
    _maskLock = OS_UNFAIR_LOCK_INIT;
    _faceLock = OS_UNFAIR_LOCK_INIT;
    _cacheLock = OS_UNFAIR_LOCK_INIT;
    _config = [KnPipelineConfig defaultConfig];
    _ciContext = [CIContext contextWithOptions:@{kCIContextCacheIntermediates: @NO}];
    if (!_ciContext) return nil;
    dispatch_queue_attr_t qosAttr =
        dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INITIATED, 0);
    _segQueue = dispatch_queue_create("knurl.vision.seg", qosAttr);
    _faceQueue = dispatch_queue_create("knurl.vision.face", qosAttr);
    atomic_init(&_segBusy, false);
    atomic_init(&_faceBusy, false);
    atomic_init(&_destroyed, false);
    _latestMask = NULL;
    _segEpoch = 0;
    _faceEpoch = 0;
    kn_face_tracker_reset(&_tracker, 1.0);
    _lastEffZoom = 1.0;
    _lastEffPanX = 0.0;
    _lastEffPanY = 0.0;
    _lutCache = [NSMutableDictionary dictionary];
    _imageCache = [NSMutableDictionary dictionary];
    return self;
}

- (void)shutdown {
    atomic_store(&_destroyed, true);
    if (_segQueue) {
        dispatch_sync(_segQueue, ^{});
    }
    if (_faceQueue) {
        dispatch_sync(_faceQueue, ^{});
    }
    os_unfair_lock_lock(&_maskLock);
    CVPixelBufferRef mask = _latestMask;
    _latestMask = NULL;
    os_unfair_lock_unlock(&_maskLock);
    if (mask) CVPixelBufferRelease(mask);
}

- (void)dealloc {
    CVPixelBufferRef mask = _latestMask;
    _latestMask = NULL;
    if (mask) CVPixelBufferRelease(mask);
}

- (BOOL)configureWithJSON:(const char *)jsonUTF8 {
    if (!jsonUTF8) return NO;
    @autoreleasepool {
        NSData *data = [NSData dataWithBytes:jsonUTF8 length:strlen(jsonUTF8)];
        NSError *err = nil;
        id obj = [NSJSONSerialization JSONObjectWithData:data options:0 error:&err];
        if (err || ![obj isKindOfClass:NSDictionary.class]) return NO;
        KnPipelineConfig *next = [KnPipelineConfig configFromDictionary:(NSDictionary *)obj];
        if (!next) return NO;

        os_unfair_lock_lock(&_configLock);
        KnFramingMode prevMode = _config ? _config.framingMode : KnFramingModeManual;
        _config = next;
        os_unfair_lock_unlock(&_configLock);

        if (next.bgMode == KnBgModeNone) {
            os_unfair_lock_lock(&_maskLock);
            _segEpoch++;
            CVPixelBufferRef oldMask = _latestMask;
            _latestMask = NULL;
            os_unfair_lock_unlock(&_maskLock);
            if (oldMask) CVPixelBufferRelease(oldMask);
        }

        if (next.framingMode == KnFramingModeManual) {
            os_unfair_lock_lock(&_faceLock);
            _faceEpoch++;
            kn_face_tracker_reset(&_tracker, next.zoom);
            os_unfair_lock_unlock(&_faceLock);
        } else if (prevMode == KnFramingModeManual) {
            os_unfair_lock_lock(&_faceLock);
            _faceEpoch++;
            kn_face_tracker_reset(&_tracker, next.framingMode == KnFramingModeFollow ? next.followZoom : 1.0);
            os_unfair_lock_unlock(&_faceLock);
        }
        return YES;
    }
}

- (KnLutCacheEntry *)loadLUTAtPath:(NSString *)rawPath {
    if (!rawPath.length) return nil;
    NSString *expanded = [rawPath stringByExpandingTildeInPath];
    NSDate *mtime = kn_file_mtime_if_valid(expanded);
    if (!mtime) return nil;

    os_unfair_lock_lock(&_cacheLock);
    KnLutCacheEntry *cached = _lutCache[expanded];
    os_unfair_lock_unlock(&_cacheLock);
    if (cached && [cached.mtime isEqualToDate:mtime]) {
        return cached;
    }

    NSData *fileData = [NSData dataWithContentsOfFile:expanded];
    if (!fileData || fileData.length == 0 || fileData.length > kKnMaxFileSize) return nil;

    int dim = 0;
    float *floats = kn_pipeline_parse_cube_lut((const char *)fileData.bytes, fileData.length, &dim);
    if (!floats || dim < 2) {
        free(floats);
        return nil;
    }

    size_t byteLen = (size_t)dim * (size_t)dim * (size_t)dim * 4 * sizeof(float);
    NSData *cubeData = [NSData dataWithBytesNoCopy:floats length:byteLen freeWhenDone:YES];

    KnLutCacheEntry *entry = [KnLutCacheEntry new];
    entry.mtime = mtime;
    entry.dim = dim;
    entry.data = cubeData;

    os_unfair_lock_lock(&_cacheLock);
    if (_lutCache.count >= kKnMaxCacheEntries) [_lutCache removeAllObjects];
    _lutCache[expanded] = entry;
    os_unfair_lock_unlock(&_cacheLock);

    return entry;
}

- (CIImage *)loadImageAtPath:(NSString *)rawPath
                     targetW:(int)targetW
                     targetH:(int)targetH
                  aspectFill:(BOOL)aspectFill {
    if (!rawPath.length || targetW <= 0) return nil;
    NSString *expanded = [rawPath stringByExpandingTildeInPath];
    NSDate *mtime = kn_file_mtime_if_valid(expanded);
    if (!mtime) return nil;

    BOOL isSVG = [[expanded.pathExtension lowercaseString] isEqualToString:@"svg"];
    int wantSvgDim = MIN(3840, MAX(1920, MAX(targetW, targetH)));

    os_unfair_lock_lock(&_cacheLock);
    KnImageCacheEntry *cached = _imageCache[expanded];
    os_unfair_lock_unlock(&_cacheLock);
    if (cached && [cached.mtime isEqualToDate:mtime] && (!isSVG || cached.svgMaxDim >= wantSvgDim)) {
        return kn_fit_image(cached.image, targetW, targetH, aspectFill);
    }

    NSData *fileData = [NSData dataWithContentsOfFile:expanded];
    if (!fileData || fileData.length == 0 || fileData.length > kKnMaxFileSize) return nil;

    CIImage *base = isSVG
        ? kn_rasterize_svg_base(fileData, wantSvgDim)
        : kn_decode_raster_base(fileData);
    if (!base) return nil;

    KnImageCacheEntry *entry = [KnImageCacheEntry new];
    entry.mtime = mtime;
    entry.image = base;
    entry.svgMaxDim = isSVG ? wantSvgDim : 0;

    os_unfair_lock_lock(&_cacheLock);
    if (_imageCache.count >= kKnMaxCacheEntries) [_imageCache removeAllObjects];
    _imageCache[expanded] = entry;
    os_unfair_lock_unlock(&_cacheLock);

    return kn_fit_image(base, targetW, targetH, aspectFill);
}

- (void)enqueueSegmentationForBuffer:(CVPixelBufferRef)src {
    bool expected = false;
    if (!atomic_compare_exchange_strong(&_segBusy, &expected, true)) return;
    os_unfair_lock_lock(&_maskLock);
    uint64_t epoch = _segEpoch;
    os_unfair_lock_unlock(&_maskLock);
    CVPixelBufferRetain(src);
    dispatch_async(_segQueue, ^{
        @autoreleasepool {
            if (!atomic_load(&self->_destroyed)) {
                uint64_t t0 = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
                VNGeneratePersonSegmentationRequest *req = [VNGeneratePersonSegmentationRequest new];
                req.qualityLevel = VNGeneratePersonSegmentationRequestQualityLevelBalanced;
                req.outputPixelFormat = kCVPixelFormatType_OneComponent8;
                VNImageRequestHandler *handler = [[VNImageRequestHandler alloc] initWithCVPixelBuffer:src options:@{}];
                NSError *err = nil;
                BOOL ok = [handler performRequests:@[req] error:&err];
                uint64_t t1 = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
                double ms = (double)(t1 - t0) * 1e-6;
                CVPixelBufferRef newMask = NULL;
                if (ok) {
                    VNPixelBufferObservation *obs = req.results.firstObject;
                    newMask = obs.pixelBuffer;
                    if (newMask) CVPixelBufferRetain(newMask);
                }
                CVPixelBufferRef oldMask = NULL;
                os_unfair_lock_lock(&self->_maskLock);
                if (epoch == self->_segEpoch && !atomic_load(&self->_destroyed)) {
                    self->_segRuns++;
                    self->_lastSegMs = ms;
                    if (ms > self->_maxSegMs) self->_maxSegMs = ms;
                    if (newMask) {
                        oldMask = self->_latestMask;
                        self->_latestMask = newMask;
                        newMask = NULL;
                    }
                }
                os_unfair_lock_unlock(&self->_maskLock);
                if (oldMask) CVPixelBufferRelease(oldMask);
                if (newMask) CVPixelBufferRelease(newMask);
            }
            CVPixelBufferRelease(src);
            atomic_store(&self->_segBusy, false);
        }
    });
}

- (void)enqueueFaceDetectionForBuffer:(CVPixelBufferRef)src {
    bool expected = false;
    if (!atomic_compare_exchange_strong(&_faceBusy, &expected, true)) return;
    os_unfair_lock_lock(&_faceLock);
    uint64_t epoch = _faceEpoch;
    os_unfair_lock_unlock(&_faceLock);
    CVPixelBufferRetain(src);
    dispatch_async(_faceQueue, ^{
        @autoreleasepool {
            if (!atomic_load(&self->_destroyed)) {
                uint64_t t0 = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
                VNDetectFaceRectanglesRequest *req = [VNDetectFaceRectanglesRequest new];
                VNImageRequestHandler *handler = [[VNImageRequestHandler alloc] initWithCVPixelBuffer:src options:@{}];
                NSError *err = nil;
                BOOL ok = [handler performRequests:@[req] error:&err];
                uint64_t t1 = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
                double ms = (double)(t1 - t0) * 1e-6;
                os_unfair_lock_lock(&self->_faceLock);
                if (epoch == self->_faceEpoch && !atomic_load(&self->_destroyed)) {
                    self->_faceRuns++;
                    self->_lastFaceMs = ms;
                    if (ms > self->_maxFaceMs) self->_maxFaceMs = ms;
                    if (ok) {
                        kn_face_tracker_ingest(&self->_tracker, req.results ?: @[], t1);
                    }
                }
                os_unfair_lock_unlock(&self->_faceLock);
            }
            CVPixelBufferRelease(src);
            atomic_store(&self->_faceBusy, false);
        }
    });
}

- (void)readStats:(KnPipelineStats *)outStats {
    if (!outStats) return;
    memset(outStats, 0, sizeof(*outStats));
    os_unfair_lock_lock(&_maskLock);
    outStats->seg_runs = _segRuns;
    outStats->last_seg_ms = _lastSegMs;
    outStats->max_seg_ms = _maxSegMs;
    os_unfair_lock_unlock(&_maskLock);
    os_unfair_lock_lock(&_faceLock);
    outStats->face_runs = _faceRuns;
    outStats->last_face_ms = _lastFaceMs;
    outStats->max_face_ms = _maxFaceMs;
    outStats->eff_zoom = _lastEffZoom;
    outStats->eff_pan_x = _lastEffPanX;
    outStats->eff_pan_y = _lastEffPanY;
    os_unfair_lock_unlock(&_faceLock);
}

- (BOOL)renderFrom:(CVPixelBufferRef)src to:(CVPixelBufferRef)dst {
    if (!src || !dst) return NO;
    size_t dstW = CVPixelBufferGetWidth(dst);
    size_t dstH = CVPixelBufferGetHeight(dst);
    if (dstW == 0 || dstH == 0) return NO;

    @autoreleasepool {
        os_unfair_lock_lock(&_configLock);
        KnPipelineConfig *cfg = _config;
        os_unfair_lock_unlock(&_configLock);
        if (!cfg) cfg = [KnPipelineConfig defaultConfig];

        CGFloat fW = (CGFloat)dstW;
        CGFloat fH = (CGFloat)dstH;
        CGRect dstRect = CGRectMake(0.0, 0.0, fW, fH);

        CIImage *srcImage = [CIImage imageWithCVPixelBuffer:src];
        CGRect srcExt = srcImage.extent;
        if (CGRectIsEmpty(srcExt) || srcExt.size.width <= 0.0 || srcExt.size.height <= 0.0) return NO;

        // Compute one effective (zoom, panX, panY) tuple per frame for both Stage 1 and Stage 2.
        double effZoom = cfg.zoom;
        double effPanX = cfg.mirror ? -cfg.panX : cfg.panX;
        double effPanY = cfg.panY;

        if (cfg.framingMode != KnFramingModeManual) {
            [self enqueueFaceDetectionForBuffer:src];
            uint64_t nowNs = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
            os_unfair_lock_lock(&_faceLock);
            kn_face_tracker_step(&_tracker, cfg.framingMode, cfg.followZoom,
                                 (double)srcExt.size.width, (double)srcExt.size.height,
                                 (double)fW, (double)fH, nowNs,
                                 &effZoom, &effPanX, &effPanY);
            _lastEffZoom = effZoom;
            _lastEffPanX = effPanX;
            _lastEffPanY = effPanY;
            os_unfair_lock_unlock(&_faceLock);
        } else {
            os_unfair_lock_lock(&_faceLock);
            _lastEffZoom = effZoom;
            _lastEffPanX = effPanX;
            _lastEffPanY = effPanY;
            os_unfair_lock_unlock(&_faceLock);
        }

        // Stage 1: Geometry
        CIImage *canvas = kn_apply_geometry(srcImage, fW, fH, effZoom, effPanX, effPanY, cfg.mirror);
        if (!canvas) return NO;

        // Stage 2: Background (uses exact same effective zoom, pan, and mirror as Stage 1)
        if (cfg.bgMode != KnBgModeNone) {
            [self enqueueSegmentationForBuffer:src];

            CVPixelBufferRef maskBuf = NULL;
            os_unfair_lock_lock(&_maskLock);
            if (_latestMask) maskBuf = CVPixelBufferRetain(_latestMask);
            os_unfair_lock_unlock(&_maskLock);

            if (maskBuf) {
                CIImage *maskImg = [CIImage imageWithCVPixelBuffer:maskBuf];
                CVPixelBufferRelease(maskBuf);
                // Vision's balanced matte is 4:3 covering the full src frame; stretch it
                // to srcImage's dimensions before applying aspect-fill crop, zoom, pan, and mirror.
                CGRect mExt = maskImg.extent;
                if (mExt.size.width > 0.0 && mExt.size.height > 0.0) {
                    if (mExt.origin.x != 0.0 || mExt.origin.y != 0.0) {
                        maskImg = [maskImg imageByApplyingTransform:
                                   CGAffineTransformMakeTranslation(-mExt.origin.x, -mExt.origin.y)];
                    }
                    maskImg = [[[maskImg imageByClampingToExtent]
                                imageByApplyingTransform:
                                CGAffineTransformMakeScale(srcExt.size.width / mExt.size.width,
                                                           srcExt.size.height / mExt.size.height)]
                               imageByCroppingToRect:CGRectMake(0.0, 0.0, srcExt.size.width, srcExt.size.height)];
                }
                maskImg = kn_apply_geometry(maskImg, fW, fH, effZoom, effPanX, effPanY, cfg.mirror);

                CIImage *bgImage = nil;
                if (cfg.bgMode == KnBgModeBlur) {
                    CGFloat smallW = MAX(1.0, round(fW * 0.25));
                    CGFloat smallH = MAX(1.0, round(fH * 0.25));
                    CIImage *small = [canvas imageByApplyingTransform:
                                      CGAffineTransformMakeScale(smallW / fW, smallH / fH)];
                    CGFloat radius = (CGFloat)kn_clamp(cfg.bgStrength, 1.0, 40.0) * (fH / 720.0) * 0.25;
                    CIFilter *blur = [CIFilter filterWithName:@"CIGaussianBlur"];
                    [blur setValue:[small imageByClampingToExtent] forKey:kCIInputImageKey];
                    [blur setValue:@(radius) forKey:kCIInputRadiusKey];
                    CIImage *blurredSmall = [blur.outputImage imageByCroppingToRect:CGRectMake(0.0, 0.0, smallW, smallH)];
                    if (blurredSmall) {
                        bgImage = [[blurredSmall imageByApplyingTransform:
                                    CGAffineTransformMakeScale(fW / smallW, fH / smallH)]
                                   imageByCroppingToRect:dstRect];
                    }
                } else if (cfg.bgMode == KnBgModeColor) {
                    CIColor *col = [CIColor colorWithRed:cfg.bgColorR green:cfg.bgColorG blue:cfg.bgColorB alpha:1.0];
                    bgImage = [[CIImage imageWithColor:col] imageByCroppingToRect:dstRect];
                } else if (cfg.bgMode == KnBgModeImage && cfg.bgPath.length > 0) {
                    bgImage = [self loadImageAtPath:cfg.bgPath targetW:(int)dstW targetH:(int)dstH aspectFill:YES];
                }

                if (bgImage && maskImg) {
                    CIFilter *blend = [CIFilter filterWithName:@"CIBlendWithMask"];
                    [blend setValue:canvas forKey:kCIInputImageKey];
                    [blend setValue:bgImage forKey:kCIInputBackgroundImageKey];
                    [blend setValue:maskImg forKey:kCIInputMaskImageKey];
                    if (blend.outputImage) {
                        canvas = [blend.outputImage imageByCroppingToRect:dstRect];
                    }
                }
            }
        }

        // Stage 3: Color adjustments + LUT (before overlays)
        if (fabs(cfg.temperature) > 1e-6 || fabs(cfg.tint) > 1e-6) {
            CIFilter *temp = [CIFilter filterWithName:@"CITemperatureAndTint"];
            [temp setValue:canvas forKey:kCIInputImageKey];
            [temp setValue:[CIVector vectorWithX:6500.0 Y:0.0] forKey:@"inputNeutral"];
            [temp setValue:[CIVector vectorWithX:(6500.0 + cfg.temperature) Y:cfg.tint] forKey:@"inputTargetNeutral"];
            if (temp.outputImage) canvas = temp.outputImage;
        }

        if (fabs(cfg.exposure) > 1e-6) {
            CIFilter *exp = [CIFilter filterWithName:@"CIExposureAdjust"];
            [exp setValue:canvas forKey:kCIInputImageKey];
            [exp setValue:@(cfg.exposure) forKey:kCIInputEVKey];
            if (exp.outputImage) canvas = exp.outputImage;
        }

        if (fabs(cfg.brightness) > 1e-6 || fabs(cfg.contrast - 1.0) > 1e-6 || fabs(cfg.saturation - 1.0) > 1e-6) {
            CIFilter *cc = [CIFilter filterWithName:@"CIColorControls"];
            [cc setValue:canvas forKey:kCIInputImageKey];
            [cc setValue:@(cfg.brightness) forKey:kCIInputBrightnessKey];
            [cc setValue:@(cfg.contrast) forKey:kCIInputContrastKey];
            [cc setValue:@(cfg.saturation) forKey:kCIInputSaturationKey];
            if (cc.outputImage) canvas = cc.outputImage;
        }

        if (fabs(cfg.hue) > 1e-6) {
            CIFilter *hue = [CIFilter filterWithName:@"CIHueAdjust"];
            [hue setValue:canvas forKey:kCIInputImageKey];
            [hue setValue:@(cfg.hue * M_PI / 180.0) forKey:kCIInputAngleKey];
            if (hue.outputImage) canvas = hue.outputImage;
        }

        if (cfg.sharpness > 1e-6) {
            CIFilter *sharp = [CIFilter filterWithName:@"CISharpenLuminance"];
            [sharp setValue:canvas forKey:kCIInputImageKey];
            [sharp setValue:@(cfg.sharpness) forKey:kCIInputSharpnessKey];
            if (sharp.outputImage) canvas = sharp.outputImage;
        }

        if (cfg.lutPath.length > 0 && cfg.lutIntensity > 1e-6) {
            KnLutCacheEntry *lut = [self loadLUTAtPath:cfg.lutPath];
            if (lut && lut.data && lut.dim >= 2) {
                CGColorSpaceRef srgb = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
                if (srgb) {
                    CIFilter *cube = [CIFilter filterWithName:@"CIColorCubeWithColorSpace"];
                    [cube setValue:canvas forKey:kCIInputImageKey];
                    [cube setValue:@(lut.dim) forKey:@"inputCubeDimension"];
                    [cube setValue:lut.data forKey:@"inputCubeData"];
                    [cube setValue:(__bridge id)srgb forKey:@"inputColorSpace"];
                    CIImage *lutImg = cube.outputImage;
                    CGColorSpaceRelease(srgb);

                    if (lutImg) {
                        if (cfg.lutIntensity < 1.0 - 1e-6) {
                            CIFilter *alpha = [CIFilter filterWithName:@"CIColorMatrix"];
                            [alpha setValue:lutImg forKey:kCIInputImageKey];
                            [alpha setValue:[CIVector vectorWithX:0.0 Y:0.0 Z:0.0 W:cfg.lutIntensity]
                                     forKey:@"inputAVector"];
                            if (alpha.outputImage) {
                                canvas = [alpha.outputImage imageByCompositingOverImage:canvas];
                            }
                        } else {
                            canvas = lutImg;
                        }
                    }
                }
            }
        }

        // Stage 4: Overlays (after mirror and color/LUT)
        for (KnOverlayConfig *ov in cfg.overlays) {
            if (ov.opacity <= 1e-6 || !ov.path.length) continue;

            CIImage *ovImg = nil;
            if (ov.scale <= 0.0) {
                ovImg = [self loadImageAtPath:ov.path targetW:(int)dstW targetH:(int)dstH aspectFill:YES];
            } else {
                CGFloat clampedScale = (CGFloat)kn_clamp(ov.scale, 0.01, 4.0);
                int targetW = (int)MAX(1.0, round(clampedScale * fW));
                ovImg = [self loadImageAtPath:ov.path targetW:targetW targetH:0 aspectFill:NO];
                if (ovImg) {
                    CGFloat ovH = ovImg.extent.size.height;
                    CGFloat ciX = (CGFloat)ov.x * fW;
                    CGFloat ciY = fH - ((CGFloat)ov.y * fH) - ovH;
                    ovImg = [ovImg imageByApplyingTransform:CGAffineTransformMakeTranslation(ciX, ciY)];
                }
            }

            if (!ovImg) continue;

            if (ov.opacity < 1.0 - 1e-6) {
                CIFilter *alpha = [CIFilter filterWithName:@"CIColorMatrix"];
                [alpha setValue:ovImg forKey:kCIInputImageKey];
                [alpha setValue:[CIVector vectorWithX:0.0 Y:0.0 Z:0.0 W:ov.opacity] forKey:@"inputAVector"];
                if (alpha.outputImage) ovImg = alpha.outputImage;
            }

            canvas = [ovImg imageByCompositingOverImage:canvas];
        }

        canvas = [canvas imageByCroppingToRect:dstRect];
        [_ciContext render:canvas toCVPixelBuffer:dst];
        return YES;
    }
}

@end

KnPipeline *kn_pipeline_create(void) {
    @autoreleasepool {
        KnPipelineImpl *impl = [KnPipelineImpl new];
        if (!impl) return NULL;
        return (KnPipeline *)(__bridge_retained void *)impl;
    }
}

void kn_pipeline_destroy(KnPipeline *pipe) {
    if (!pipe) return;
    @autoreleasepool {
        KnPipelineImpl *impl = (__bridge_transfer KnPipelineImpl *)(void *)pipe;
        [impl shutdown];
    }
}

bool kn_pipeline_configure(KnPipeline *pipe, const char *json_utf8) {
    if (!pipe || !json_utf8) return false;
    KnPipelineImpl *impl = (__bridge KnPipelineImpl *)(void *)pipe;
    return [impl configureWithJSON:json_utf8] ? true : false;
}

bool kn_pipeline_render(KnPipeline *pipe, CVPixelBufferRef src, CVPixelBufferRef dst) {
    if (!pipe || !src || !dst) return false;
    KnPipelineImpl *impl = (__bridge KnPipelineImpl *)(void *)pipe;
    return [impl renderFrom:src to:dst] ? true : false;
}

bool kn_pipeline_stats(KnPipeline *pipe, KnPipelineStats *out) {
    if (!pipe || !out) return false;
    KnPipelineImpl *impl = (__bridge KnPipelineImpl *)(void *)pipe;
    [impl readStats:out];
    return true;
}
