#import "../camera/pipeline.h"

#import <CoreGraphics/CoreGraphics.h>
#import <Foundation/Foundation.h>
#import <ImageIO/ImageIO.h>
#include <assert.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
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

        kn_pipeline_destroy(pipe);

        [NSFileManager.defaultManager removeItemAtPath:tmpDir error:nil];
        printf("All pipeline tests passed!\n");
    }
    return 0;
}
