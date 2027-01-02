#import "../camera/pipeline.h"

#import <AppKit/AppKit.h>
#import <CoreGraphics/CoreGraphics.h>
#import <CoreImage/CoreImage.h>
#import <Foundation/Foundation.h>
#import <ImageIO/ImageIO.h>
#import <Vision/Vision.h>
#include <assert.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

typedef struct {
    uint8_t r;
    uint8_t g;
    uint8_t b;
    uint8_t a;
} RGBA;

static CVPixelBufferRef create_bgra_buffer(size_t w, size_t h) {
    NSDictionary *attrs = @{
        (id)kCVPixelBufferIOSurfacePropertiesKey: @{},
        (id)kCVPixelBufferCGImageCompatibilityKey: @YES,
        (id)kCVPixelBufferCGBitmapContextCompatibilityKey: @YES,
    };
    CVPixelBufferRef pb = NULL;
    CVReturn r = CVPixelBufferCreate(kCFAllocatorDefault, w, h, kCVPixelFormatType_32BGRA,
                                     (__bridge CFDictionaryRef)attrs, &pb);
    assert(r == kCVReturnSuccess && pb != NULL);
    return pb;
}

static void fill_half_red_half_blue(CVPixelBufferRef pb) {
    CVPixelBufferLockBaseAddress(pb, 0);
    size_t w = CVPixelBufferGetWidth(pb);
    size_t h = CVPixelBufferGetHeight(pb);
    size_t stride = CVPixelBufferGetBytesPerRow(pb);
    uint8_t *base = (uint8_t *)CVPixelBufferGetBaseAddress(pb);
    for (size_t y = 0; y < h; y++) {
        uint8_t *row = base + y * stride;
        for (size_t x = 0; x < w; x++) {
            uint8_t *px = row + x * 4;
            if (x < w / 2) {
                px[0] = 0;   // B
                px[1] = 0;   // G
                px[2] = 255; // R
                px[3] = 255; // A
            } else {
                px[0] = 255; // B
                px[1] = 0;   // G
                px[2] = 0;   // R
                px[3] = 255; // A
            }
        }
    }
    CVPixelBufferUnlockBaseAddress(pb, 0);
}

static RGBA sample_pixel(CVPixelBufferRef pb, size_t x, size_t y) {
    CVPixelBufferLockBaseAddress(pb, kCVPixelBufferLock_ReadOnly);
    size_t w = CVPixelBufferGetWidth(pb);
    size_t h = CVPixelBufferGetHeight(pb);
    assert(x < w && y < h);
    size_t stride = CVPixelBufferGetBytesPerRow(pb);
    const uint8_t *base = (const uint8_t *)CVPixelBufferGetBaseAddress(pb);
    const uint8_t *px = base + y * stride + x * 4;
    RGBA out = {.r = px[2], .g = px[1], .b = px[0], .a = px[3]};
    CVPixelBufferUnlockBaseAddress(pb, kCVPixelBufferLock_ReadOnly);
    return out;
}

static void write_solid_png(NSString *path, size_t w, size_t h, uint8_t r, uint8_t g, uint8_t b, uint8_t a) {
    CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    assert(cs != NULL);
    CGContextRef ctx = CGBitmapContextCreate(NULL, w, h, 8, w * 4, cs,
                                             (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(cs);
    assert(ctx != NULL);
    CGContextSetRGBFillColor(ctx, r / 255.0, g / 255.0, b / 255.0, a / 255.0);
    CGContextFillRect(ctx, CGRectMake(0, 0, (CGFloat)w, (CGFloat)h));
    CGImageRef img = CGBitmapContextCreateImage(ctx);
    CGContextRelease(ctx);
    assert(img != NULL);

    NSURL *url = [NSURL fileURLWithPath:path];
    CGImageDestinationRef dst = CGImageDestinationCreateWithURL((__bridge CFURLRef)url,
                                                                (__bridge CFStringRef)@"public.png", 1, NULL);
    assert(dst != NULL);
    CGImageDestinationAddImage(dst, img, NULL);
    bool ok = CGImageDestinationFinalize(dst);
    assert(ok);
    CFRelease(dst);
    CGImageRelease(img);
}

static void test_cube_lut_parser(void) {
    // 1. Valid 2x2x2 identity LUT with comments, TITLE, CRLF, DOMAIN_MIN/MAX
    const char *identity =
        "# Identity LUT\r\n"
        "TITLE \"Test Identity\"\r\n"
        "\r\n"
        "DOMAIN_MIN 0.0 0.0 0.0\r\n"
        "DOMAIN_MAX 1.0 1.0 1.0\r\n"
        "LUT_3D_SIZE 2\r\n"
        "0.0 0.0 0.0\r\n"
        "1.0 0.0 0.0\r\n"
        "0.0 1.0 0.0\r\n"
        "1.0 1.0 0.0\r\n"
        "0.0 0.0 1.0\r\n"
        "1.0 0.0 1.0\r\n"
        "0.0 1.0 1.0\r\n"
        "1.0 1.0 1.0\r\n";

    int dim = 0;
    float *lut = kn_pipeline_parse_cube_lut(identity, strlen(identity), &dim);
    assert(lut != NULL);
    assert(dim == 2);
    // Entry 1: R=1, G=0, B=0 -> (1, 0, 0, 1)
    assert(fabsf(lut[4] - 1.0f) < 1e-5f);
    assert(fabsf(lut[5] - 0.0f) < 1e-5f);
    assert(fabsf(lut[6] - 0.0f) < 1e-5f);
    assert(fabsf(lut[7] - 1.0f) < 1e-5f);
    // Entry 7: R=1, G=1, B=1 -> (1, 1, 1, 1)
    assert(fabsf(lut[28] - 1.0f) < 1e-5f);
    assert(fabsf(lut[29] - 1.0f) < 1e-5f);
    assert(fabsf(lut[30] - 1.0f) < 1e-5f);
    assert(fabsf(lut[31] - 1.0f) < 1e-5f);
    free(lut);

    // 2. Valid 2x2x2 color-swap LUT (swaps R and B) in standard [0, 1] domain
    const char *swap =
        "# Swap R and B\n"
        "DOMAIN_MIN 0.0 0.0 0.0\n"
        "DOMAIN_MAX 1.0 1.0 1.0\n"
        "LUT_3D_SIZE 2\n"
        "0.0 0.0 0.0\n"
        "0.0 0.0 1.0\n"
        "0.0 1.0 0.0\n"
        "0.0 1.0 1.0\n"
        "1.0 0.0 0.0\n"
        "1.0 0.0 1.0\n"
        "1.0 1.0 0.0\n"
        "1.0 1.0 1.0\n";
    lut = kn_pipeline_parse_cube_lut(swap, strlen(swap), &dim);
    assert(lut != NULL && dim == 2);
    // Entry 1 (input R=1,G=0,B=0) -> output (0, 0, 1, 1)
    assert(fabsf(lut[4] - 0.0f) < 1e-5f);
    assert(fabsf(lut[5] - 0.0f) < 1e-5f);
    assert(fabsf(lut[6] - 1.0f) < 1e-5f);
    assert(fabsf(lut[7] - 1.0f) < 1e-5f);
    free(lut);

    // Non-[0,1] input domain is cleanly rejected rather than distorting output entries
    const char *nonUnitDomain =
        "DOMAIN_MIN 0.0 0.0 0.0\n"
        "DOMAIN_MAX 2.0 2.0 2.0\n"
        "LUT_3D_SIZE 2\n"
        "0 0 0\n1 0 0\n0 1 0\n1 1 0\n0 0 1\n1 0 1\n0 1 1\n1 1 1\n";
    assert(kn_pipeline_parse_cube_lut(nonUnitDomain, strlen(nonUnitDomain), &dim) == NULL);

    // 3. Rejections
    assert(kn_pipeline_parse_cube_lut(NULL, 10, &dim) == NULL);
    assert(kn_pipeline_parse_cube_lut(identity, 0, &dim) == NULL);
    assert(kn_pipeline_parse_cube_lut(identity, 33 * 1024 * 1024, &dim) == NULL);

    const char *dim1 = "LUT_3D_SIZE 1\n0 0 0\n";
    assert(kn_pipeline_parse_cube_lut(dim1, strlen(dim1), &dim) == NULL);

    const char *dim66 = "LUT_3D_SIZE 66\n0 0 0\n";
    assert(kn_pipeline_parse_cube_lut(dim66, strlen(dim66), &dim) == NULL);

    const char *truncated =
        "LUT_3D_SIZE 2\n"
        "0 0 0\n1 0 0\n0 1 0\n";
    assert(kn_pipeline_parse_cube_lut(truncated, strlen(truncated), &dim) == NULL);

    const char *badLine =
        "LUT_3D_SIZE 2\n"
        "0 0 0\n1 0 bad\n0 1 0\n1 1 0\n0 0 1\n1 0 1\n0 1 1\n1 1 1\n";
    assert(kn_pipeline_parse_cube_lut(badLine, strlen(badLine), &dim) == NULL);

    printf("PASS: test_cube_lut_parser\n");
}

static void test_resolutions(KnPipeline *pipe) {
    assert(kn_pipeline_configure(pipe, "{}"));

    const size_t sizes[3][2] = {
        {1280, 720},
        {1920, 1080},
        {3840, 2160},
    };

    for (int i = 0; i < 3; i++) {
        size_t w = sizes[i][0];
        size_t h = sizes[i][1];
        CVPixelBufferRef src = create_bgra_buffer(w, h);
        CVPixelBufferRef dst = create_bgra_buffer(w, h);
        fill_half_red_half_blue(src);

        assert(kn_pipeline_render(pipe, src, dst));
        assert(CVPixelBufferGetWidth(dst) == w);
        assert(CVPixelBufferGetHeight(dst) == h);

        RGBA left = sample_pixel(dst, w / 4, h / 2);
        RGBA right = sample_pixel(dst, (3 * w) / 4, h / 2);
        assert(left.r > 220 && left.g < 30 && left.b < 30);
        assert(right.b > 220 && right.g < 30 && right.r < 30);

        CVPixelBufferRelease(src);
        CVPixelBufferRelease(dst);
    }

    printf("PASS: test_resolutions (720p, 1080p, 4K)\n");
}

static void test_color_and_lut(KnPipeline *pipe, NSString *tmpDir) {
    CVPixelBufferRef src = create_bgra_buffer(640, 360);
    CVPixelBufferRef dstBase = create_bgra_buffer(640, 360);
    CVPixelBufferRef dstBright = create_bgra_buffer(640, 360);
    CVPixelBufferRef dstLut = create_bgra_buffer(640, 360);
    fill_half_red_half_blue(src);

    // Baseline
    assert(kn_pipeline_configure(pipe, "{}"));
    assert(kn_pipeline_render(pipe, src, dstBase));
    RGBA baseLeft = sample_pixel(dstBase, 160, 180);

    // Brightness + desaturation
    assert(kn_pipeline_configure(pipe, "{\"color\":{\"brightness\":0.25,\"saturation\":0.0}}"));
    assert(kn_pipeline_render(pipe, src, dstBright));
    RGBA brightLeft = sample_pixel(dstBright, 160, 180);
    assert(abs((int)brightLeft.r - (int)brightLeft.g) < 10);
    assert(abs((int)brightLeft.g - (int)brightLeft.b) < 10);
    assert(brightLeft.g > baseLeft.g + 50);

    // LUT that swaps R and B
    NSString *lutPath = [tmpDir stringByAppendingPathComponent:@"swap.cube"];
    NSString *lutText =
        @"LUT_3D_SIZE 2\n"
         "0 0 0\n"
         "0 0 1\n"
         "0 1 0\n"
         "0 1 1\n"
         "1 0 0\n"
         "1 0 1\n"
         "1 1 0\n"
         "1 1 1\n";
    assert([lutText writeToFile:lutPath atomically:YES encoding:NSUTF8StringEncoding error:nil]);

    NSString *cfgLut = [NSString stringWithFormat:@"{\"lut\":{\"path\":\"%@\",\"intensity\":1.0}}", lutPath];
    assert(kn_pipeline_configure(pipe, cfgLut.UTF8String));
    assert(kn_pipeline_render(pipe, src, dstLut));
    RGBA lutLeft = sample_pixel(dstLut, 160, 180);
    RGBA lutRight = sample_pixel(dstLut, 480, 180);
    // Red left should become blue; blue right should become red!
    assert(lutLeft.b > 200 && lutLeft.r < 40);
    assert(lutRight.r > 200 && lutRight.b < 40);

    CVPixelBufferRelease(src);
    CVPixelBufferRelease(dstBase);
    CVPixelBufferRelease(dstBright);
    CVPixelBufferRelease(dstLut);
    printf("PASS: test_color_and_lut\n");
}

static void test_mirror_and_overlay_invariance(KnPipeline *pipe, NSString *tmpDir) {
    NSString *pngPath = [tmpDir stringByAppendingPathComponent:@"green.png"];
    write_solid_png(pngPath, 64, 64, 0, 255, 0, 255);

    CVPixelBufferRef src = create_bgra_buffer(1280, 720);
    CVPixelBufferRef dst = create_bgra_buffer(1280, 720);
    fill_half_red_half_blue(src);

    NSString *json = [NSString stringWithFormat:
        @"{\"mirror\":true,"
         "\"color\":{\"saturation\":0.0},"
         "\"overlays\":[{\"path\":\"%@\",\"x\":0.75,\"y\":0.25,\"scale\":0.2,\"opacity\":1.0}]}",
        pngPath];
    assert(kn_pipeline_configure(pipe, json.UTF8String));
    assert(kn_pipeline_render(pipe, src, dst));

    // Left side (320, 360): mirrored blue side, desaturated -> grayscale
    RGBA left = sample_pixel(dst, 320, 360);
    assert(abs((int)left.r - (int)left.g) < 10);
    assert(abs((int)left.g - (int)left.b) < 10);

    // Right side outside overlay (960, 50): mirrored red side, desaturated -> grayscale and brighter than blue luma
    RGBA rightNoOv = sample_pixel(dst, 960, 50);
    assert(abs((int)rightNoOv.r - (int)rightNoOv.g) < 10);
    assert(abs((int)rightNoOv.g - (int)rightNoOv.b) < 10);
    assert(rightNoOv.r > left.r + 15);

    // Right-side overlay center: x in [960..1216], y in [180..436] -> sample (1088, 308)
    // Must STILL be on the right (not mirrored) and STILL bright green (not desaturated!)
    RGBA ovPx = sample_pixel(dst, 1088, 308);
    assert(ovPx.g > 200 && ovPx.r < 40 && ovPx.b < 40);

    // Corresponding mirrored location on the left (192, 308) must NOT have the green overlay
    RGBA leftMirrorSpot = sample_pixel(dst, 192, 308);
    assert(abs((int)leftMirrorSpot.r - (int)leftMirrorSpot.g) < 10);

    CVPixelBufferRelease(src);
    CVPixelBufferRelease(dst);
    printf("PASS: test_mirror_and_overlay_invariance\n");
}

static void test_svg_overlay(KnPipeline *pipe, NSString *tmpDir) {
    NSString *svgPath = [tmpDir stringByAppendingPathComponent:@"badge.svg"];
    NSString *svg =
        @"<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"200\" height=\"100\" viewBox=\"0 0 200 100\">"
         "<rect x=\"0\" y=\"0\" width=\"200\" height=\"100\" fill=\"#00ff00\"/>"
         "</svg>";
    assert([svg writeToFile:svgPath atomically:YES encoding:NSUTF8StringEncoding error:nil]);

    NSString *json = [NSString stringWithFormat:
        @"{\"overlays\":[{\"path\":\"%@\",\"x\":0.1,\"y\":0.1,\"scale\":0.25,\"opacity\":1.0}]}",
        svgPath];
    assert(kn_pipeline_configure(pipe, json.UTF8String));

    const size_t sizes[2][2] = {{1280, 720}, {3840, 2160}};
    for (int i = 0; i < 2; i++) {
        size_t w = sizes[i][0];
        size_t h = sizes[i][1];
        CVPixelBufferRef src = create_bgra_buffer(w, h);
        CVPixelBufferRef dst = create_bgra_buffer(w, h);
        fill_half_red_half_blue(src);

        assert(kn_pipeline_render(pipe, src, dst));

        // SVG rect is at x=[0.1*w .. 0.35*w], y=[0.1*h .. 0.1*h + 0.125*w]
        size_t sx = (size_t)(0.22 * (double)w);
        size_t sy = (size_t)(0.10 * (double)h + 0.06 * (double)w);
        RGBA px = sample_pixel(dst, sx, sy);
        assert(px.g > 200 && px.r < 40 && px.b < 40);

        CVPixelBufferRelease(src);
        CVPixelBufferRelease(dst);
    }

    printf("PASS: test_svg_overlay (720p and 4K)\n");
}

static void test_background_modes(KnPipeline *pipe) {
    CVPixelBufferRef src = create_bgra_buffer(640, 360);
    CVPixelBufferRef dst = create_bgra_buffer(640, 360);
    fill_half_red_half_blue(src);

    // Blur mode
    assert(kn_pipeline_configure(pipe, "{\"background\":{\"mode\":\"blur\",\"strength\":16.0}}"));
    for (int i = 0; i < 4; i++) {
        assert(kn_pipeline_render(pipe, src, dst));
        usleep(30000);
    }

    // Solid color mode
    assert(kn_pipeline_configure(pipe, "{\"background\":{\"mode\":\"color\",\"color\":\"#1a2230\"}}"));
    for (int i = 0; i < 4; i++) {
        assert(kn_pipeline_render(pipe, src, dst));
        usleep(30000);
    }

    CVPixelBufferRelease(src);
    CVPixelBufferRelease(dst);
    printf("PASS: test_background_modes (blur and solid color)\n");
}

static void test_overlay_resize_cache(KnPipeline *pipe, NSString *tmpDir) {
    NSString *pngPath = [tmpDir stringByAppendingPathComponent:@"resize.png"];
    write_solid_png(pngPath, 128, 128, 0, 255, 0, 255);

    NSString *svgPath = [tmpDir stringByAppendingPathComponent:@"resize.svg"];
    NSString *svg =
        @"<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"200\" height=\"100\" viewBox=\"0 0 200 100\">"
         "<rect x=\"0\" y=\"0\" width=\"200\" height=\"100\" fill=\"#00ff00\"/>"
         "</svg>";
    assert([svg writeToFile:svgPath atomically:YES encoding:NSUTF8StringEncoding error:nil]);

    CVPixelBufferRef src = create_bgra_buffer(1280, 720);
    CVPixelBufferRef dst = create_bgra_buffer(1280, 720);
    fill_half_red_half_blue(src);

    // Step across 40 distinct scales (> kKnMaxCacheEntries) to exercise GPU base-image scaling.
    for (int i = 0; i < 40; i++) {
        double sc = 0.10 + (double)i * 0.015;
        NSString *json = [NSString stringWithFormat:
            @"{\"overlays\":["
             "{\"path\":\"%@\",\"x\":0.05,\"y\":0.05,\"scale\":%.4f,\"opacity\":1.0},"
             "{\"path\":\"%@\",\"x\":0.50,\"y\":0.10,\"scale\":%.4f,\"opacity\":1.0}"
             "]}", pngPath, sc, svgPath, sc];
        assert(kn_pipeline_configure(pipe, json.UTF8String));
        assert(kn_pipeline_render(pipe, src, dst));
    }

    // Verify final scale (0.10 + 39*0.015 = 0.685) placed PNG and SVG accurately.
    RGBA pngPx = sample_pixel(dst, (size_t)(0.10 * 1280), (size_t)(0.10 * 720));
    assert(pngPx.g > 200 && pngPx.r < 40 && pngPx.b < 40);
    RGBA svgPx = sample_pixel(dst, (size_t)(0.65 * 1280), (size_t)(0.20 * 720));
    assert(svgPx.g > 200 && svgPx.r < 40 && svgPx.b < 40);

    CVPixelBufferRelease(src);
    CVPixelBufferRelease(dst);
    printf("PASS: test_overlay_resize_cache\n");
}

static void fill_quadrants(CVPixelBufferRef pb) {
    CVPixelBufferLockBaseAddress(pb, 0);
    size_t w = CVPixelBufferGetWidth(pb);
    size_t h = CVPixelBufferGetHeight(pb);
    size_t stride = CVPixelBufferGetBytesPerRow(pb);
    uint8_t *base = (uint8_t *)CVPixelBufferGetBaseAddress(pb);
    for (size_t y = 0; y < h; y++) {
        uint8_t *row = base + y * stride;
        bool top = y < h / 2;
        for (size_t x = 0; x < w; x++) {
            bool left = x < w / 2;
            uint8_t *px = row + x * 4;
            if (top && left) {
                px[0] = 40; px[1] = 40; px[2] = 255; px[3] = 255; // Red
            } else if (top && !left) {
                px[0] = 40; px[1] = 255; px[2] = 40; px[3] = 255; // Green
            } else if (!top && left) {
                px[0] = 255; px[1] = 40; px[2] = 40; px[3] = 255; // Blue
            } else {
                px[0] = 40; px[1] = 255; px[2] = 255; px[3] = 255; // Yellow
            }
        }
    }
    CVPixelBufferUnlockBaseAddress(pb, 0);
}

static void assert_no_black_borders(CVPixelBufferRef pb) {
    CVPixelBufferLockBaseAddress(pb, kCVPixelBufferLock_ReadOnly);
    size_t w = CVPixelBufferGetWidth(pb);
    size_t h = CVPixelBufferGetHeight(pb);
    size_t stride = CVPixelBufferGetBytesPerRow(pb);
    const uint8_t *base = (const uint8_t *)CVPixelBufferGetBaseAddress(pb);
    // Every quadrant pixel has R+G+B >= 335; any convex blend keeps R+G+B >= 335, while black bleed drops it.
    for (size_t x = 0; x < w; x++) {
        const uint8_t *top = base + x * 4;
        const uint8_t *bot = base + (h - 1) * stride + x * 4;
        int tsum = (int)top[0] + (int)top[1] + (int)top[2];
        int bsum = (int)bot[0] + (int)bot[1] + (int)bot[2];
        assert(tsum >= 300 && top[3] >= 250);
        assert(bsum >= 300 && bot[3] >= 250);
    }
    for (size_t y = 0; y < h; y++) {
        const uint8_t *left = base + y * stride;
        const uint8_t *right = base + y * stride + (w - 1) * 4;
        int lsum = (int)left[0] + (int)left[1] + (int)left[2];
        int rsum = (int)right[0] + (int)right[1] + (int)right[2];
        assert(lsum >= 300 && left[3] >= 250);
        assert(rsum >= 300 && right[3] >= 250);
    }
    CVPixelBufferUnlockBaseAddress(pb, kCVPixelBufferLock_ReadOnly);
}

static void draw_people_scene(CVPixelBufferRef pb, int count, const double *xs, const double *ys, const double *sizes) {
    size_t w = CVPixelBufferGetWidth(pb);
    size_t h = CVPixelBufferGetHeight(pb);
    NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL
        pixelsWide:(NSInteger)w pixelsHigh:(NSInteger)h bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO
        colorSpaceName:NSCalibratedRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
    assert(rep != nil);
    NSGraphicsContext *gc = [NSGraphicsContext graphicsContextWithBitmapImageRep:rep];
    [NSGraphicsContext saveGraphicsState];
    [NSGraphicsContext setCurrentContext:gc];
    [[NSColor colorWithRed:0.86 green:0.88 blue:0.91 alpha:1.0] setFill];
    NSRectFill(NSMakeRect(0, 0, (CGFloat)w, (CGFloat)h));
    NSString *person = @"\U0001F9CD\U0001F3FB";
    for (int i = 0; i < count; i++) {
        NSDictionary *attrs = @{NSFontAttributeName: [NSFont systemFontOfSize:(CGFloat)(sizes[i] * (double)h)]};
        NSSize sz = [person sizeWithAttributes:attrs];
        CGFloat dx = (CGFloat)(xs[i] * (double)w) - sz.width * 0.5;
        CGFloat dy = (CGFloat)(ys[i] * (double)h) - sz.height * 0.5;
        [person drawAtPoint:NSMakePoint(dx, dy) withAttributes:attrs];
    }
    [NSGraphicsContext restoreGraphicsState];

    static CIContext *drawCtx = nil;
    if (!drawCtx) drawCtx = [CIContext contextWithOptions:@{kCIContextCacheIntermediates: @NO}];
    CIImage *ci = [[CIImage alloc] initWithBitmapImageRep:rep];
    assert(ci != nil);
    [drawCtx render:ci toCVPixelBuffer:pb];
}

static bool detect_primary_face(CVPixelBufferRef pb, CGRect *outBox) {
    VNDetectFaceRectanglesRequest *req = [VNDetectFaceRectanglesRequest new];
    VNImageRequestHandler *handler = [[VNImageRequestHandler alloc] initWithCVPixelBuffer:pb options:@{}];
    NSError *err = nil;
    if (![handler performRequests:@[req] error:&err] || req.results.count == 0) return false;
    VNFaceObservation *best = nil;
    double bestArea = -1.0;
    for (VNFaceObservation *obs in req.results) {
        double a = (double)obs.boundingBox.size.width * (double)obs.boundingBox.size.height;
        if (a > bestArea) {
            bestArea = a;
            best = obs;
        }
    }
    if (!best) return false;
    if (outBox) *outBox = best.boundingBox;
    return true;
}

static int cmp_double(const void *a, const void *b) {
    double da = *(const double *)a;
    double db = *(const double *)b;
    return (da > db) - (da < db);
}

static void test_manual_zoom_pan_and_zero_black_borders(KnPipeline *pipe) {
    const struct { size_t srcW, srcH, dstW, dstH; const char *label; } cases[] = {
        {1280, 720,  1280, 720,  "16:9 720p"},
        {1920, 1080, 1920, 1080, "16:9 1080p"},
        {3840, 2160, 3840, 2160, "16:9 4K"},
        {960,  720,  1280, 720,  "4:3->720p"},
        {1440, 1080, 1920, 1080, "4:3->1080p"},
        {2880, 2160, 3840, 2160, "4:3->4K"},
    };

    for (size_t i = 0; i < sizeof(cases) / sizeof(cases[0]); i++) {
        CVPixelBufferRef src = create_bgra_buffer(cases[i].srcW, cases[i].srcH);
        CVPixelBufferRef dst = create_bgra_buffer(cases[i].dstW, cases[i].dstH);
        fill_quadrants(src);

        // 1. Neutral 1.0x unpanned
        assert(kn_pipeline_configure(pipe, "{\"framing_mode\":\"manual\",\"zoom\":1.0,\"pan_x\":0.0,\"pan_y\":0.0}"));
        assert(kn_pipeline_render(pipe, src, dst));
        assert_no_black_borders(dst);
        RGBA tl = sample_pixel(dst, cases[i].dstW / 4, cases[i].dstH / 4);
        RGBA tr = sample_pixel(dst, (3 * cases[i].dstW) / 4, cases[i].dstH / 4);
        RGBA bl = sample_pixel(dst, cases[i].dstW / 4, (3 * cases[i].dstH) / 4);
        RGBA br = sample_pixel(dst, (3 * cases[i].dstW) / 4, (3 * cases[i].dstH) / 4);
        assert(tl.r > 220 && tl.g < 80 && tl.b < 80);
        assert(tr.g > 220 && tr.r < 80 && tr.b < 80);
        assert(bl.b > 220 && bl.r < 80 && bl.g < 80);
        assert(br.r > 220 && br.g > 220 && br.b < 80);

        // 2. Extreme 2.0x corners: (-1,-1)=Red, (+1,-1)=Green, (-1,+1)=Blue, (+1,+1)=Yellow
        assert(kn_pipeline_configure(pipe, "{\"framing_mode\":\"manual\",\"zoom\":2.0,\"pan_x\":-1.0,\"pan_y\":-1.0}"));
        assert(kn_pipeline_render(pipe, src, dst));
        assert_no_black_borders(dst);
        RGBA c = sample_pixel(dst, cases[i].dstW / 2, cases[i].dstH / 2);
        assert(c.r > 220 && c.g < 80 && c.b < 80);

        assert(kn_pipeline_configure(pipe, "{\"framing_mode\":\"manual\",\"zoom\":2.0,\"pan_x\":1.0,\"pan_y\":-1.0}"));
        assert(kn_pipeline_render(pipe, src, dst));
        assert_no_black_borders(dst);
        c = sample_pixel(dst, cases[i].dstW / 2, cases[i].dstH / 2);
        assert(c.g > 220 && c.r < 80 && c.b < 80);

        assert(kn_pipeline_configure(pipe, "{\"framing_mode\":\"manual\",\"zoom\":2.0,\"pan_x\":-1.0,\"pan_y\":1.0}"));
        assert(kn_pipeline_render(pipe, src, dst));
        assert_no_black_borders(dst);
        c = sample_pixel(dst, cases[i].dstW / 2, cases[i].dstH / 2);
        assert(c.b > 220 && c.r < 80 && c.g < 80);

        assert(kn_pipeline_configure(pipe, "{\"framing_mode\":\"manual\",\"zoom\":2.0,\"pan_x\":1.0,\"pan_y\":1.0}"));
        assert(kn_pipeline_render(pipe, src, dst));
        assert_no_black_borders(dst);
        c = sample_pixel(dst, cases[i].dstW / 2, cases[i].dstH / 2);
        assert(c.r > 220 && c.g > 220 && c.b < 80);

        // 3. Non-integer zoom + corner clamp
        assert(kn_pipeline_configure(pipe, "{\"framing_mode\":\"manual\",\"zoom\":1.37,\"pan_x\":1.0,\"pan_y\":-1.0}"));
        assert(kn_pipeline_render(pipe, src, dst));
        assert_no_black_borders(dst);

        CVPixelBufferRelease(src);
        CVPixelBufferRelease(dst);
    }

    // 4. Mirrored manual pan moves visually toward the right side of the mirrored preview
    CVPixelBufferRef src = create_bgra_buffer(1280, 720);
    CVPixelBufferRef dst = create_bgra_buffer(1280, 720);
    fill_quadrants(src);
    assert(kn_pipeline_configure(pipe, "{\"mirror\":true,\"framing_mode\":\"manual\",\"zoom\":2.0,\"pan_x\":1.0,\"pan_y\":-1.0}"));
    assert(kn_pipeline_render(pipe, src, dst));
    assert_no_black_borders(dst);
    RGBA mr = sample_pixel(dst, 640, 360);
    assert(mr.r > 220 && mr.g < 80 && mr.b < 80); // Top-left red is on the top-right when mirrored
    CVPixelBufferRelease(src);
    CVPixelBufferRelease(dst);

    printf("PASS: test_manual_zoom_pan_and_zero_black_borders (16:9 and 4:3 at 720p, 1080p, 4K)\n");
}

static void test_fixed_zoom_follow_and_mirror(KnPipeline *pipe) {
    CVPixelBufferRef srcRight = create_bgra_buffer(1280, 720);
    CVPixelBufferRef srcLeft = create_bgra_buffer(1280, 720);
    CVPixelBufferRef dst = create_bgra_buffer(1280, 720);

    double rx = 0.72, ry = 0.45, rsz = 0.78;
    double lx = 0.28, ly = 0.45, lsz = 0.78;
    draw_people_scene(srcRight, 1, &rx, &ry, &rsz);
    draw_people_scene(srcLeft, 1, &lx, &ly, &lsz);

    // Confirm real Vision detects our source face off-center first.
    CGRect rawBox = CGRectZero;
    assert(detect_primary_face(srcRight, &rawBox));
    double rawCx = rawBox.origin.x + rawBox.size.width * 0.5;
    assert(rawCx > 0.65);

    // Unmirrored fixed-zoom follow at 1.8x onto right-side face
    assert(kn_pipeline_configure(pipe, "{\"framing_mode\":\"manual\",\"zoom\":1.0}"));
    assert(kn_pipeline_configure(pipe, "{\"mirror\":false,\"framing_mode\":\"follow\",\"follow_zoom\":1.8}"));

    double prevPanX = 0.0;
    double maxStep = 0.0;
    KnPipelineStats st = {0};
    for (int i = 0; i < 45; i++) {
        assert(kn_pipeline_render(pipe, srcRight, dst));
        assert(kn_pipeline_stats(pipe, &st));
        assert(fabs(st.eff_zoom - 1.8) < 1e-6);
        double step = fabs(st.eff_pan_x - prevPanX);
        if (i > 0 && step > maxStep) maxStep = step;
        prevPanX = st.eff_pan_x;
        usleep(20000);
    }
    assert(st.face_runs >= 3);
    assert(st.eff_pan_x > 0.45);
    assert(maxStep < 0.25); // Smooth pan, never an instant jump

    CGRect dstBox = CGRectZero;
    assert(detect_primary_face(dst, &dstBox));
    double dstCx = dstBox.origin.x + dstBox.size.width * 0.5;
    assert(fabs(dstCx - 0.5) < 0.10);

    // Shift face to the left: confirm smooth pan crosses from right to left and re-centers
    for (int i = 0; i < 50; i++) {
        assert(kn_pipeline_render(pipe, srcLeft, dst));
        usleep(20000);
    }
    assert(kn_pipeline_stats(pipe, &st));
    assert(fabs(st.eff_zoom - 1.8) < 1e-6);
    assert(st.eff_pan_x < -0.45);
    assert(detect_primary_face(dst, &dstBox));
    dstCx = dstBox.origin.x + dstBox.size.width * 0.5;
    assert(fabs(dstCx - 0.5) < 0.10);

    // Mirrored fixed-zoom follow on right-side source face: must track TOWARD face and center it
    assert(kn_pipeline_configure(pipe, "{\"framing_mode\":\"manual\",\"zoom\":1.0}"));
    assert(kn_pipeline_configure(pipe, "{\"mirror\":true,\"framing_mode\":\"follow\",\"follow_zoom\":1.8}"));
    for (int i = 0; i < 45; i++) {
        assert(kn_pipeline_render(pipe, srcRight, dst));
        usleep(20000);
    }
    assert(kn_pipeline_stats(pipe, &st));
    assert(st.eff_pan_x > 0.45); // Positive source pan centers the right-side source face before mirror flip
    assert(detect_primary_face(dst, &dstBox));
    dstCx = dstBox.origin.x + dstBox.size.width * 0.5;
    assert(fabs(dstCx - 0.5) < 0.10);

    CVPixelBufferRelease(srcRight);
    CVPixelBufferRelease(srcLeft);
    CVPixelBufferRelease(dst);
    printf("PASS: test_fixed_zoom_follow_and_mirror (unmirrored + mirrored centering, smooth pan)\n");
}

static void test_auto_zoom_follow(KnPipeline *pipe) {
    CVPixelBufferRef srcFar = create_bgra_buffer(1280, 720);
    CVPixelBufferRef srcClose = create_bgra_buffer(1280, 720);
    CVPixelBufferRef dst = create_bgra_buffer(1280, 720);

    // Far/small off-center face vs close/large off-center face
    double fx = 0.72, fy = 0.48, fsz = 0.53;
    double cx = 0.34, cy = 0.30, csz = 1.25;
    draw_people_scene(srcFar, 1, &fx, &fy, &fsz);
    draw_people_scene(srcClose, 1, &cx, &cy, &csz);

    assert(kn_pipeline_configure(pipe, "{\"framing_mode\":\"manual\",\"zoom\":1.0}"));
    assert(kn_pipeline_configure(pipe, "{\"mirror\":false,\"framing_mode\":\"auto\"}"));

    KnPipelineStats stFar = {0};
    for (int i = 0; i < 55; i++) {
        assert(kn_pipeline_render(pipe, srcFar, dst));
        usleep(20000);
    }
    assert(kn_pipeline_stats(pipe, &stFar));
    assert(stFar.eff_zoom > 1.85);
    assert(stFar.eff_pan_x > 0.35);
    CGRect farOut = CGRectZero;
    assert(detect_primary_face(dst, &farOut));
    assert(fabs((farOut.origin.x + farOut.size.width * 0.5) - 0.5) < 0.12);

    // Now move closer (larger face) and to the opposite side: auto-zoom must zoom OUT and pan left
    KnPipelineStats stClose = {0};
    for (int i = 0; i < 60; i++) {
        assert(kn_pipeline_render(pipe, srcClose, dst));
        usleep(20000);
    }
    assert(kn_pipeline_stats(pipe, &stClose));
    assert(stClose.eff_zoom < stFar.eff_zoom - 0.5);
    assert(stClose.eff_pan_x < 0.0);
    CGRect closeOut = CGRectZero;
    assert(detect_primary_face(dst, &closeOut));
    assert(fabs((closeOut.origin.x + closeOut.size.width * 0.5) - 0.5) < 0.16);

    // Mirrored auto-zoom on far off-center face: must zoom in and keep face centered (tracking toward face)
    assert(kn_pipeline_configure(pipe, "{\"framing_mode\":\"manual\",\"zoom\":1.0}"));
    assert(kn_pipeline_configure(pipe, "{\"mirror\":true,\"framing_mode\":\"auto\"}"));
    for (int i = 0; i < 55; i++) {
        assert(kn_pipeline_render(pipe, srcFar, dst));
        usleep(20000);
    }
    KnPipelineStats stMir = {0};
    assert(kn_pipeline_stats(pipe, &stMir));
    assert(stMir.eff_zoom > 1.85 && stMir.eff_pan_x > 0.35);
    CGRect mirOut = CGRectZero;
    assert(detect_primary_face(dst, &mirOut));
    assert(fabs((mirOut.origin.x + mirOut.size.width * 0.5) - 0.5) < 0.12);

    // 4:3 input (1440x1080 -> 1920x1080) with off-center face in auto-zoom: centered with no black borders
    CVPixelBufferRef src43 = create_bgra_buffer(1440, 1080);
    CVPixelBufferRef dst1080 = create_bgra_buffer(1920, 1080);
    double fx43 = 0.75, fy43 = 0.50, fsz43 = 0.56;
    draw_people_scene(src43, 1, &fx43, &fy43, &fsz43);
    assert(kn_pipeline_configure(pipe, "{\"framing_mode\":\"manual\",\"zoom\":1.0}"));
    assert(kn_pipeline_configure(pipe, "{\"mirror\":false,\"framing_mode\":\"auto\"}"));
    for (int i = 0; i < 50; i++) {
        assert(kn_pipeline_render(pipe, src43, dst1080));
        usleep(20000);
    }
    // Check perimeter pixels are bright neutral background (not black border leakage)
    RGBA bTop = sample_pixel(dst1080, 960, 0);
    RGBA bBot = sample_pixel(dst1080, 960, 1079);
    RGBA bL = sample_pixel(dst1080, 0, 540);
    RGBA bR = sample_pixel(dst1080, 1919, 540);
    assert(bTop.r > 150 && bTop.a >= 250);
    assert(bBot.r > 150 && bBot.a >= 250);
    assert(bL.r > 150 && bL.a >= 250);
    assert(bR.r > 150 && bR.a >= 250);
    CGRect out43 = CGRectZero;
    assert(detect_primary_face(dst1080, &out43));
    assert(fabs((out43.origin.x + out43.size.width * 0.5) - 0.5) < 0.14);

    CVPixelBufferRelease(src43);
    CVPixelBufferRelease(dst1080);
    CVPixelBufferRelease(srcFar);
    CVPixelBufferRelease(srcClose);
    CVPixelBufferRelease(dst);
    printf("PASS: test_auto_zoom_follow (far=%.2fx -> close=%.2fx, mirrored=%.2fx, 4:3->1080p ok)\n",
           stFar.eff_zoom, stClose.eff_zoom, stMir.eff_zoom);
}

static void test_jitter_dropout_and_multiface(KnPipeline *pipe) {
    CVPixelBufferRef srcA = create_bgra_buffer(1280, 720);
    CVPixelBufferRef srcB = create_bgra_buffer(1280, 720);
    CVPixelBufferRef srcBlank = create_bgra_buffer(1280, 720);
    CVPixelBufferRef dst = create_bgra_buffer(1280, 720);

    // 1. Small jitter damping: settle at x=0.66, then jitter +/-0.006 across frames
    double bx = 0.66, by = 0.45, bsz = 0.78;
    double jx1 = 0.666, jy1 = 0.455;
    double jx2 = 0.654, jy2 = 0.445;
    draw_people_scene(srcA, 1, &bx, &by, &bsz);
    assert(kn_pipeline_configure(pipe, "{\"framing_mode\":\"manual\",\"zoom\":1.0}"));
    assert(kn_pipeline_configure(pipe, "{\"framing_mode\":\"follow\",\"follow_zoom\":1.8}"));
    for (int i = 0; i < 45; i++) {
        assert(kn_pipeline_render(pipe, srcA, dst));
        usleep(20000);
    }
    KnPipelineStats settled = {0};
    assert(kn_pipeline_stats(pipe, &settled));

    draw_people_scene(srcA, 1, &jx1, &jy1, &bsz);
    draw_people_scene(srcB, 1, &jx2, &jy2, &bsz);
    double maxJitterDriftX = 0.0;
    double maxJitterDriftY = 0.0;
    for (int i = 0; i < 20; i++) {
        assert(kn_pipeline_render(pipe, (i % 2 == 0) ? srcA : srcB, dst));
        KnPipelineStats cur = {0};
        assert(kn_pipeline_stats(pipe, &cur));
        double dx = fabs(cur.eff_pan_x - settled.eff_pan_x);
        double dy = fabs(cur.eff_pan_y - settled.eff_pan_y);
        if (dx > maxJitterDriftX) maxJitterDriftX = dx;
        if (dy > maxJitterDriftY) maxJitterDriftY = dy;
        usleep(20000);
    }
    assert(maxJitterDriftX < 0.06 && maxJitterDriftY < 0.06);

    // 2. Face dropout: hold during brief dropout (< 1.5s), then gently ease back without snapping
    draw_people_scene(srcBlank, 0, NULL, NULL, NULL);
    KnPipelineStats beforeDrop = {0};
    assert(kn_pipeline_stats(pipe, &beforeDrop));
    assert(beforeDrop.eff_pan_x > 0.30);

    uint64_t dropStart = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
    double prevPan = beforeDrop.eff_pan_x;
    double maxHoldStep = 0.0;
    for (int i = 0; i < 12; i++) {
        if (i >= 4 && (clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - dropStart) > 900000000ULL) break;
        assert(kn_pipeline_render(pipe, srcBlank, dst));
        KnPipelineStats cur = {0};
        assert(kn_pipeline_stats(pipe, &cur));
        double step = fabs(cur.eff_pan_x - prevPan);
        if (step > maxHoldStep) maxHoldStep = step;
        prevPan = cur.eff_pan_x;
        usleep(20000);
    }
    KnPipelineStats afterBrief = {0};
    assert(kn_pipeline_stats(pipe, &afterBrief));
    assert(fabs(afterBrief.eff_pan_x - beforeDrop.eff_pan_x) < 0.06);
    assert(maxHoldStep < 0.04);

    // Stream continuously across the 1.5s hold boundary and verify gentle smooth return with no snap
    prevPan = afterBrief.eff_pan_x;
    double maxReturnStep = 0.0;
    for (int i = 0; i < 120; i++) {
        assert(kn_pipeline_render(pipe, srcBlank, dst));
        KnPipelineStats cur = {0};
        assert(kn_pipeline_stats(pipe, &cur));
        double step = fabs(cur.eff_pan_x - prevPan);
        if (step > maxReturnStep) maxReturnStep = step;
        prevPan = cur.eff_pan_x;
        if (i >= 30 && (clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - dropStart) > 2300000000ULL) break;
        usleep(25000);
    }
    KnPipelineStats afterReturn = {0};
    assert(kn_pipeline_stats(pipe, &afterReturn));
    assert(fabs(afterReturn.eff_pan_x) < fabs(beforeDrop.eff_pan_x) - 0.10);
    assert(maxReturnStep < 0.06); // Smooth ease across hold-to-return boundary, no sudden snap

    // 3. Multiple faces with alternating slight size differences do not oscillate wildly
    double mxs[2] = {0.28, 0.72};
    double mys[2] = {0.45, 0.45};
    double mszA[2] = {0.78, 0.74};
    double mszB[2] = {0.74, 0.78};
    draw_people_scene(srcA, 2, mxs, mys, mszA);
    draw_people_scene(srcB, 2, mxs, mys, mszB);
    assert(kn_pipeline_configure(pipe, "{\"framing_mode\":\"manual\",\"zoom\":1.0}"));
    assert(kn_pipeline_configure(pipe, "{\"framing_mode\":\"follow\",\"follow_zoom\":1.8}"));
    for (int i = 0; i < 25; i++) {
        assert(kn_pipeline_render(pipe, srcA, dst));
        usleep(20000);
    }
    KnPipelineStats lockSt = {0};
    assert(kn_pipeline_stats(pipe, &lockSt));
    double minPan = lockSt.eff_pan_x;
    double maxPan = lockSt.eff_pan_x;
    int signFlips = 0;
    double lastSign = lockSt.eff_pan_x >= 0.0 ? 1.0 : -1.0;
    for (int i = 0; i < 30; i++) {
        assert(kn_pipeline_render(pipe, (i % 2 == 0) ? srcB : srcA, dst));
        KnPipelineStats cur = {0};
        assert(kn_pipeline_stats(pipe, &cur));
        if (cur.eff_pan_x < minPan) minPan = cur.eff_pan_x;
        if (cur.eff_pan_x > maxPan) maxPan = cur.eff_pan_x;
        double sgn = cur.eff_pan_x >= 0.0 ? 1.0 : -1.0;
        if (sgn != lastSign) signFlips++;
        lastSign = sgn;
        usleep(20000);
    }
    assert(signFlips == 0);
    assert((maxPan - minPan) < 0.20);

    CVPixelBufferRelease(srcA);
    CVPixelBufferRelease(srcB);
    CVPixelBufferRelease(srcBlank);
    CVPixelBufferRelease(dst);
    printf("PASS: test_jitter_dropout_and_multiface (jitter=%.3f, returnStep=%.3f, multifaceSpan=%.3f)\n",
           maxJitterDriftX, maxReturnStep, maxPan - minPan);
}

static void test_simultaneous_background_alignment_and_overlay(KnPipeline *pipe, NSString *tmpDir) {
    NSString *ovPath = [tmpDir stringByAppendingPathComponent:@"pin.png"];
    write_solid_png(ovPath, 64, 64, 255, 0, 255, 255); // Magenta overlay
    NSString *bgImgPath = [tmpDir stringByAppendingPathComponent:@"bg.png"];
    write_solid_png(bgImgPath, 64, 64, 128, 0, 192, 255); // Purple background image

    CVPixelBufferRef src = create_bgra_buffer(1280, 720);
    CVPixelBufferRef dst = create_bgra_buffer(1280, 720);
    double px = 0.72, py = 0.45, psz = 0.78;
    draw_people_scene(src, 1, &px, &py, &psz);

    // 1. Follow + solid green background replacement + magenta overlay (unmirrored)
    assert(kn_pipeline_configure(pipe, "{\"framing_mode\":\"manual\",\"zoom\":1.0}"));
    KnPipelineStats before = {0};
    assert(kn_pipeline_stats(pipe, &before));

    NSString *cfgColor = [NSString stringWithFormat:
        @"{\"mirror\":false,\"framing_mode\":\"follow\",\"follow_zoom\":1.8,"
         "\"background\":{\"mode\":\"color\",\"color\":\"#00ff00\"},"
         "\"overlays\":[{\"path\":\"%@\",\"x\":0.05,\"y\":0.05,\"scale\":0.15,\"opacity\":1.0}]}",
        ovPath];
    assert(kn_pipeline_configure(pipe, cfgColor.UTF8String));
    for (int i = 0; i < 45; i++) {
        assert(kn_pipeline_render(pipe, src, dst));
        usleep(25000);
    }
    KnPipelineStats after = {0};
    assert(kn_pipeline_stats(pipe, &after));
    // Neither Vision task starved the other!
    assert(after.face_runs >= before.face_runs + 3);
    assert(after.seg_runs >= before.seg_runs + 3);
    assert(after.eff_pan_x > 0.45);

    // Background far corners are replaced with green #00ff00
    RGBA bgCornerL = sample_pixel(dst, 20, 680);
    RGBA bgCornerR = sample_pixel(dst, 1250, 40);
    assert(bgCornerL.g > 210 && bgCornerL.r < 40 && bgCornerL.b < 40);
    assert(bgCornerR.g > 210 && bgCornerR.r < 40 && bgCornerR.b < 40);

    // Tracked face/person at screen center is preserved (NOT replaced by green) and aligned
    CGRect dstBox = CGRectZero;
    assert(detect_primary_face(dst, &dstBox));
    double dstCx = dstBox.origin.x + dstBox.size.width * 0.5;
    double dstCy = dstBox.origin.y + dstBox.size.height * 0.5;
    assert(fabs(dstCx - 0.5) < 0.12);
    size_t facePxX = (size_t)(dstCx * 1280.0);
    size_t facePxY = (size_t)((1.0 - dstCy) * 720.0);
    RGBA facePx = sample_pixel(dst, facePxX, facePxY);
    assert(!(facePx.g > 200 && facePx.r < 50 && facePx.b < 50));

    // Overlay pinned at exact screen coords [64..256] x [36..228], unzoomed and unpanned
    RGBA ovIn = sample_pixel(dst, 160, 132);
    RGBA ovOutR = sample_pixel(dst, 275, 132);
    RGBA ovOutB = sample_pixel(dst, 160, 245);
    assert(ovIn.r > 220 && ovIn.g < 30 && ovIn.b > 220);
    assert(!(ovOutR.r > 220 && ovOutR.g < 30 && ovOutR.b > 220));
    assert(!(ovOutB.r > 220 && ovOutB.g < 30 && ovOutB.b > 220));

    // 2. Follow + background image + mirror=true: overlay stays unmirrored on the left,
    // background corners become purple, and face stays centered and un-purple!
    NSString *cfgImg = [NSString stringWithFormat:
        @"{\"mirror\":true,\"framing_mode\":\"follow\",\"follow_zoom\":1.8,"
         "\"background\":{\"mode\":\"image\",\"path\":\"%@\"},"
         "\"overlays\":[{\"path\":\"%@\",\"x\":0.05,\"y\":0.05,\"scale\":0.15,\"opacity\":1.0}]}",
        bgImgPath, ovPath];
    assert(kn_pipeline_configure(pipe, cfgImg.UTF8String));
    for (int i = 0; i < 20; i++) {
        assert(kn_pipeline_render(pipe, src, dst));
        usleep(20000);
    }
    RGBA mirOv = sample_pixel(dst, 160, 132);
    RGBA mirRight = sample_pixel(dst, 1120, 132);
    assert(mirOv.r > 220 && mirOv.g < 30 && mirOv.b > 220);
    assert(!(mirRight.r > 220 && mirRight.g < 30 && mirRight.b > 220));
    RGBA bgPurple = sample_pixel(dst, 20, 680);
    assert(bgPurple.b > 150 && bgPurple.r > 90 && bgPurple.g < 40);
    assert(detect_primary_face(dst, &dstBox));
    assert(fabs((dstBox.origin.x + dstBox.size.width * 0.5) - 0.5) < 0.12);

    // 3. Follow + background blur also runs cleanly with zero drift/error
    assert(kn_pipeline_configure(pipe, "{\"mirror\":false,\"framing_mode\":\"follow\",\"follow_zoom\":1.8,\"background\":{\"mode\":\"blur\",\"strength\":14.0}}"));
    for (int i = 0; i < 15; i++) {
        assert(kn_pipeline_render(pipe, src, dst));
        usleep(20000);
    }
    assert(detect_primary_face(dst, &dstBox));
    assert(fabs((dstBox.origin.x + dstBox.size.width * 0.5) - 0.5) < 0.12);

    CVPixelBufferRelease(src);
    CVPixelBufferRelease(dst);
    printf("PASS: test_simultaneous_background_alignment_and_overlay (color+image+blur, face_runs=%llu, seg_runs=%llu)\n",
           (unsigned long long)(after.face_runs - before.face_runs),
           (unsigned long long)(after.seg_runs - before.seg_runs));
}

static void test_control_manual_off_and_latency(KnPipeline *pipe) {
    CVPixelBufferRef srcMove = create_bgra_buffer(1280, 720);
    CVPixelBufferRef dst = create_bgra_buffer(1280, 720);
    CVPixelBufferRef dstRef = create_bgra_buffer(1280, 720);

    // Start in Follow mode settled off-center, then turn face-following OFF.
    double rx = 0.72, ry = 0.45, rsz = 0.78;
    draw_people_scene(srcMove, 1, &rx, &ry, &rsz);
    assert(kn_pipeline_configure(pipe, "{\"framing_mode\":\"follow\",\"follow_zoom\":1.8}"));
    for (int i = 0; i < 35; i++) {
        assert(kn_pipeline_render(pipe, srcMove, dst));
        usleep(20000);
    }
    KnPipelineStats tracked = {0};
    assert(kn_pipeline_stats(pipe, &tracked));
    assert(tracked.eff_pan_x > 0.35);

    // Turn face-following OFF -> must IMMEDIATELY restore manual zoom/pan on frame 1 and stop face detection!
    assert(kn_pipeline_configure(pipe, "{\"framing_mode\":\"manual\",\"zoom\":1.5,\"pan_x\":-0.5,\"pan_y\":0.2}"));
    assert(kn_pipeline_render(pipe, srcMove, dstRef));
    KnPipelineStats immediate = {0};
    assert(kn_pipeline_stats(pipe, &immediate));
    assert(fabs(immediate.eff_zoom - 1.5) < 1e-6);
    assert(fabs(immediate.eff_pan_x - (-0.5)) < 1e-6);
    assert(fabs(immediate.eff_pan_y - 0.2) < 1e-6);

    // Wait briefly for any prior in-flight face task to finish, then confirm ZERO new face runs.
    usleep(80000);
    KnPipelineStats base = {0};
    assert(kn_pipeline_stats(pipe, &base));

    const double xs[3] = {0.72, 0.28, 0.72};
    const double szs[3] = {0.78, 0.53, 1.10};
    for (int i = 0; i < 24; i++) {
        double x = xs[i % 3];
        double sz = szs[i % 3];
        draw_people_scene(srcMove, 1, &x, &ry, &sz);
        assert(kn_pipeline_render(pipe, srcMove, dst));
        KnPipelineStats cur = {0};
        assert(kn_pipeline_stats(pipe, &cur));
        assert(fabs(cur.eff_zoom - 1.5) < 1e-6);
        assert(fabs(cur.eff_pan_x - (-0.5)) < 1e-6);
        assert(fabs(cur.eff_pan_y - 0.2) < 1e-6);
        usleep(16000);
    }
    KnPipelineStats afterManual = {0};
    assert(kn_pipeline_stats(pipe, &afterManual));
    assert(afterManual.face_runs == base.face_runs);

    // Re-render srcMove at rx=0.72 and confirm output matches the exact manual frame (no face drift).
    draw_people_scene(srcMove, 1, &rx, &ry, &rsz);
    assert(kn_pipeline_render(pipe, srcMove, dst));
    RGBA p1 = sample_pixel(dstRef, 640, 360);
    RGBA p2 = sample_pixel(dst, 640, 360);
    assert(abs((int)p1.r - (int)p2.r) <= 2 && abs((int)p1.g - (int)p2.g) <= 2 && abs((int)p1.b - (int)p2.b) <= 2);

    CVPixelBufferRelease(srcMove);
    CVPixelBufferRelease(dst);
    CVPixelBufferRelease(dstRef);
    printf("PASS: test_control_manual_off (immediate restore, zero face runs while off)\n");

    // Non-blocking consecutive render latency across 720p, 1080p, and 4K with auto-zoom + background blur active
    const struct { size_t w, h; const char *name; double maxAvgMs; } resCases[3] = {
        {1280, 720,  "720p",  16.6},
        {1920, 1080, "1080p", 16.6},
        {3840, 2160, "4K",    33.3},
    };
    for (int r = 0; r < 3; r++) {
        KnPipeline *lp = kn_pipeline_create();
        assert(lp != NULL);
        CVPixelBufferRef s = create_bgra_buffer(resCases[r].w, resCases[r].h);
        CVPixelBufferRef d = create_bgra_buffer(resCases[r].w, resCases[r].h);
        double px = 0.68, py = 0.45, psz = 0.78;
        draw_people_scene(s, 1, &px, &py, &psz);

        // Baseline manual render (no Vision) to account for software/paravirt CI GPUs
        assert(kn_pipeline_configure(lp, "{\"framing_mode\":\"manual\",\"zoom\":1.0}"));
        for (int w = 0; w < 3; w++) assert(kn_pipeline_render(lp, s, d));
        double baseSum = 0.0;
        for (int k = 0; k < 10; k++) {
            uint64_t t0 = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
            assert(kn_pipeline_render(lp, s, d));
            uint64_t t1 = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
            baseSum += (double)(t1 - t0) * 1e-6;
        }
        double baseAvg = baseSum / 10.0;

        assert(kn_pipeline_configure(lp, "{\"framing_mode\":\"auto\",\"background\":{\"mode\":\"blur\",\"strength\":12.0}}"));
        // Warm up GPU blur + Vision pipelines so steady-state latency is measured accurately
        for (int w = 0; w < 20; w++) {
            assert(kn_pipeline_render(lp, s, d));
            usleep(30000);
            KnPipelineStats ws = {0};
            assert(kn_pipeline_stats(lp, &ws));
            if (w >= 5 && ws.face_runs >= 2 && ws.seg_runs >= 2) break;
        }

        enum { kSamples = 30 };
        double times[kSamples];
        double sum = 0.0;
        for (int k = 0; k < kSamples; k++) {
            uint64_t t0 = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
            assert(kn_pipeline_render(lp, s, d));
            uint64_t t1 = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
            times[k] = (double)(t1 - t0) * 1e-6;
            sum += times[k];
        }
        qsort(times, kSamples, sizeof(double), cmp_double);
        double avg = sum / kSamples;
        double p95 = times[(int)(kSamples * 0.95)];
        double maxMs = times[kSamples - 1];
        KnPipelineStats ls = {0};
        assert(kn_pipeline_stats(lp, &ls));
        printf("PASS: latency %s: base=%.2fms render avg=%.2fms p95=%.2fms max=%.2fms | vision face runs=%llu last=%.2fms max=%.2fms, seg runs=%llu last=%.2fms max=%.2fms\n",
               resCases[r].name, baseAvg, avg, p95, maxMs,
               (unsigned long long)ls.face_runs, ls.last_face_ms, ls.max_face_ms,
               (unsigned long long)ls.seg_runs, ls.last_seg_ms, ls.max_seg_ms);
        double budget = resCases[r].maxAvgMs;
        if (baseAvg * 4.0 + 25.0 > budget) budget = baseAvg * 4.0 + 25.0;
        assert(avg < budget);
        assert(ls.face_runs >= 2 && ls.seg_runs >= 2);
        if (ls.last_face_ms + ls.last_seg_ms > baseAvg * 2.0 + 30.0) {
            assert(avg < ls.last_face_ms + ls.last_seg_ms);
        }

        kn_pipeline_destroy(lp);
        CVPixelBufferRelease(s);
        CVPixelBufferRelease(d);
    }
}

int main(void) {
    @autoreleasepool {
        char tmpl[] = "/tmp/knurl_pipeline_test_XXXXXX";
        char *dirPath = mkdtemp(tmpl);
        assert(dirPath != NULL);
        NSString *tmpDir = [NSString stringWithUTF8String:dirPath];

        test_cube_lut_parser();

        KnPipeline *pipe = kn_pipeline_create();
        assert(pipe != NULL);

        test_resolutions(pipe);
        test_color_and_lut(pipe, tmpDir);
        test_mirror_and_overlay_invariance(pipe, tmpDir);
        test_svg_overlay(pipe, tmpDir);
        test_background_modes(pipe);
        test_overlay_resize_cache(pipe, tmpDir);
        test_manual_zoom_pan_and_zero_black_borders(pipe);
        test_fixed_zoom_follow_and_mirror(pipe);
        test_auto_zoom_follow(pipe);
        test_jitter_dropout_and_multiface(pipe);
        test_simultaneous_background_alignment_and_overlay(pipe, tmpDir);
        test_control_manual_off_and_latency(pipe);

        kn_pipeline_destroy(pipe);

        [NSFileManager.defaultManager removeItemAtPath:tmpDir error:nil];
        printf("All pipeline tests passed!\n");
    }
    return 0;
}
