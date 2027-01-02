#ifndef KNURL_PIPELINE_H
#define KNURL_PIPELINE_H

#include <CoreVideo/CoreVideo.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

typedef struct KnPipeline KnPipeline;

KnPipeline *kn_pipeline_create(void);
void kn_pipeline_destroy(KnPipeline *pipe);

bool kn_pipeline_configure(KnPipeline *pipe, const char *json_utf8);
bool kn_pipeline_render(KnPipeline *pipe, CVPixelBufferRef src, CVPixelBufferRef dst);
typedef struct {
    uint64_t face_runs;
    uint64_t seg_runs;
    double last_face_ms;
    double max_face_ms;
    double last_seg_ms;
    double max_seg_ms;
    double eff_zoom;
    double eff_pan_x;
    double eff_pan_y;
} KnPipelineStats;

bool kn_pipeline_stats(KnPipeline *pipe, KnPipelineStats *out);

float *kn_pipeline_parse_cube_lut(const char *text, size_t len, int *dim_out);

#endif
