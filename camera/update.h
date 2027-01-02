#pragma once
#import <Foundation/Foundation.h>
#include <stdbool.h>
#include <stdint.h>

typedef NS_ENUM(NSInteger, KnUpdateStatus) {
    KnUpdateStatusError = -1,
    KnUpdateStatusUpToDate = 0,
    KnUpdateStatusAvailable = 1,
};

@interface KnUpdateInfo : NSObject
@property (nonatomic) KnUpdateStatus status;
@property (nonatomic, copy) NSString *currentVersion;
@property (nonatomic, copy) NSString *latestVersion;
@property (nonatomic, copy) NSString *releaseURL;
@property (nonatomic, copy) NSString *downloadURL;
@property (nonatomic, copy) NSString *checksumsURL;
@property (nonatomic, copy) NSString *expectedSHA256;
@property (nonatomic) BOOL canInstall;
@property (nonatomic, copy) NSString *message;
@end

NSString *kn_update_current_app_path(void);
NSInteger kn_update_version_compare(NSString *a, NSString *b, BOOL *validOut);
NSString *kn_update_parse_sha256sums(NSString *text, NSString *filename);
NSString *kn_update_sha256_file(NSString *path, NSString **errorOut);
BOOL kn_update_install_eligibility(NSString *appPath, NSString **teamOut, NSString **reasonOut);
KnUpdateInfo *kn_update_parse_release(NSData *jsonData, NSString *currentVersion, NSString *appPath);
BOOL kn_update_verify_bundle(NSString *stagedAppPath, NSString *expectedVersion,
                             NSString *expectedTeamID, NSString **errorOut);
BOOL kn_update_swap_bundle(NSString *destAppPath, NSString *stagedAppPath, NSString **errorOut);

KnUpdateInfo *kn_update_check_sync(NSString *appPath, NSString *currentVersion);
void kn_update_check(NSString *appPath, NSString *currentVersion, void (^done)(KnUpdateInfo *info));
BOOL kn_update_install_sync(NSString *appPath, KnUpdateInfo *info, NSString **errorOut);
void kn_update_install(NSString *appPath, KnUpdateInfo *info, void (^done)(BOOL ok, NSString *message));
int32_t kn_update_cli(bool install);
