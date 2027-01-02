#import "../camera/update.h"
#include <assert.h>
#include <stdio.h>
#include <unistd.h>

static NSString *makeAppBundle(NSString *dir, NSString *name, NSString *bundleID, NSString *version) {
    NSString *app = [dir stringByAppendingPathComponent:name];
    NSString *macos = [app stringByAppendingPathComponent:@"Contents/MacOS"];
    assert([NSFileManager.defaultManager createDirectoryAtPath:macos withIntermediateDirectories:YES attributes:nil error:nil]);
    NSDictionary *info = @{
        @"CFBundleName": @"Knurl",
        @"CFBundleExecutable": @"KnurlDesktop",
        @"CFBundleIdentifier": bundleID,
        @"CFBundlePackageType": @"APPL",
        @"CFBundleShortVersionString": version,
        @"CFBundleVersion": version,
    };
    NSString *plist = [app stringByAppendingPathComponent:@"Contents/Info.plist"];
    assert([info writeToFile:plist atomically:YES]);
    NSString *exe = [macos stringByAppendingPathComponent:@"KnurlDesktop"];
    assert([@"#!/bin/sh\nexit 0\n" writeToFile:exe atomically:YES encoding:NSUTF8StringEncoding error:nil]);
    assert([NSFileManager.defaultManager setAttributes:@{NSFilePosixPermissions: @0755} ofItemAtPath:exe error:nil]);
    return app;
}

int main(int argc, char **argv) {
    @autoreleasepool {
        assert(argc == 2);
        NSString *dir = [NSString stringWithUTF8String:argv[1]];

        // Version comparison
        BOOL valid = NO;
        assert(kn_update_version_compare(@"0.9.1", @"0.10.0", &valid) < 0 && valid);
        assert(kn_update_version_compare(@"v0.12.0", @"0.12.0", &valid) == 0 && valid);
        assert(kn_update_version_compare(@"0.12.1", @"0.12.0", &valid) > 0 && valid);
        assert(kn_update_version_compare(@"1.0.0", @"0.99.9", &valid) > 0 && valid);
        assert(kn_update_version_compare(@"0.12.0-rc.1", @"0.12.0", &valid) < 0 && valid);
        assert(kn_update_version_compare(@"0.12.0", @"0.12.0-rc.1", &valid) > 0 && valid);
        assert(kn_update_version_compare(@"bad", @"0.12.0", &valid) == 0 && !valid);
        assert(kn_update_version_compare(@"", @"0.12.0", &valid) == 0 && !valid);

        // SHA256SUMS parsing
        NSString *sums =
            @"310a7ab52245b42774816d21c973d508fd7d9459fc026fc9b1316436b528b8eb  Knurl.app.zip\n"
            @"452dc5498d315f1620b9e8345cd4d4a17a0295092a57b7d41e8f96882f6976ca *knurl-darwin-arm64.tar.gz\n"
            @"notahash  bad.zip\n";
        assert([[kn_update_parse_sha256sums(sums, @"Knurl.app.zip") lowercaseString]
                isEqualToString:@"310a7ab52245b42774816d21c973d508fd7d9459fc026fc9b1316436b528b8eb"]);
        assert([[kn_update_parse_sha256sums(sums, @"knurl-darwin-arm64.tar.gz") lowercaseString]
                isEqualToString:@"452dc5498d315f1620b9e8345cd4d4a17a0295092a57b7d41e8f96882f6976ca"]);
        assert(kn_update_parse_sha256sums(sums, @"bad.zip") == nil);
        assert(kn_update_parse_sha256sums(sums, @"missing.zip") == nil);

        // File SHA-256 hashing
        NSString *sampleFile = [dir stringByAppendingPathComponent:@"sample.txt"];
        assert([@"hello\n" writeToFile:sampleFile atomically:YES encoding:NSUTF8StringEncoding error:nil]);
        NSString *err = nil;
        NSString *digest = kn_update_sha256_file(sampleFile, &err);
        assert([digest isEqualToString:@"5891b5b522d5df086d0ff0b110fbd9d21bb4fc7163af34d08286a2e846f6be03"]);

        // Release JSON parsing against formula and local unsigned bundles
        NSString *formulaApp = makeAppBundle(dir, @"FormulaKnurl.app", @"com.github.nicknisi.knurl.desktop", @"0.12.0");
        NSString *unsignedApp = makeAppBundle(dir, @"LocalKnurl.app", @"com.github.nicknisi.knurl.camera", @"0.12.0");
        NSDictionary *release = @{
            @"tag_name": @"v0.13.0",
            @"html_url": @"https://github.com/nicknisi/knurl/releases/tag/v0.13.0",
            @"assets": @[
                @{
                    @"name": @"Knurl.app.zip",
                    @"browser_download_url": @"https://github.com/nicknisi/knurl/releases/download/v0.13.0/Knurl.app.zip",
                    @"digest": @"sha256:310a7ab52245b42774816d21c973d508fd7d9459fc026fc9b1316436b528b8eb",
                },
                @{
                    @"name": @"SHA256SUMS",
                    @"browser_download_url": @"https://github.com/nicknisi/knurl/releases/download/v0.13.0/SHA256SUMS",
                },
            ],
        };
        NSData *relData = [NSJSONSerialization dataWithJSONObject:release options:0 error:nil];

        // Up to date check (equal and newer running version)
        KnUpdateInfo *same = kn_update_parse_release(relData, @"0.13.0", unsignedApp);
        assert(same.status == KnUpdateStatusUpToDate && !same.canInstall);
        KnUpdateInfo *newerLocal = kn_update_parse_release(relData, @"0.14.0", unsignedApp);
        assert(newerLocal.status == KnUpdateStatusUpToDate && !newerLocal.canInstall);

        // Formula bundle reports update available, instructs brew upgrade, never overwrites Cellar
        KnUpdateInfo *fromFormula = kn_update_parse_release(relData, @"0.12.0", formulaApp);
        assert(fromFormula.status == KnUpdateStatusAvailable);
        assert(!fromFormula.canInstall);
        assert([fromFormula.latestVersion isEqualToString:@"0.13.0"]);
        assert([fromFormula.message containsString:@"brew upgrade"]);

        // Unsigned local bundle reports update available, refuses in-place unsigned overwrite
        KnUpdateInfo *fromLocal = kn_update_parse_release(relData, @"0.12.0", unsignedApp);
        assert(fromLocal.status == KnUpdateStatusAvailable);
        assert(!fromLocal.canInstall);
        assert([fromLocal.expectedSHA256 isEqualToString:@"310a7ab52245b42774816d21c973d508fd7d9459fc026fc9b1316436b528b8eb"]);
        assert([fromLocal.message containsString:@"Unsigned"]);

        // Untrusted URLs are rejected/sanitized
        NSDictionary *untrusted = @{
            @"tag_name": @"v0.13.0",
            @"html_url": @"https://evil.example/release",
            @"assets": @[
                @{
                    @"name": @"Knurl.app.zip",
                    @"browser_download_url": @"https://evil.example/Knurl.app.zip",
                    @"digest": @"sha256:310a7ab52245b42774816d21c973d508fd7d9459fc026fc9b1316436b528b8eb",
                },
            ],
        };
        NSData *untrustedData = [NSJSONSerialization dataWithJSONObject:untrusted options:0 error:nil];
        KnUpdateInfo *badUrls = kn_update_parse_release(untrustedData, @"0.12.0", unsignedApp);
        assert(badUrls.status == KnUpdateStatusAvailable);
        assert(!badUrls.canInstall && !badUrls.downloadURL.length);
        assert([badUrls.releaseURL hasPrefix:@"https://github.com/nicknisi/knurl/"]);

        // Malformed JSON produces error
        KnUpdateInfo *badJson = kn_update_parse_release([@"{" dataUsingEncoding:NSUTF8StringEncoding], @"0.12.0", unsignedApp);
        assert(badJson.status == KnUpdateStatusError);

        // Bundle verification rejects symlinks, wrong bundle ID, wrong version, and unsigned bundles
        NSString *symApp = [dir stringByAppendingPathComponent:@"SymKnurl.app"];
        assert(symlink(unsignedApp.fileSystemRepresentation, symApp.fileSystemRepresentation) == 0);
        assert(!kn_update_verify_bundle(symApp, @"0.12.0", @"TEAM123456", &err));
        assert(!kn_update_verify_bundle(formulaApp, @"0.12.0", @"TEAM123456", &err));
        assert(!kn_update_verify_bundle(unsignedApp, @"0.99.0", @"TEAM123456", &err));
        assert(!kn_update_verify_bundle(unsignedApp, @"0.12.0", @"TEAM123456", &err));

        // Atomic bundle swap replaces contents and removes staged copy
        NSString *destApp = makeAppBundle(dir, @"DestKnurl.app", @"com.github.nicknisi.knurl.camera", @"0.12.0");
        NSString *stagedApp = makeAppBundle(dir, @"StagedKnurl.app", @"com.github.nicknisi.knurl.camera", @"0.13.0");
        err = nil;
        assert(kn_update_swap_bundle(destApp, stagedApp, &err));
        NSDictionary *after = [NSDictionary dictionaryWithContentsOfFile:[destApp stringByAppendingPathComponent:@"Contents/Info.plist"]];
        assert([after[@"CFBundleShortVersionString"] isEqualToString:@"0.13.0"]);
        assert(![NSFileManager.defaultManager fileExistsAtPath:stagedApp]);

        puts("Updater version, checksum, release parsing, verification and swap checks passed");
    }
    return 0;
}
