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

float *kn_pipeline_parse_cube_lut(const char *text, size_t len, int *dim_out);

#endif
