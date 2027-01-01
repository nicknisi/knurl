// Exercise the Linux converter and actual output writes with a memory file.
#undef NDEBUG
#include "../camera/linux.c"
#include <assert.h>

int main(void) {
    // Check the sysfs device number against a harmless real character device.
    char dir[] = "/tmp/knurl-video-XXXXXX";
    assert(mkdtemp(dir) && !chdir(dir) && !mkdir("null", 0700));
    struct stat st;
    assert(!stat("/dev/null", &st));
    FILE *number = fopen("null/dev", "w");
    assert(number);
    fprintf(number, "%u:%u\n", major(st.st_rdev), minor(st.st_rdev));
    assert(!fclose(number));
    int fd = open_node("./null");
    assert(fd >= 0);
    close(fd);
    number = fopen("null/dev", "w");
    assert(number);
    fprintf(number, "%u:%u\n", major(st.st_rdev), minor(st.st_rdev) + 1);
    assert(!fclose(number) && open_node("./null") == -1);
    assert(!unlink("null/dev") && !rmdir("null") && !chdir("/") && !rmdir(dir));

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
