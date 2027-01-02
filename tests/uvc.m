#import "../camera/uvc.h"
#include <assert.h>
#include <stdio.h>
#include <string.h>

static void test_parse_valid_descriptor(void) {
    // Elgato XU GUID: 23e49ed0-1178-4f31-ae52-d2fb8a8d3b48 (USB LE GUID layout)
    const uint8_t elgato_guid[16] = {
        0xd0, 0x9e, 0xe4, 0x23, 0x78, 0x11, 0x31, 0x4f,
        0xae, 0x52, 0xd2, 0xfb, 0x8a, 0x8d, 0x3b, 0x48
    };
    const uint8_t custom_guid[16] = {
        0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07, 0x08,
        0x09, 0x0a, 0x0b, 0x0c, 0x0d, 0x0e, 0x0f, 0x10
    };

    const uint8_t desc[] = {
        // Configuration descriptor (9 bytes)
        9, 0x02, 0x00, 0x00, 2, 1, 0, 0x80, 250,

        // Interface Association Descriptor (8 bytes)
        8, 0x0B, 2, 2, 0x0E, 0x03, 0x00, 0,

        // VideoControl Interface (bInterfaceNumber = 2, class = 0x0E, subclass = 0x01)
        9, 0x04, 2, 0, 1, 0x0E, 0x01, 0x00, 0,

        // CS_INTERFACE: VC_HEADER (13 bytes)
        13, 0x24, 0x01, 0x10, 0x01, 0x50, 0x00, 0x00, 0x6C, 0xDC, 0x02, 1, 3,

        // CS_INTERFACE: VC_INPUT_TERMINAL (ITT_CAMERA = 0x0201, id = 1, ctrl_size = 3, mask = 0x02022A)
        18, 0x24, 0x02, 1, 0x01, 0x02, 0, 0,
        0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
        3, 0x2A, 0x02, 0x02,

        // CS_INTERFACE: VC_PROCESSING_UNIT (id = 2, ctrl_size = 3, mask = 0x00145F)
        13, 0x24, 0x05, 2, 1, 0x00, 0x00,
        3, 0x5F, 0x14, 0x00, 0x00, 0x00,

        // CS_INTERFACE: VC_EXTENSION_UNIT #1 (Elgato, id = 4, num_controls = 8, nr_pins = 1, ctrl_size = 2, mask = 0x00FF)
        27, 0x24, 0x06, 4,
        0xd0, 0x9e, 0xe4, 0x23, 0x78, 0x11, 0x31, 0x4f,
        0xae, 0x52, 0xd2, 0xfb, 0x8a, 0x8d, 0x3b, 0x48,
        8, 1, 2, 2, 0xFF, 0x00, 0,

        // CS_INTERFACE: VC_EXTENSION_UNIT #2 (Custom, id = 7, num_controls = 4, nr_pins = 2, ctrl_size = 4, mask = 0x12345678)
        30, 0x24, 0x06, 7,
        0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07, 0x08,
        0x09, 0x0a, 0x0b, 0x0c, 0x0d, 0x0e, 0x0f, 0x10,
        4, 2, 2, 4, 4, 0x78, 0x56, 0x34, 0x12, 0,

        // CS_INTERFACE: VC_OUTPUT_TERMINAL (9 bytes)
        9, 0x24, 0x03, 3, 0x01, 0x01, 0, 7, 0,

        // VideoStreaming Interface (bInterfaceNumber = 3, class = 0x0E, subclass = 0x02)
        9, 0x04, 3, 0, 0, 0x0E, 0x02, 0x00, 0,

        // Fake CS_INTERFACE after VS interface (must NOT overwrite VC entities)
        11, 0x24, 0x05, 99, 1, 0x00, 0x00, 2, 0xFF, 0xFF, 0x00,
    };

    KnUvcTopology topo;
    memset(&topo, 0xAA, sizeof(topo));
    assert(kn_uvc_parse_config_descriptor(desc, sizeof(desc), &topo));

    assert(topo.vc_interface == 2);
    assert(topo.ct_id == 1);
    assert(topo.ct_controls == 0x02022Au);
    assert(topo.pu_id == 2);
    assert(topo.pu_controls == 0x00145Fu);
    assert(topo.xu_count == 2);

    assert(topo.xus[0].unit_id == 4);
    assert(topo.xus[0].num_controls == 8);
    assert(topo.xus[0].bm_controls == 0x00FFu);
    assert(memcmp(topo.xus[0].guid, elgato_guid, 16) == 0);

    assert(topo.xus[1].unit_id == 7);
    assert(topo.xus[1].num_controls == 4);
    assert(topo.xus[1].bm_controls == 0x12345678u);
    assert(memcmp(topo.xus[1].guid, custom_guid, 16) == 0);
}

static void test_parse_malformed_descriptors(void) {
    KnUvcTopology topo;

    assert(!kn_uvc_parse_config_descriptor(NULL, 10, &topo));
    assert(!kn_uvc_parse_config_descriptor((const uint8_t *)"\x02\x04", 2, NULL));

    const uint8_t empty[1] = {0};
    assert(!kn_uvc_parse_config_descriptor(empty, 0, &topo));
    assert(!kn_uvc_parse_config_descriptor(empty, 1, &topo));

    // bLength == 0 (must not infinite loop)
    const uint8_t zero_len[] = {0, 0x04, 0, 0};
    assert(!kn_uvc_parse_config_descriptor(zero_len, sizeof(zero_len), &topo));

    // bLength == 1
    const uint8_t one_len[] = {1, 0x04, 0, 0};
    assert(!kn_uvc_parse_config_descriptor(one_len, sizeof(one_len), &topo));

    // Truncated descriptor (bLength exceeds remaining bytes)
    const uint8_t truncated_iface[] = {9, 0x04, 0, 0, 0, 0x0E};
    assert(!kn_uvc_parse_config_descriptor(truncated_iface, sizeof(truncated_iface), &topo));

    // No VC interface (only VS interface)
    const uint8_t no_vc[] = {9, 0x04, 1, 0, 0, 0x0E, 0x02, 0, 0};
    assert(!kn_uvc_parse_config_descriptor(no_vc, sizeof(no_vc), &topo));

    // VC interface with neither CT nor PU
    const uint8_t vc_only[] = {9, 0x04, 0, 0, 0, 0x0E, 0x01, 0, 0};
    assert(!kn_uvc_parse_config_descriptor(vc_only, sizeof(vc_only), &topo));

    // Truncated CT (bControlSize exceeds bLength)
    const uint8_t bad_ct[] = {
        9, 0x04, 0, 0, 0, 0x0E, 0x01, 0, 0,
        16, 0x24, 0x02, 1, 0x01, 0x02, 0, 0, 0, 0, 0, 0, 0, 0, 4, 0x01,
    };
    assert(!kn_uvc_parse_config_descriptor(bad_ct, sizeof(bad_ct), &topo));

    // Truncated PU (bControlSize exceeds bLength)
    const uint8_t bad_pu[] = {
        9, 0x04, 0, 0, 0, 0x0E, 0x01, 0, 0,
        9, 0x24, 0x05, 2, 1, 0, 0, 3, 0x01,
    };
    assert(!kn_uvc_parse_config_descriptor(bad_pu, sizeof(bad_pu), &topo));

    // Truncated XU (22 + nr_pins >= bLength)
    const uint8_t bad_xu[] = {
        9, 0x04, 0, 0, 0, 0x0E, 0x01, 0, 0,
        10, 0x24, 0x05, 2, 1, 0, 0, 2, 0x01, 0x00,
        24, 0x24, 0x06, 4,
        0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
        1, 5, 0, 0,
    };
    assert(!kn_uvc_parse_config_descriptor(bad_xu, sizeof(bad_xu), &topo));

    // Non-camera input terminal ignored, valid PU still succeeds
    const uint8_t pu_only[] = {
        9, 0x04, 0, 0, 0, 0x0E, 0x01, 0, 0,
        8, 0x24, 0x02, 1, 0x01, 0x01, 0, 0,
        10, 0x24, 0x05, 2, 1, 0, 0, 2, 0x03, 0x00,
    };
    assert(kn_uvc_parse_config_descriptor(pu_only, sizeof(pu_only), &topo));
    assert(topo.ct_id == 0);
    assert(topo.pu_id == 2);
    assert(topo.pu_controls == 0x03u);
}

static void test_location_from_unique_id(void) {
    uint32_t loc = 0;

    assert(kn_uvc_location_from_unique_id("0x201100002e1a4c03", &loc));
    assert(loc == 0x20110000u);

    assert(kn_uvc_location_from_unique_id("0x1100002e1a4c03", &loc));
    assert(loc == 0x00110000u);

    assert(kn_uvc_location_from_unique_id("0X801000000FD90078", &loc));
    assert(loc == 0x80100000u);

    assert(kn_uvc_location_from_unique_id("0x1aabbccdd", &loc));
    assert(loc == 0x00000001u);

    // Built-in UUIDs and invalid strings
    assert(!kn_uvc_location_from_unique_id("E537B72D-8598-4CE1-B75F-413E825DE0D1", &loc));
    assert(!kn_uvc_location_from_unique_id("", &loc));
    assert(!kn_uvc_location_from_unique_id(NULL, &loc));
    assert(!kn_uvc_location_from_unique_id("0x201100002e1a4c03", NULL));
    assert(!kn_uvc_location_from_unique_id("0x2e1a4c03", &loc));
    assert(!kn_uvc_location_from_unique_id("0x1201100002e1a4c03", &loc));
    assert(!kn_uvc_location_from_unique_id("0x201100002e1a4c0g", &loc));
    assert(!kn_uvc_location_from_unique_id("0x2011000z2e1a4c03", &loc));
    assert(!kn_uvc_location_from_unique_id("201100002e1a4c03", &loc));
}

static void test_clamp_value(void) {
    // Unsigned range, step 1
    KnUvcRange u1 = {.supported = true, .is_signed = false, .min = 0, .max = 100, .step = 1};
    assert(kn_uvc_clamp_value(-10, &u1) == 0);
    assert(kn_uvc_clamp_value(0, &u1) == 0);
    assert(kn_uvc_clamp_value(42, &u1) == 42);
    assert(kn_uvc_clamp_value(100, &u1) == 100);
    assert(kn_uvc_clamp_value(250, &u1) == 100);

    // Signed range, step 1
    KnUvcRange s1 = {.supported = true, .is_signed = true, .min = -64, .max = 64, .step = 1};
    assert(kn_uvc_clamp_value(-100, &s1) == -64);
    assert(kn_uvc_clamp_value(-10, &s1) == -10);
    assert(kn_uvc_clamp_value(0, &s1) == 0);
    assert(kn_uvc_clamp_value(100, &s1) == 64);

    // Unsigned range with step snapping (white balance)
    KnUvcRange wb = {.supported = true, .is_signed = false, .min = 2800, .max = 6500, .step = 100};
    assert(kn_uvc_clamp_value(2000, &wb) == 2800);
    assert(kn_uvc_clamp_value(2849, &wb) == 2800);
    assert(kn_uvc_clamp_value(2850, &wb) == 2900);
    assert(kn_uvc_clamp_value(4320, &wb) == 4300);
    assert(kn_uvc_clamp_value(6460, &wb) == 6500);
    assert(kn_uvc_clamp_value(9000, &wb) == 6500);

    // Signed range with step snapping
    KnUvcRange ss = {.supported = true, .is_signed = true, .min = -100, .max = 100, .step = 15};
    assert(kn_uvc_clamp_value(-100, &ss) == -100);
    assert(kn_uvc_clamp_value(-93, &ss) == -100);
    assert(kn_uvc_clamp_value(-92, &ss) == -85);
    assert(kn_uvc_clamp_value(0, &ss) == 5);

    // Snapping near max still clamped to max
    KnUvcRange odd = {.supported = true, .is_signed = false, .min = 0, .max = 10, .step = 4};
    assert(kn_uvc_clamp_value(10, &odd) == 10);
    assert(kn_uvc_clamp_value(6, &odd) == 8);
    assert(kn_uvc_clamp_value(5, &odd) == 4);

    // Step 0 and NULL range
    KnUvcRange step0 = {.supported = true, .min = 10, .max = 20, .step = 0};
    assert(kn_uvc_clamp_value(15, &step0) == 15);
    assert(kn_uvc_clamp_value(5, &step0) == 10);
    assert(kn_uvc_clamp_value(77, NULL) == 77);
}

int main(void) {
    test_parse_valid_descriptor();
    test_parse_malformed_descriptors();
    test_location_from_unique_id();
    test_clamp_value();
    printf("uvc tests passed\n");
    return 0;
}
