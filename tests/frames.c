// Exercise the Linux converter and actual output writes with a memory file.
#undef NDEBUG
#include "../camera/linux.c"
#include <assert.h>

int main(void) {
    FILE *video = tmpfile();
    assert(video);
    output = fileno(video);
    uint8_t row[] = {32, 123, 32, 133, 48, 117, 48, 141};
    uint8_t sensor[32];
    for (unsigned i = 0; i < sizeof(sensor); i += sizeof(row)) memcpy(sensor + i, row, sizeof(row));
    source = (struct v4l2_pix_format){ .width = 4, .height = 4, .bytesperline = 8 };
    convert(sensor);
    assert(memcmp(picture, row, 4) == 0);
    assert(memcmp(picture + sizeof(picture) - 4, row + 4, 4) == 0);
    assert(blank());
    assert(lseek(output, 0, SEEK_SET) == 0);
    assert(read(output, picture, sizeof(picture)) == sizeof(picture));
    for (size_t i = 0; i < sizeof(picture); i += 2)
        assert(picture[i] == 16 && picture[i+1] == 128);
    fclose(video);
    puts("Camera conversion and black fallback passed");
}
