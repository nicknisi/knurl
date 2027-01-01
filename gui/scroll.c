#include <stdbool.h>
#ifdef __APPLE__
#include <CoreFoundation/CoreFoundation.h>
#endif

bool kn_natural_scroll(void) {
#ifdef __APPLE__
    Boolean found = false;
    Boolean natural = CFPreferencesGetAppBooleanValue(CFSTR("com.apple.swipescrolldirection"),
                                                     kCFPreferencesCurrentApplication, &found);
    return !found || natural;
#else
    return false;
#endif
}
