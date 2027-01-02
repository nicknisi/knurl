#import "update.h"
#import <CommonCrypto/CommonDigest.h>
#import <Security/Security.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

static NSString *const kKnurlHostBundleID = @"com.github.nicknisi.knurl.camera";
static NSString *const kKnurlFormulaBundleID = @"com.github.nicknisi.knurl.desktop";
static NSString *const kKnurlReleaseAPI = @"https://api.github.com/repos/nicknisi/knurl/releases/latest";
static NSString *const kKnurlRepoPrefix = @"https://github.com/nicknisi/knurl/";
static NSString *const kKnurlDownloadPrefix = @"https://github.com/nicknisi/knurl/releases/download/";
static NSString *const kKnurlAppZipName = @"Knurl.app.zip";
static NSString *const kKnurlChecksumsName = @"SHA256SUMS";

static const uint64_t kMaxMetadataBytes = 1024ULL * 1024ULL;
static const uint64_t kMaxChecksumsBytes = 64ULL * 1024ULL;
static const uint64_t kMaxArchiveBytes = 100ULL * 1024ULL * 1024ULL;

@implementation KnUpdateInfo
@end

// Refuse HTTP downgrades during GitHub release asset redirects.
@interface KnHttpsOnlyDelegate : NSObject <NSURLSessionTaskDelegate>
@end

@implementation KnHttpsOnlyDelegate
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task
    willPerformHTTPRedirection:(NSHTTPURLResponse *)response
    newRequest:(NSURLRequest *)request
    completionHandler:(void (^)(NSURLRequest * _Nullable))completionHandler {
    (void)session; (void)task; (void)response;
    if ([request.URL.scheme.lowercaseString isEqualToString:@"https"]) {
        completionHandler(request);
    } else {
        completionHandler(nil);
    }
}
@end

static BOOL isValidHexSHA256(NSString *s) {
    if (![s isKindOfClass:NSString.class] || s.length != 64) return NO;
    for (NSUInteger i = 0; i < 64; ++i) {
        unichar c = [s characterAtIndex:i];
        BOOL hex = (c >= '0' && c <= '9') || (c >= 'a' && c <= 'f') || (c >= 'A' && c <= 'F');
        if (!hex) return NO;
    }
    return YES;
}

static NSString *stripLeadingV(NSString *s) {
    NSString *trimmed = [s stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (trimmed.length > 1 && ([trimmed hasPrefix:@"v"] || [trimmed hasPrefix:@"V"])) {
        return [trimmed substringFromIndex:1];
    }
    return trimmed;
}

static BOOL parseVersionParts(NSString *raw, NSArray<NSNumber *> **partsOut, NSString **preOut) {
    if (![raw isKindOfClass:NSString.class]) return NO;
    NSString *s = stripLeadingV(raw);
    if (!s.length) return NO;
    NSString *core = s;
    NSString *pre = @"";
    NSRange dash = [s rangeOfString:@"-"];
    if (dash.location != NSNotFound) {
        core = [s substringToIndex:dash.location];
        pre = [s substringFromIndex:dash.location + 1];
        if (!core.length || !pre.length) return NO;
    }
    NSArray<NSString *> *chunks = [core componentsSeparatedByString:@"."];
    if (!chunks.count || chunks.count > 4) return NO;
    NSMutableArray<NSNumber *> *nums = [NSMutableArray arrayWithCapacity:chunks.count];
    for (NSString *chunk in chunks) {
        if (!chunk.length || chunk.length > 9) return NO;
        unsigned long long v = 0;
        for (NSUInteger i = 0; i < chunk.length; ++i) {
            unichar c = [chunk characterAtIndex:i];
            if (c < '0' || c > '9') return NO;
            v = v * 10ULL + (unsigned long long)(c - '0');
        }
        [nums addObject:@(v)];
    }
    if (partsOut) *partsOut = nums;
    if (preOut) *preOut = pre;
    return YES;
}

NSInteger kn_update_version_compare(NSString *a, NSString *b, BOOL *validOut) {
    NSArray<NSNumber *> *pa = nil, *pb = nil;
    NSString *preA = @"", *preB = @"";
    BOOL ok = parseVersionParts(a, &pa, &preA) && parseVersionParts(b, &pb, &preB);
    if (validOut) *validOut = ok;
    if (!ok) return 0;
    NSUInteger n = MAX(pa.count, pb.count);
    for (NSUInteger i = 0; i < n; ++i) {
        unsigned long long va = i < pa.count ? pa[i].unsignedLongLongValue : 0;
        unsigned long long vb = i < pb.count ? pb[i].unsignedLongLongValue : 0;
        if (va < vb) return -1;
        if (va > vb) return 1;
    }
    if (!preA.length && !preB.length) return 0;
    if (!preA.length) return 1;
    if (!preB.length) return -1;
    NSComparisonResult cmp = [preA compare:preB options:NSNumericSearch];
    return cmp == NSOrderedAscending ? -1 : cmp == NSOrderedDescending ? 1 : 0;
}

NSString *kn_update_parse_sha256sums(NSString *text, NSString *filename) {
    if (![text isKindOfClass:NSString.class] || !filename.length) return nil;
    NSArray<NSString *> *lines = [text componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet];
    for (NSString *rawLine in lines) {
        NSString *line = [rawLine stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        if (line.length < 66) continue;
        NSString *hash = [line substringToIndex:64];
        if (!isValidHexSHA256(hash)) continue;
        unichar sep1 = [line characterAtIndex:64];
        unichar sep2 = [line characterAtIndex:65];
        if (sep1 != ' ' || (sep2 != ' ' && sep2 != '*')) continue;
        NSString *name = [line substringFromIndex:66];
        if ([name isEqualToString:filename]) {
            return hash.lowercaseString;
        }
    }
    return nil;
}

NSString *kn_update_sha256_file(NSString *path, NSString **errorOut) {
    FILE *f = fopen(path.fileSystemRepresentation, "rb");
    if (!f) {
        if (errorOut) *errorOut = @"Could not open downloaded archive for checksum verification.";
        return nil;
    }
    CC_SHA256_CTX ctx;
    CC_SHA256_Init(&ctx);
    uint8_t buf[32768];
    size_t n = 0;
    while ((n = fread(buf, 1, sizeof(buf), f)) > 0) {
        CC_SHA256_Update(&ctx, buf, (CC_LONG)n);
    }
    BOOL err = ferror(f) != 0;
    fclose(f);
    if (err) {
        if (errorOut) *errorOut = @"Failed reading downloaded archive for checksum verification.";
        return nil;
    }
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256_Final(digest, &ctx);
    NSMutableString *hex = [NSMutableString stringWithCapacity:CC_SHA256_DIGEST_LENGTH * 2];
    for (int i = 0; i < CC_SHA256_DIGEST_LENGTH; ++i) {
        [hex appendFormat:@"%02x", digest[i]];
    }
    return hex;
}

NSString *kn_update_current_app_path(void) {
    NSString *bundle = NSBundle.mainBundle.bundlePath;
    if ([bundle hasSuffix:@".app"]) return bundle;
    NSString *exe = NSProcessInfo.processInfo.arguments.firstObject;
    if (!exe.length) return nil;
    NSString *resolved = exe.stringByResolvingSymlinksInPath;
    NSString *macOS = resolved.stringByDeletingLastPathComponent;
    NSString *contents = macOS.stringByDeletingLastPathComponent;
    NSString *app = contents.stringByDeletingLastPathComponent;
    if ([macOS.lastPathComponent isEqualToString:@"MacOS"] &&
        [contents.lastPathComponent isEqualToString:@"Contents"] &&
        [app hasSuffix:@".app"]) {
        return app;
    }
    return nil;
}

static NSDictionary *readInfoPlist(NSString *appPath) {
    if (!appPath.length) return nil;
    NSString *plist = [appPath stringByAppendingPathComponent:@"Contents/Info.plist"];
    return [NSDictionary dictionaryWithContentsOfURL:[NSURL fileURLWithPath:plist] error:NULL];
}

static BOOL readCodeSigningInfo(NSString *appPath, BOOL validateStrict,
                                NSString **identOut, NSString **teamOut, NSString **errorOut) {
    NSURL *url = [NSURL fileURLWithPath:appPath];
    SecStaticCodeRef code = NULL;
    OSStatus st = SecStaticCodeCreateWithPath((__bridge CFURLRef)url, kSecCSDefaultFlags, &code);
    if (st != errSecSuccess || !code) {
        if (errorOut) *errorOut = @"Could not inspect the app code signature.";
        return NO;
    }
    if (validateStrict) {
        SecCSFlags flags = kSecCSCheckAllArchitectures | kSecCSCheckNestedCode;
        st = SecStaticCodeCheckValidity(code, flags, NULL);
        if (st != errSecSuccess) {
            CFRelease(code);
            if (errorOut) *errorOut = @"Downloaded app failed code signature verification.";
            return NO;
        }
    }
    CFDictionaryRef infoRef = NULL;
    st = SecCodeCopySigningInformation(code, kSecCSSigningInformation, &infoRef);
    CFRelease(code);
    if (st != errSecSuccess || !infoRef) {
        if (errorOut) *errorOut = @"Could not read signing identity from app bundle.";
        return NO;
    }
    NSDictionary *info = CFBridgingRelease(infoRef);
    NSString *ident = info[(__bridge NSString *)kSecCodeInfoIdentifier];
    NSString *team = info[(__bridge NSString *)kSecCodeInfoTeamIdentifier];
    if (identOut) *identOut = [ident isKindOfClass:NSString.class] ? ident : nil;
    if (teamOut) *teamOut = [team isKindOfClass:NSString.class] ? team : nil;
    return YES;
}

BOOL kn_update_install_eligibility(NSString *appPath, NSString **teamOut, NSString **reasonOut) {
    if (teamOut) *teamOut = nil;
    if (reasonOut) *reasonOut = nil;
    if (!appPath.length || ![appPath hasSuffix:@".app"]) {
        if (reasonOut) *reasonOut = @"Not running from Knurl.app. Update with your package manager or GitHub Releases.";
        return NO;
    }
    struct stat st;
    if (lstat(appPath.fileSystemRepresentation, &st) != 0 || !S_ISDIR(st.st_mode)) {
        if (reasonOut) *reasonOut = @"Installed Knurl.app bundle was not found.";
        return NO;
    }
    NSDictionary *plist = readInfoPlist(appPath);
    NSString *bundleID = plist[@"CFBundleIdentifier"];
    if ([bundleID isEqualToString:kKnurlFormulaBundleID]) {
        if (reasonOut) *reasonOut = @"Installed via Homebrew formula. Run: brew upgrade nicknisi/tap/knurl";
        return NO;
    }
    if (![bundleID isEqualToString:kKnurlHostBundleID]) {
        if (reasonOut) *reasonOut = @"Download the signed Knurl.app from GitHub Releases.";
        return NO;
    }
    NSString *sigIdent = nil, *team = nil, *sigErr = nil;
    if (!readCodeSigningInfo(appPath, NO, &sigIdent, &team, &sigErr) || !team.length) {
        if (reasonOut) *reasonOut = @"Unsigned local build. Download signed Knurl.app from GitHub Releases.";
        return NO;
    }
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *parent = appPath.stringByDeletingLastPathComponent;
    if (![fm isWritableFileAtPath:parent] || ![fm isWritableFileAtPath:appPath]) {
        if (reasonOut) *reasonOut = [NSString stringWithFormat:@"Cannot write to %@. Update with Homebrew or download from GitHub.", parent];
        return NO;
    }
    if (teamOut) *teamOut = team;
    return YES;
}

KnUpdateInfo *kn_update_parse_release(NSData *jsonData, NSString *currentVersion, NSString *appPath) {
    KnUpdateInfo *info = [KnUpdateInfo new];
    info.status = KnUpdateStatusError;
    NSString *cur = currentVersion.length ? stripLeadingV(currentVersion) : nil;
    if (!cur.length) {
        NSString *plistVer = readInfoPlist(appPath)[@"CFBundleShortVersionString"];
        cur = plistVer.length ? stripLeadingV(plistVer) : nil;
    }
    info.currentVersion = cur ?: @"";
    if (!cur.length) {
        info.message = @"Could not determine the running Knurl version.";
        return info;
    }
    if (!jsonData.length) {
        info.message = @"Empty response from GitHub Releases.";
        return info;
    }
    id obj = [NSJSONSerialization JSONObjectWithData:jsonData options:0 error:nil];
    if (![obj isKindOfClass:NSDictionary.class]) {
        info.message = @"Unexpected response from GitHub Releases.";
        return info;
    }
    NSDictionary *root = obj;
    NSString *tag = root[@"tag_name"];
    if (![tag isKindOfClass:NSString.class] || !tag.length) {
        info.message = @"Latest release metadata is missing a version tag.";
        return info;
    }
    NSString *latest = stripLeadingV(tag);
    info.latestVersion = latest;
    NSString *htmlURL = root[@"html_url"];
    if ([htmlURL isKindOfClass:NSString.class] && [htmlURL hasPrefix:kKnurlRepoPrefix]) {
        info.releaseURL = htmlURL;
    } else {
        info.releaseURL = @"https://github.com/nicknisi/knurl/releases/latest";
    }

    BOOL valid = NO;
    NSInteger cmp = kn_update_version_compare(latest, cur, &valid);
    if (!valid) {
        info.message = [NSString stringWithFormat:@"Could not compare versions (%@ vs %@).", cur, latest];
        return info;
    }
    if (cmp <= 0) {
        info.status = KnUpdateStatusUpToDate;
        info.message = [NSString stringWithFormat:@"Knurl %@ is up to date.", cur];
        return info;
    }

    info.status = KnUpdateStatusAvailable;
    NSArray *assets = [root[@"assets"] isKindOfClass:NSArray.class] ? root[@"assets"] : @[];
    for (id item in assets) {
        if (![item isKindOfClass:NSDictionary.class]) continue;
        NSString *name = item[@"name"];
        NSString *url = item[@"browser_download_url"];
        if (![name isKindOfClass:NSString.class] || ![url isKindOfClass:NSString.class]) continue;
        if (![url hasPrefix:kKnurlDownloadPrefix]) continue;
        if ([name isEqualToString:kKnurlAppZipName]) {
            info.downloadURL = url;
            NSString *digest = item[@"digest"];
            if ([digest isKindOfClass:NSString.class] && [digest hasPrefix:@"sha256:"]) {
                NSString *hex = [digest substringFromIndex:7];
                if (isValidHexSHA256(hex)) info.expectedSHA256 = hex.lowercaseString;
            }
        } else if ([name isEqualToString:kKnurlChecksumsName]) {
            info.checksumsURL = url;
        }
    }

    NSString *team = nil, *reason = nil;
    BOOL eligible = kn_update_install_eligibility(appPath, &team, &reason);
    if (!info.downloadURL.length) {
        info.canInstall = NO;
        info.message = [NSString stringWithFormat:@"Knurl %@ is out, but Knurl.app.zip isn't published for this release.", latest];
    } else if (!info.expectedSHA256.length && !info.checksumsURL.length) {
        info.canInstall = NO;
        info.message = [NSString stringWithFormat:@"Knurl %@ is missing SHA-256 verification metadata.", latest];
    } else if (!eligible) {
        info.canInstall = NO;
        info.message = reason ?: @"Download the latest release from GitHub.";
    } else {
        info.canInstall = YES;
        info.message = [NSString stringWithFormat:@"Knurl %@ is available.", latest];
    }
    return info;
}

static NSURLSession *makeSession(NSTimeInterval timeout) {
    NSURLSessionConfiguration *cfg = NSURLSessionConfiguration.ephemeralSessionConfiguration;
    cfg.requestCachePolicy = NSURLRequestReloadIgnoringLocalCacheData;
    cfg.timeoutIntervalForRequest = timeout;
    cfg.timeoutIntervalForResource = timeout;
    return [NSURLSession sessionWithConfiguration:cfg delegate:[KnHttpsOnlyDelegate new] delegateQueue:nil];
}

static NSData *httpGetData(NSString *urlString, NSString *accept, NSString *userAgent,
                           NSTimeInterval timeout, uint64_t maxBytes,
                           NSInteger *statusOut, NSString **errorOut) {
    NSURL *url = [NSURL URLWithString:urlString];
    if (!url || ![url.scheme.lowercaseString isEqualToString:@"https"]) {
        if (errorOut) *errorOut = @"Refused non-HTTPS update URL.";
        return nil;
    }
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:url
                                                       cachePolicy:NSURLRequestReloadIgnoringLocalCacheData
                                                   timeoutInterval:timeout];
    if (accept.length) [req setValue:accept forHTTPHeaderField:@"Accept"];
    [req setValue:userAgent ?: @"Knurl" forHTTPHeaderField:@"User-Agent"];

    NSURLSession *session = makeSession(timeout);
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    __block NSData *resultData = nil;
    __block NSHTTPURLResponse *httpResp = nil;
    __block NSError *reqErr = nil;
    NSURLSessionDataTask *task = [session dataTaskWithRequest:req
                                            completionHandler:^(NSData *data, NSURLResponse *resp, NSError *err) {
        resultData = data;
        if ([resp isKindOfClass:NSHTTPURLResponse.class]) httpResp = (NSHTTPURLResponse *)resp;
        reqErr = err;
        dispatch_semaphore_signal(sem);
    }];
    [task resume];
    dispatch_semaphore_wait(sem, DISPATCH_TIME_FOREVER);
    [session finishTasksAndInvalidate];

    if (statusOut) *statusOut = httpResp ? httpResp.statusCode : 0;
    if (reqErr) {
        if (errorOut) *errorOut = reqErr.localizedDescription ?: @"Network request failed.";
        return nil;
    }
    if (!httpResp || httpResp.statusCode != 200) {
        if (httpResp && (httpResp.statusCode == 403 || httpResp.statusCode == 429)) {
            if (errorOut) *errorOut = @"GitHub API rate limit reached. Try again later.";
        } else {
            if (errorOut) *errorOut = [NSString stringWithFormat:@"GitHub returned HTTP %ld.", (long)(httpResp ? httpResp.statusCode : 0)];
        }
        return nil;
    }
    if (resultData.length > maxBytes) {
        if (errorOut) *errorOut = @"Update response exceeded the size limit.";
        return nil;
    }
    return resultData;
}

static BOOL httpDownloadFile(NSString *urlString, NSString *destPath, NSString *userAgent,
                             NSTimeInterval timeout, uint64_t maxBytes, NSString **errorOut) {
    NSURL *url = [NSURL URLWithString:urlString];
    if (!url || ![url.scheme.lowercaseString isEqualToString:@"https"]) {
        if (errorOut) *errorOut = @"Refused non-HTTPS download URL.";
        return NO;
    }
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:url
                                                       cachePolicy:NSURLRequestReloadIgnoringLocalCacheData
                                                   timeoutInterval:timeout];
    [req setValue:userAgent ?: @"Knurl" forHTTPHeaderField:@"User-Agent"];

    NSURLSession *session = makeSession(timeout);
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    __block BOOL moved = NO;
    __block NSString *errMsg = nil;
    NSURLSessionDownloadTask *task = [session downloadTaskWithRequest:req
                                                    completionHandler:^(NSURL *location, NSURLResponse *resp, NSError *err) {
        NSHTTPURLResponse *http = [resp isKindOfClass:NSHTTPURLResponse.class] ? (NSHTTPURLResponse *)resp : nil;
        if (err) {
            errMsg = err.localizedDescription ?: @"Download failed.";
        } else if (!http || http.statusCode != 200) {
            errMsg = [NSString stringWithFormat:@"Download failed with HTTP %ld.", (long)(http ? http.statusCode : 0)];
        } else if (!location) {
            errMsg = @"Download produced no file.";
        } else {
            NSDictionary *attrs = [NSFileManager.defaultManager attributesOfItemAtPath:location.path error:nil];
            unsigned long long size = [attrs[NSFileSize] unsignedLongLongValue];
            if (!size || size > maxBytes) {
                errMsg = @"Downloaded archive size is out of bounds.";
            } else {
                NSError *moveErr = nil;
                moved = [NSFileManager.defaultManager moveItemAtURL:location
                                                              toURL:[NSURL fileURLWithPath:destPath]
                                                              error:&moveErr];
                if (!moved) errMsg = moveErr.localizedDescription ?: @"Could not stage downloaded archive.";
            }
        }
        dispatch_semaphore_signal(sem);
    }];
    [task resume];
    dispatch_semaphore_wait(sem, DISPATCH_TIME_FOREVER);
    [session finishTasksAndInvalidate];

    if (!moved && errorOut) *errorOut = errMsg ?: @"Download failed.";
    return moved;
}

static BOOL runTool(NSString *path, NSArray<NSString *> *args, NSString **stderrOut) {
    NSTask *task = [NSTask new];
    task.executableURL = [NSURL fileURLWithPath:path];
    task.arguments = args;
    task.standardInput = NSFileHandle.fileHandleWithNullDevice;
    NSPipe *pipe = [NSPipe pipe];
    task.standardOutput = pipe;
    task.standardError = pipe;
    NSError *err = nil;
    if (![task launchAndReturnError:&err]) {
        if (stderrOut) *stderrOut = err.localizedDescription ?: @"Failed to run helper tool.";
        return NO;
    }
    NSData *out = pipe.fileHandleForReading.readDataToEndOfFile;
    [task waitUntilExit];
    if (task.terminationStatus != 0) {
        NSString *msg = [[NSString alloc] initWithData:out encoding:NSUTF8StringEncoding];
        if (stderrOut) *stderrOut = [msg stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        return NO;
    }
    return YES;
}

BOOL kn_update_verify_bundle(NSString *stagedAppPath, NSString *expectedVersion,
                             NSString *expectedTeamID, NSString **errorOut) {
    if (!stagedAppPath.length || !expectedTeamID.length) {
        if (errorOut) *errorOut = @"Missing verification parameters.";
        return NO;
    }
    struct stat st;
    if (lstat(stagedAppPath.fileSystemRepresentation, &st) != 0 || !S_ISDIR(st.st_mode)) {
        if (errorOut) *errorOut = @"Extracted archive did not contain a valid Knurl.app bundle.";
        return NO;
    }
    NSDictionary *plist = readInfoPlist(stagedAppPath);
    if (![plist[@"CFBundleIdentifier"] isEqualToString:kKnurlHostBundleID] ||
        ![plist[@"CFBundleExecutable"] isEqualToString:@"KnurlDesktop"]) {
        if (errorOut) *errorOut = @"Downloaded bundle metadata does not match Knurl.";
        return NO;
    }
    if (expectedVersion.length) {
        NSString *ver = stripLeadingV(plist[@"CFBundleShortVersionString"] ?: @"");
        if (![ver isEqualToString:stripLeadingV(expectedVersion)]) {
            if (errorOut) *errorOut = [NSString stringWithFormat:@"Downloaded bundle version (%@) does not match expected %@.", ver ?: @"unknown", expectedVersion];
            return NO;
        }
    }
    NSString *sigIdent = nil, *sigTeam = nil, *sigErr = nil;
    if (!readCodeSigningInfo(stagedAppPath, YES, &sigIdent, &sigTeam, &sigErr)) {
        if (errorOut) *errorOut = sigErr ?: @"Downloaded app failed code signature verification.";
        return NO;
    }
    if (![sigIdent isEqualToString:kKnurlHostBundleID] || ![sigTeam isEqualToString:expectedTeamID]) {
        if (errorOut) *errorOut = @"Downloaded app signing team does not match the installed Knurl.app.";
        return NO;
    }
    NSString *csErr = nil;
    if (!runTool(@"/usr/bin/codesign", @[@"--verify", @"--deep", @"--strict", stagedAppPath], &csErr)) {
        if (errorOut) *errorOut = csErr.length ? csErr : @"Strict deep code signature verification failed.";
        return NO;
    }
    return YES;
}

BOOL kn_update_swap_bundle(NSString *destAppPath, NSString *stagedAppPath, NSString **errorOut) {
    if (!destAppPath.length || ![destAppPath hasSuffix:@".app"] || !stagedAppPath.length) {
        if (errorOut) *errorOut = @"Invalid app bundle path.";
        return NO;
    }
    struct stat st;
    if (lstat(stagedAppPath.fileSystemRepresentation, &st) != 0 || !S_ISDIR(st.st_mode)) {
        if (errorOut) *errorOut = @"Staged app bundle is missing.";
        return NO;
    }
    NSError *err = nil;
    NSURL *resulting = nil;
    BOOL ok = [NSFileManager.defaultManager
        replaceItemAtURL:[NSURL fileURLWithPath:destAppPath]
           withItemAtURL:[NSURL fileURLWithPath:stagedAppPath]
          backupItemName:nil
                 options:NSFileManagerItemReplacementUsingNewMetadataOnly
        resultingItemURL:&resulting
                   error:&err];
    if (!ok && errorOut) {
        *errorOut = err.localizedDescription ?: @"Could not replace the installed Knurl.app.";
    }
    return ok;
}

KnUpdateInfo *kn_update_check_sync(NSString *appPath, NSString *currentVersion) {
    NSString *ua = currentVersion.length ? [NSString stringWithFormat:@"Knurl/%@", currentVersion] : @"Knurl";
    NSInteger httpStatus = 0;
    NSString *errMsg = nil;
    NSData *data = httpGetData(kKnurlReleaseAPI, @"application/vnd.github+json", ua,
                               15.0, kMaxMetadataBytes, &httpStatus, &errMsg);
    if (!data) {
        KnUpdateInfo *info = [KnUpdateInfo new];
        info.status = KnUpdateStatusError;
        info.currentVersion = currentVersion ?: @"";
        info.message = errMsg ?: @"Could not contact GitHub Releases.";
        return info;
    }
    return kn_update_parse_release(data, currentVersion, appPath);
}

void kn_update_check(NSString *appPath, NSString *currentVersion, void (^done)(KnUpdateInfo *info)) {
    NSString *path = appPath.copy;
    NSString *ver = currentVersion.copy;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        KnUpdateInfo *info = kn_update_check_sync(path, ver);
        dispatch_async(dispatch_get_main_queue(), ^{
            if (done) done(info);
        });
    });
}

BOOL kn_update_install_sync(NSString *appPath, KnUpdateInfo *info, NSString **errorOut) {
    if (!info || info.status != KnUpdateStatusAvailable || !info.canInstall || !info.downloadURL.length) {
        if (errorOut) *errorOut = info.message.length ? info.message : @"No installable update available.";
        return NO;
    }
    NSString *expectedTeam = nil, *reason = nil;
    if (!kn_update_install_eligibility(appPath, &expectedTeam, &reason)) {
        if (errorOut) *errorOut = reason ?: @"This Knurl installation cannot be updated in place.";
        return NO;
    }
    if (![info.downloadURL hasPrefix:kKnurlDownloadPrefix]) {
        if (errorOut) *errorOut = @"Refused download URL outside Knurl GitHub Releases.";
        return NO;
    }

    NSString *ua = info.currentVersion.length ? [NSString stringWithFormat:@"Knurl/%@", info.currentVersion] : @"Knurl";
    NSString *expectedHash = info.expectedSHA256;
    if (info.checksumsURL.length) {
        NSInteger status = 0;
        NSString *sumErr = nil;
        NSData *sumData = httpGetData(info.checksumsURL, nil, ua, 15.0, kMaxChecksumsBytes, &status, &sumErr);
        if (!sumData) {
            if (errorOut) *errorOut = sumErr ?: @"Could not download SHA256SUMS.";
            return NO;
        }
        NSString *sumText = [[NSString alloc] initWithData:sumData encoding:NSUTF8StringEncoding];
        NSString *fromSums = kn_update_parse_sha256sums(sumText, kKnurlAppZipName);
        if (!fromSums.length) {
            if (errorOut) *errorOut = @"SHA256SUMS did not include a valid entry for Knurl.app.zip.";
            return NO;
        }
        if (expectedHash.length && ![expectedHash isEqualToString:fromSums]) {
            if (errorOut) *errorOut = @"Release SHA-256 digest disagreed with SHA256SUMS.";
            return NO;
        }
        expectedHash = fromSums;
    }
    if (!isValidHexSHA256(expectedHash)) {
        if (errorOut) *errorOut = @"Missing SHA-256 checksum for Knurl.app.zip.";
        return NO;
    }

    NSString *tmpl = [NSTemporaryDirectory() stringByAppendingPathComponent:@"knurl-update-XXXXXX"];
    char *buf = strdup(tmpl.fileSystemRepresentation);
    if (!buf || !mkdtemp(buf)) {
        free(buf);
        if (errorOut) *errorOut = @"Could not create a temporary staging directory.";
        return NO;
    }
    NSString *tmpDir = [NSFileManager.defaultManager stringWithFileSystemRepresentation:buf length:strlen(buf)];
    free(buf);

    @try {
        NSString *zipPath = [tmpDir stringByAppendingPathComponent:kKnurlAppZipName];
        NSString *stageDir = [tmpDir stringByAppendingPathComponent:@"stage"];
        NSError *mkdirErr = nil;
        if (![NSFileManager.defaultManager createDirectoryAtPath:stageDir
                                     withIntermediateDirectories:YES
                                                      attributes:@{NSFilePosixPermissions: @0700}
                                                           error:&mkdirErr]) {
            if (errorOut) *errorOut = mkdirErr.localizedDescription ?: @"Could not create extraction directory.";
            return NO;
        }

        NSString *dlErr = nil;
        if (!httpDownloadFile(info.downloadURL, zipPath, ua, 120.0, kMaxArchiveBytes, &dlErr)) {
            if (errorOut) *errorOut = dlErr ?: @"Could not download Knurl.app.zip.";
            return NO;
        }

        NSString *hashErr = nil;
        NSString *actualHash = kn_update_sha256_file(zipPath, &hashErr);
        if (!actualHash) {
            if (errorOut) *errorOut = hashErr ?: @"Checksum calculation failed.";
            return NO;
        }
        if (![actualHash isEqualToString:expectedHash.lowercaseString]) {
            if (errorOut) *errorOut = @"Downloaded Knurl.app.zip failed SHA-256 verification.";
            return NO;
        }

        NSString *dittoErr = nil;
        if (!runTool(@"/usr/bin/ditto", @[@"-x", @"-k", zipPath, stageDir], &dittoErr)) {
            if (errorOut) *errorOut = dittoErr.length ? dittoErr : @"Failed to extract Knurl.app.zip.";
            return NO;
        }

        NSString *stagedApp = [stageDir stringByAppendingPathComponent:@"Knurl.app"];
        NSString *verifyErr = nil;
        if (!kn_update_verify_bundle(stagedApp, info.latestVersion, expectedTeam, &verifyErr)) {
            if (errorOut) *errorOut = verifyErr ?: @"Downloaded Knurl.app failed verification.";
            return NO;
        }

        NSString *swapErr = nil;
        if (!kn_update_swap_bundle(appPath, stagedApp, &swapErr)) {
            if (errorOut) *errorOut = swapErr ?: @"Could not replace Knurl.app.";
            return NO;
        }
        return YES;
    } @finally {
        [NSFileManager.defaultManager removeItemAtPath:tmpDir error:nil];
    }
}

void kn_update_install(NSString *appPath, KnUpdateInfo *info, void (^done)(BOOL ok, NSString *message)) {
    NSString *path = appPath.copy;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSString *err = nil;
        BOOL ok = kn_update_install_sync(path, info, &err);
        dispatch_async(dispatch_get_main_queue(), ^{
            if (done) done(ok, ok ? @"" : (err ?: @"Update failed."));
        });
    });
}

static int32_t emitUpdateJson(NSDictionary *dict) {
    NSData *data = [NSJSONSerialization dataWithJSONObject:dict
                                                   options:NSJSONWritingSortedKeys | NSJSONWritingWithoutEscapingSlashes
                                                     error:nil];
    if (!data) return -1;
    fwrite(data.bytes, 1, data.length, stdout);
    fputc('\n', stdout);
    fflush(stdout);
    return 0;
}

int32_t kn_update_cli(bool install) {
    @autoreleasepool {
        NSString *appPath = kn_update_current_app_path();
        NSString *current = readInfoPlist(appPath)[@"CFBundleShortVersionString"] ?: @"";
        KnUpdateInfo *info = kn_update_check_sync(appPath, current);
        if (!install) {
            NSString *status = info.status == KnUpdateStatusAvailable ? @"available"
                : info.status == KnUpdateStatusUpToDate ? @"up_to_date" : @"error";
            return emitUpdateJson(@{
                @"status": status,
                @"current": info.currentVersion ?: @"",
                @"latest": info.latestVersion ?: @"",
                @"url": info.releaseURL ?: @"",
                @"can_install": @(info.canInstall),
                @"message": info.message ?: @"",
            });
        }
        if (info.status == KnUpdateStatusUpToDate) {
            return emitUpdateJson(@{
                @"status": @"up_to_date",
                @"current": info.currentVersion ?: @"",
                @"latest": info.latestVersion ?: @"",
                @"url": info.releaseURL ?: @"",
                @"can_install": @NO,
                @"message": info.message ?: @"",
            });
        }
        if (info.status != KnUpdateStatusAvailable || !info.canInstall) {
            return emitUpdateJson(@{
                @"status": @"error",
                @"current": info.currentVersion ?: @"",
                @"latest": info.latestVersion ?: @"",
                @"url": info.releaseURL ?: @"",
                @"can_install": @NO,
                @"message": info.message ?: @"Update cannot be installed automatically.",
            });
        }
        NSString *err = nil;
        if (!kn_update_install_sync(appPath, info, &err)) {
            return emitUpdateJson(@{
                @"status": @"error",
                @"current": info.currentVersion ?: @"",
                @"latest": info.latestVersion ?: @"",
                @"url": info.releaseURL ?: @"",
                @"can_install": @YES,
                @"message": err ?: @"Update failed.",
            });
        }
        return emitUpdateJson(@{
            @"status": @"installed",
            @"current": info.currentVersion ?: @"",
            @"latest": info.latestVersion ?: @"",
            @"url": info.releaseURL ?: @"",
            @"can_install": @YES,
            @"message": [NSString stringWithFormat:@"Installed Knurl %@.", info.latestVersion ?: @""],
        });
    }
}
