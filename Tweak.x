#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <CoreFoundation/CoreFoundation.h>
#import <QuartzCore/QuartzCore.h>
#import <AVFoundation/AVFoundation.h>
#import <sys/types.h>
#import <sys/time.h>
#import <sys/sysctl.h>
#import <ifaddrs.h>
#import <os/lock.h>
#import <dlfcn.h>
#import <unistd.h>
#import <errno.h>
#import <string.h>
#import <strings.h>
#import <stdlib.h>
#import <time.h>

#if __has_include(<substrate.h>)
#import <substrate.h>
#else
#ifdef __cplusplus
extern "C" {
#endif
void MSHookFunction(void *symbol, void *replace, void **result);
#ifdef __cplusplus
}
#endif
#endif

#define GLOBAL_STATE_PLIST @"/var/jb/var/mobile/Library/Preferences/com.ivm.igfarmshield.state.plist"
#define MIRROR_STATE_PLIST @"/var/jb/Library/Application Support/IGFarmShield/state_mirror.plist"
#define LOCAL_PROFILE_FILENAME @".igshield_container.plist"
#define BUNDLE_ID_INSTAGRAM @"com.burbn.instagram"
#define BUNDLE_ID_EDITS @"com.burbn.basel"
#define BUNDLE_ID_REDDIT @"com.reddit.Reddit"
#define CURRENT_SCHEMA_VERSION 42

// ============================================================================
// ESTADO INMUTABLE EN RAM (SINCRONIZADO CON BARRERA ATOMICA ARM64)
// ============================================================================
static BOOL s_profileInitialized = NO;
static BOOL s_shieldActive = NO;
static BOOL s_spoofIDs = NO;
static BOOL s_spoofLocation = NO;
static BOOL s_spoofHardware = NO;
static BOOL s_spoofSecurity = NO;
static BOOL s_showDebugBadge = NO;
static BOOL s_isEditsProcess = NO;

static NSMutableDictionary *s_liveProfile = nil;
static NSTimeInterval s_sessionStartEpoch = 0;
static NSTimeInterval s_launchSystemUptime = 0;
static double s_baseAwakeUptimeSec = 3600.0;

static float s_sessionBatteryBase = 0.62f;
static float s_sessionBrightness = 0.48f;
static float s_sessionVolume = 0.40f;
static NSInteger s_sessionPasteboardCount = 8;
static NSInteger s_launchPasteboardCount = -1;
static uint64_t s_diskFreeOffsetBytes = 0;

static time_t s_spoofedBootSec = 0;
static suseconds_t s_spoofedBootUsec = 0;
static long long s_bootOffsetSec = 0;
static long long s_awakeOffsetSec = 0;
static char s_cachedBootUUIDC[64] = {0};

static NSString *s_cachedContainerName = @"Default";
static NSTimeZone *s_cachedTimeZoneObj = nil;
static CFTimeZoneRef s_cachedCFTimeZone = NULL;
static NSLocale *s_cachedLocaleObj = nil;
static NSString *s_cachedLocaleID = nil;
static CFLocaleRef s_cachedCFLocale = NULL;
static NSArray<NSString *> *s_cachedPreferredLangs = nil;

static __thread BOOL s_inInternalCall = NO;
static os_unfair_lock s_profileInitLock = OS_UNFAIR_LOCK_INIT;
static BOOL s_toastShownThisSession = NO;

// Hooks C de espacio de usuario seguros en ElleKit (ARM64)
static int (*orig_sysctlbyname)(const char *, void *, size_t *, void *, size_t) = NULL;
static int (*orig_sysctl)(int *, u_int, void *, size_t *, void *, size_t) = NULL;
static int (*orig_gethostname)(char *, size_t) = NULL;
static char *(*orig_getenv)(const char *) = NULL;
static int (*orig_getifaddrs)(struct ifaddrs **) = NULL;
static int (*orig_clock_gettime)(clockid_t, struct timespec *) = NULL;
static uint64_t (*orig_clock_gettime_nsec_np)(clockid_t) = NULL;
static CFDictionaryRef (*orig_CFNetworkCopySystemProxySettings)(void) = NULL;
static CFPropertyListRef (*orig_CFPreferencesCopyAppValue)(CFStringRef, CFStringRef) = NULL;
static CFTimeZoneRef (*orig_CFTimeZoneCopySystem)(void) = NULL;
static CFTimeZoneRef (*orig_CFTimeZoneCopyDefault)(void) = NULL;
static CFLocaleRef (*orig_CFLocaleCopyCurrent)(void) = NULL;
static CFArrayRef (*orig_CFLocaleCopyPreferredLanguages)(void) = NULL;

static void ensureProfileLoaded(void);

static inline BOOL isProfileReadyAcquire(void) {
    return __atomic_load_n(&s_profileInitialized, __ATOMIC_ACQUIRE);
}

static inline void ensureProfileReadyInline(void) {
    if (__builtin_expect(!isProfileReadyAcquire(), 0) && !s_inInternalCall) {
        ensureProfileLoaded();
    }
}

static inline const char *readEnvUnfiltered(const char *name) {
    if (!name) return NULL;
    return orig_getenv ? orig_getenv(name) : getenv(name);
}

static inline BOOL isSensitiveEnvVarName(const char *name) {
    if (!name) return NO;
    return (strcmp(name, "DYLD_INSERT_LIBRARIES") == 0 ||
            strcmp(name, "_MSSafeMode") == 0 ||
            strcmp(name, "_SafeMode") == 0 ||
            strncmp(name, "CRANE_", 6) == 0);
}

// Filtra tuneles proxy/VPN sin tocar en0/pdp_ip0 ni ipsec* (VoWiFi)
static inline BOOL isVPNInterfaceNameC(const char *ifName) {
    if (!ifName || ifName[0] == '\0') return NO;
    return (strncasecmp(ifName, "utun", 4) == 0 ||
            strncasecmp(ifName, "tun", 3) == 0 ||
            strncasecmp(ifName, "tap", 3) == 0 ||
            strncasecmp(ifName, "ppp", 3) == 0 ||
            strncasecmp(ifName, "wg", 2) == 0);
}

static float clampFloat(float val, float minVal, float maxVal) {
    if (val < minVal) return minVal;
    if (val > maxVal) return maxVal;
    return val;
}

static uint64_t deterministicHash64(NSString *salt) {
    uint64_t hash = 14695981039346656037ULL;
    const char *bytes = [salt UTF8String];
    if (bytes) {
        while (*bytes) {
            hash ^= (uint8_t)(*bytes++);
            hash *= 1099511628211ULL;
        }
    }
    return hash;
}

static uint64_t randomSeed64(NSString *salt) {
    uint64_t hash = deterministicHash64(salt);
    uint64_t r = 0;
    arc4random_buf(&r, sizeof(r));
    return hash ^ r;
}

static BOOL isOwnConfigPath(NSString *path) {
    if (!path || path.length == 0) return NO;
    return ([path rangeOfString:LOCAL_PROFILE_FILENAME options:NSCaseInsensitiveSearch].location != NSNotFound);
}

// Fast-path: evita sobrecarga en rutas normales del contenedor y del sistema
static BOOL isJailbreakArtifactPath(NSString *path) {
    if (!path || path.length < 7) return NO;
    if ([path characterAtIndex:0] != '/') return NO;
    if ([path hasPrefix:@"/var/mobile/Containers/"] ||
        [path hasPrefix:@"/private/var/mobile/Containers/"] ||
        [path hasPrefix:@"/System/"]) {
        return NO;
    }

    if ([path isEqualToString:@"/var/jb"] || [path hasPrefix:@"/var/jb/"] ||
        [path isEqualToString:@"/private/var/jb"] || [path hasPrefix:@"/private/var/jb/"]) {
        return YES;
    }

    static NSArray<NSString *> *jbPaths = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        jbPaths = @[
            @"/Applications/Cydia.app",
            @"/Applications/Sileo.app",
            @"/Applications/Zebra.app",
            @"/Applications/Filza.app",
            @"/Applications/TrollStore.app",
            @"/Library/MobileSubstrate",
            @"/usr/lib/TweakInject",
            @"/usr/sbin/sshd",
            @"/usr/libexec/sftp-server",
            @"/bin/bash",
            @"/etc/apt",
            @"/var/lib/apt",
            @"/private/var/lib/apt",
            @"/var/lib/cydia",
            @"/private/var/lib/cydia",
            @"/var/lib/dpkg",
            @"/private/var/lib/dpkg",
            @"/var/cache/apt",
            @"/private/var/stash",
            @"/var/checkra1n.dmg",
            @"/.installed_unc0ver",
            @"/.bootstrapped_electra"
        ];
    });

    for (NSString *prefix in jbPaths) {
        if ([path hasPrefix:prefix]) return YES;
    }
    return NO;
}

static BOOL isJailbreakURLScheme(NSString *schemeRaw) {
    if (!schemeRaw || schemeRaw.length == 0) return NO;
    NSString *s = [schemeRaw lowercaseString];
    return ([s isEqualToString:@"cydia"] ||
            [s isEqualToString:@"sileo"] ||
            [s isEqualToString:@"zebra"] ||
            [s isEqualToString:@"zbra"] ||
            [s isEqualToString:@"filza"] ||
            [s isEqualToString:@"undecimus"] ||
            [s isEqualToString:@"dopamine"] ||
            [s isEqualToString:@"trollstore"] ||
            [s isEqualToString:@"activator"] ||
            [s isEqualToString:@"santander"]);
}

static BOOL isInstagramFamilyBundle(NSString *bundleID) {
    if (!bundleID) return NO;
    return ([bundleID caseInsensitiveCompare:BUNDLE_ID_INSTAGRAM] == NSOrderedSame ||
            [bundleID caseInsensitiveCompare:BUNDLE_ID_EDITS] == NSOrderedSame);
}

// Mantiene un piso seguro de 2 GB para que Edits nunca bloquee exportaciones de video
static uint64_t adjustFreeDiskBytes(uint64_t realFree) {
    static const uint64_t kMinSafeFreeBytes = 2ULL * 1024ULL * 1024ULL * 1024ULL;
    if (s_diskFreeOffsetBytes == 0 || realFree <= kMinSafeFreeBytes) return realFree;
    if (realFree > s_diskFreeOffsetBytes + kMinSafeFreeBytes) {
        return realFree - s_diskFreeOffsetBytes;
    }
    uint64_t proportional = (s_diskFreeOffsetBytes % ((realFree / 7ULL) + 1ULL)) & ~4095ULL;
    if (realFree > proportional + (512ULL * 1024ULL * 1024ULL)) {
        return realFree - proportional;
    }
    return realFree;
}

static BOOL isFreeCapacityResourceKey(NSURLResourceKey key) {
    if (!key) return NO;
    if ([key isEqualToString:NSURLVolumeAvailableCapacityKey]) return YES;
    if (@available(iOS 11.0, *)) {
        if ([key isEqualToString:NSURLVolumeAvailableCapacityForImportantUsageKey] ||
            [key isEqualToString:NSURLVolumeAvailableCapacityForOpportunisticUsageKey]) {
            return YES;
        }
    }
    return NO;
}

// Curva diaria determinista en la zona horaria spoofeada (sincronizada IG <-> Edits)
static float computeOrganicBatteryBase(NSString *bootUUID, float rawBat, time_t nowEpoch, NSTimeZone *tzObj) {
    NSInteger tzOffsetSec = tzObj ? [tzObj secondsFromGMTForDate:[NSDate dateWithTimeIntervalSince1970:(NSTimeInterval)nowEpoch]] : 0;
    long long localSec = (long long)nowEpoch + (long long)tzOffsetSec;
    if (localSec < 0) localSec = 0;

    long long localDay = localSec / 86400LL;
    int localHour = (int)((localSec % 86400LL) / 3600LL);

    NSString *dayKey = [NSString stringWithFormat:@"%@_%.2f_%lld", bootUUID ?: @"", rawBat, localDay];
    uint64_t dSeed = deterministicHash64(dayKey);

    int wakeHour = 6 + (int)(dSeed % 5ULL);                                 // 06:00 - 10:00 local
    float morningCharge = 0.84f + ((float)((dSeed >> 4) % 13ULL) * 0.01f);  // 84% - 96%
    float drainPerHour = 0.032f + ((float)((dSeed >> 10) % 21ULL) * 0.001f);// 3.2% - 5.2% / hora
    BOOL middayTopUp = (((dSeed >> 16) % 3ULL) == 0ULL);                    // ~33% dias con recarga breve
    int topUpHour = 14 + (int)((dSeed >> 18) % 5ULL);                       // 14:00 - 18:00 local
    float topUpGain = 0.22f + ((float)((dSeed >> 22) % 18ULL) * 0.01f);     // +22% - +39%

    int hoursSinceWake = localHour - wakeHour;
    if (hoursSinceWake < 0) hoursSinceWake += 24;

    float level = morningCharge - ((float)hoursSinceWake * drainPerHour);
    if (middayTopUp && localHour >= topUpHour && localHour <= 23) {
        level += topUpGain;
    }

    // Variacion fina determinista por hora sin saltos irreales
    uint64_t hSeed = deterministicHash64([NSString stringWithFormat:@"%@_%lld_%d", dayKey, localDay, localHour]);
    float micro = ((int)(hSeed % 3ULL) - 1) * 0.01f;
    return clampFloat(level + micro, 0.19f, 0.96f);
}

// Lee el kern.boottime fisico real del kernel sin pasar por el hook
static long long readRealKernelBootSec(void) {
    int mib[2] = {CTL_KERN, KERN_BOOTTIME};
    struct timeval realBoot = {0, 0};
    size_t sz = sizeof(realBoot);
    int rc = orig_sysctl
        ? orig_sysctl(mib, 2, &realBoot, &sz, NULL, 0)
        : sysctl(mib, 2, &realBoot, &sz, NULL, 0);
    if (rc == 0 && realBoot.tv_sec > 1577836800LL) {
        return (long long)realBoot.tv_sec;
    }
    return 0;
}

// ============================================================================
// DETECCION PASIVA DEL CONTENEDOR DE CRANE
// ============================================================================
static NSDictionary *resolveCraneIdentity(NSString *homePath, NSString *bundleID, NSDictionary *diskLocal) {
    NSString *folderUUID = [homePath lastPathComponent] ?: @"Default";
    NSString *craneID = nil;
    NSString *craneName = nil;

    const char *envName = readEnvUnfiltered("CRANE_CONTAINER_NAME");
    const char *envID = readEnvUnfiltered("CRANE_CONTAINER_ID");
    const char *envIdent = readEnvUnfiltered("CRANE_IDENTIFIER");

    if (envName && envName[0] != '\0') craneName = [NSString stringWithUTF8String:envName];
    if (envID && envID[0] != '\0') craneID = [NSString stringWithUTF8String:envID];
    if (!craneID && envIdent && envIdent[0] != '\0') craneID = [NSString stringWithUTF8String:envIdent];

    if ([diskLocal isKindOfClass:[NSDictionary class]]) {
        if (!craneID && [diskLocal[@"craneIdentifier"] isKindOfClass:[NSString class]] && [diskLocal[@"craneIdentifier"] length] > 0) {
            craneID = diskLocal[@"craneIdentifier"];
        }
        if (!craneName && [diskLocal[@"containerName"] isKindOfClass:[NSString class]] &&
            [diskLocal[@"containerName"] length] > 0 &&
            ![diskLocal[@"containerName"] isEqualToString:folderUUID]) {
            craneName = diskLocal[@"containerName"];
        }
    }

    if (!craneID || !craneName) {
        NSString *metaPath = [homePath stringByAppendingPathComponent:@".com.apple.mobile_container_manager.metadata.plist"];
        NSDictionary *meta = [NSDictionary dictionaryWithContentsOfFile:metaPath];
        if ([meta isKindOfClass:[NSDictionary class]]) {
            if (!craneName) {
                for (NSString *rk in @[@"com.opa334.crane.container.name", @"craneContainerName"]) {
                    if ([meta[rk] isKindOfClass:[NSString class]] && [meta[rk] length] > 0) {
                        craneName = meta[rk];
                        break;
                    }
                }
            }
            if (!craneID) {
                for (NSString *ik in @[@"com.opa334.crane.container.identifier", @"com.opa334.crane.container.id", @"craneContainerIdentifier"]) {
                    if ([meta[ik] isKindOfClass:[NSString class]] && [meta[ik] length] > 0) {
                        craneID = meta[ik];
                        break;
                    }
                }
            }
            if (!craneID && [meta[@"MCMMetadataUUID"] isKindOfClass:[NSString class]]) {
                craneID = meta[@"MCMMetadataUUID"];
            }
        }
    }

    if (!craneID || craneID.length == 0) craneID = folderUUID;
    if (!craneName || craneName.length == 0) {
        craneName = ([craneID caseInsensitiveCompare:@"default"] == NSOrderedSame) ? @"Default" : craneID;
    }

    return @{
        @"keyUUID": folderUUID,
        @"craneID": craneID,
        @"craneName": craneName
    };
}

static NSDictionary *findMatchingSettingsEntry(NSDictionary *byUUID,
                                               NSString *bundleID,
                                               NSString *homePath,
                                               NSString *keyUUID,
                                               NSString *craneID,
                                               NSString *craneName) {
    if (![byUUID isKindOfClass:[NSDictionary class]] || byUUID.count == 0) return nil;

    // En Edits (com.burbn.basel), la fuente de verdad es el perfil espejo de Instagram con el mismo nombre
    if ([bundleID caseInsensitiveCompare:BUNDLE_ID_EDITS] == NSOrderedSame) {
        for (NSString *existingKey in byUUID) {
            NSDictionary *cand = byUUID[existingKey];
            if (![cand isKindOfClass:[NSDictionary class]]) continue;
            if (![cand[@"bundleID"] isKindOfClass:[NSString class]] ||
                [cand[@"bundleID"] caseInsensitiveCompare:BUNDLE_ID_INSTAGRAM] != NSOrderedSame) continue;

            NSString *candName = [cand[@"containerName"] isKindOfClass:[NSString class]] ? cand[@"containerName"] : @"";
            NSString *candCraneID = [cand[@"craneIdentifier"] isKindOfClass:[NSString class]] ? cand[@"craneIdentifier"] : @"";

            if (craneName.length > 0 && [candName caseInsensitiveCompare:craneName] == NSOrderedSame) {
                return cand;
            }
            if (craneID.length > 0 && [craneID caseInsensitiveCompare:@"Default"] != NSOrderedSame &&
                [candCraneID caseInsensitiveCompare:craneID] == NSOrderedSame) {
                return cand;
            }
        }
    }

    if ([byUUID[keyUUID] isKindOfClass:[NSDictionary class]]) {
        return byUUID[keyUUID];
    }

    for (NSString *existingKey in byUUID) {
        NSDictionary *cand = byUUID[existingKey];
        if (![cand isKindOfClass:[NSDictionary class]]) continue;
        if (![cand[@"bundleID"] isKindOfClass:[NSString class]] ||
            [cand[@"bundleID"] caseInsensitiveCompare:bundleID] != NSOrderedSame) continue;

        NSString *candPath = [cand[@"path"] isKindOfClass:[NSString class]] ? cand[@"path"] : @"";
        NSString *candCraneID = [cand[@"craneIdentifier"] isKindOfClass:[NSString class]] ? cand[@"craneIdentifier"] : @"";
        NSString *candName = [cand[@"containerName"] isKindOfClass:[NSString class]] ? cand[@"containerName"] : @"";

        if ([candPath isEqualToString:homePath] ||
            (candCraneID.length > 0 && ![candCraneID isEqualToString:@"Default"] && [candCraneID caseInsensitiveCompare:craneID] == NSOrderedSame) ||
            (craneName.length > 0 && ![craneName isEqualToString:@"Default"] && [candName caseInsensitiveCompare:craneName] == NSOrderedSame)) {
            return cand;
        }
    }
    return nil;
}

static void persistLocalProfileIfChanged(NSString *localPlistPath, NSDictionary *previousSnapshot) {
    if (!s_liveProfile || localPlistPath.length == 0) return;
    if (previousSnapshot && [previousSnapshot isEqualToDictionary:s_liveProfile]) return;

    BOOL prev = s_inInternalCall;
    s_inInternalCall = YES;
    NSString *libDir = [localPlistPath stringByDeletingLastPathComponent];
    NSFileManager *fm = [NSFileManager defaultManager];
    if (![fm fileExistsAtPath:libDir]) {
        [fm createDirectoryAtPath:libDir withIntermediateDirectories:YES attributes:nil error:nil];
    }
    [s_liveProfile writeToFile:localPlistPath atomically:YES];
    s_inInternalCall = prev;
}

static NSTimeInterval computeSpoofedSystemUptime(void) {
    BOOL prev = s_inInternalCall;
    s_inInternalCall = YES;
    NSTimeInterval nowUp = [[NSProcessInfo processInfo] systemUptime];
    s_inInternalCall = prev;

    double delta = (s_launchSystemUptime > 0.0) ? (nowUp - s_launchSystemUptime) : 0.0;
    if (delta < 0.0) delta = 0.0;
    return s_baseAwakeUptimeSec + delta;
}

static void ensureProfileLoaded(void) {
    if (isProfileReadyAcquire() || s_inInternalCall) return;
    os_unfair_lock_lock(&s_profileInitLock);
    if (isProfileReadyAcquire()) {
        os_unfair_lock_unlock(&s_profileInitLock);
        return;
    }
    s_inInternalCall = YES;

    s_sessionStartEpoch = CFAbsoluteTimeGetCurrent() + kCFAbsoluteTimeIntervalSince1970;
    s_launchSystemUptime = [[NSProcessInfo processInfo] systemUptime];

    NSString *homePath = NSHomeDirectory() ?: @"";
    NSString *bundleID = [[NSBundle mainBundle] bundleIdentifier] ?: BUNDLE_ID_INSTAGRAM;
    s_isEditsProcess = ([bundleID caseInsensitiveCompare:BUNDLE_ID_EDITS] == NSOrderedSame);

    NSString *localPlistPath = [homePath stringByAppendingPathComponent:[@"Library" stringByAppendingPathComponent:LOCAL_PROFILE_FILENAME]];
    NSDictionary *diskLoaded = [NSDictionary dictionaryWithContentsOfFile:localPlistPath];

    NSDictionary *ident = resolveCraneIdentity(homePath, bundleID, diskLoaded);
    NSString *keyUUID = ident[@"keyUUID"];
    NSString *craneID = ident[@"craneID"];
    NSString *craneName = ident[@"craneName"];

    NSDictionary *loadedGlobal = [NSDictionary dictionaryWithContentsOfFile:GLOBAL_STATE_PLIST];
    if (![loadedGlobal isKindOfClass:[NSDictionary class]] || loadedGlobal.count == 0) {
        loadedGlobal = [NSDictionary dictionaryWithContentsOfFile:MIRROR_STATE_PLIST];
    }
    BOOL canReadGlobal = ([loadedGlobal isKindOfClass:[NSDictionary class]] && loadedGlobal.count > 0);
    NSDictionary *byUUID = (canReadGlobal && [loadedGlobal[@"containersByUUID"] isKindOfClass:[NSDictionary class]])
        ? loadedGlobal[@"containersByUUID"]
        : nil;

    NSDictionary *settingsEntry = findMatchingSettingsEntry(byUUID, bundleID, homePath, keyUUID, craneID, craneName);

    NSMutableDictionary *profile = nil;
    if ([diskLoaded isKindOfClass:[NSDictionary class]] && diskLoaded[@"bootSessionUUID"]) {
        profile = [diskLoaded mutableCopy];
    }
    if (settingsEntry && settingsEntry[@"bootSessionUUID"]) {
        if (!profile) {
            profile = [settingsEntry mutableCopy];
        } else {
            NSArray *syncKeys = @[
                @"enabled", @"masterEnabled", @"appEnabled", @"effectiveShieldActive",
                @"containerName", @"showDebugBadge",
                @"spoofIDs", @"spoofLocation", @"spoofHardware", @"spoofSecurity",
                @"bootSessionUUID", @"spoofedBootEpoch", @"spoofedBootUsec", @"lastBootUUIDForTime",
                @"batteryLevel", @"audioVolume", @"brightness", @"pasteboardCount"
            ];
            for (NSString *k in syncKeys) {
                if (settingsEntry[k] != nil) profile[k] = settingsEntry[k];
            }
            if (!s_isEditsProcess && settingsEntry[@"craneIdentifier"] != nil) {
                profile[@"craneIdentifier"] = settingsEntry[@"craneIdentifier"];
            }
            BOOL settingsAnchored = [settingsEntry[@"locationAnchored"] boolValue];
            BOOL diskAnchored = [profile[@"locationAnchored"] boolValue];
            if (settingsAnchored || !diskAnchored) {
                for (NSString *locKey in @[@"locationAnchored", @"timeZone", @"localeID", @"cityCountry", @"lastSyncedIP"]) {
                    if (settingsEntry[locKey] != nil) profile[locKey] = settingsEntry[locKey];
                }
            }
        }
    }

    if (!profile || !profile[@"bootSessionUUID"]) {
        uint64_t seed = randomSeed64(keyUUID);
        BOOL manualEnabled = (settingsEntry && settingsEntry[@"enabled"] != nil) ? [settingsEntry[@"enabled"] boolValue] : NO;

        profile = [@{
            @"schemaVersion": @(CURRENT_SCHEMA_VERSION),
            @"containerUUID": keyUUID,
            @"craneIdentifier": craneID,
            @"containerName": craneName,
            @"bundleID": bundleID,
            @"path": homePath,
            @"enabled": @(manualEnabled),
            @"effectiveShieldActive": @(manualEnabled),
            @"showDebugBadge": @NO,
            @"spoofIDs": @YES,
            @"spoofLocation": @YES,
            @"spoofHardware": @YES,
            @"spoofSecurity": @YES,
            @"locationAnchored": @NO,
            @"bootSessionUUID": [[NSUUID UUID] UUIDString],
            @"batteryLevel": @(0.32f + ((seed % 58) / 100.0f)),
            @"brightness": @(0.30f + (((seed >> 4) % 58) / 100.0f)),
            @"audioVolume": @(0.20f + (((seed >> 6) % 68) / 100.0f)),
            @"pasteboardCount": @(5 + (seed % 90)),
            @"timeZone": @"America/New_York",
            @"localeID": @"en_US"
        } mutableCopy];
    } else {
        profile[@"schemaVersion"] = @(CURRENT_SCHEMA_VERSION);
        profile[@"containerUUID"] = keyUUID;
        profile[@"bundleID"] = bundleID;
        profile[@"path"] = homePath;
        if (s_isEditsProcess && craneID.length > 0) {
            profile[@"craneIdentifier"] = craneID;
        }
        if (craneName.length > 0 && ![craneName isEqualToString:keyUUID]) {
            profile[@"containerName"] = craneName;
        }
    }

    // Configurar Boot Session UUID, Boot Time y offsets sincronizados de reloj (CLOCK_MONOTONIC / CLOCK_UPTIME_RAW)
    NSString *currentBootUUID = profile[@"bootSessionUUID"] ?: [[NSUUID UUID] UUIDString];
    strlcpy(s_cachedBootUUIDC, [currentBootUUID UTF8String], sizeof(s_cachedBootUUIDC));

    NSString *savedBootUUIDRef = profile[@"lastBootUUIDForTime"] ?: @"";
    long long savedBootSec = [profile[@"spoofedBootEpoch"] longLongValue];
    int savedBootUsec = [profile[@"spoofedBootUsec"] intValue];
    time_t nowEpoch = time(NULL);

    long long realBootSec = readRealKernelBootSec();
    long long realUptimeWall = (realBootSec > 0 && realBootSec < (long long)nowEpoch) ? ((long long)nowEpoch - realBootSec) : 0;
    long long maxAllowedBootSec = (realBootSec > 0 && realBootSec < (long long)nowEpoch)
        ? (realBootSec - 600LL)
        : ((long long)nowEpoch - 600LL);
    long long maxHistorySpan = (realUptimeWall > 0) ? (realUptimeWall + (30LL * 86400LL)) : (30LL * 86400LL);

    BOOL hadPreviousBootRecord = (savedBootUUIDRef.length > 0);
    BOOL bootUUIDRotated = ![savedBootUUIDRef isEqualToString:currentBootUUID];
    BOOL bootViolatesPhysicalFloor = (savedBootSec > maxAllowedBootSec);
    BOOL bootOutOfRange = (savedBootSec <= 0 || ((long long)nowEpoch - savedBootSec) > maxHistorySpan);

    if (bootUUIDRotated || bootViolatesPhysicalFloor || bootOutOfRange) {
        uint64_t bSeed = randomSeed64(currentBootUUID);
        long long offsetSec = (hadPreviousBootRecord && bootUUIDRotated)
            ? (1800LL + (long long)(bSeed % 14400ULL))
            : (21600LL + (long long)(bSeed % 669600ULL));
        long long anchorBase = (realBootSec > 0 && realBootSec < (long long)nowEpoch) ? realBootSec : (long long)nowEpoch;
        savedBootSec = anchorBase - offsetSec;
        savedBootUsec = (int)((bSeed >> 12) % 999999ULL);
        profile[@"spoofedBootEpoch"] = @(savedBootSec);
        profile[@"spoofedBootUsec"] = @(savedBootUsec);
        profile[@"lastBootUUIDForTime"] = currentBootUUID;
    }
    s_spoofedBootSec = (time_t)savedBootSec;
    s_spoofedBootUsec = (suseconds_t)savedBootUsec;

    double wallSinceBoot = (double)((long long)nowEpoch - savedBootSec);
    if (wallSinceBoot < s_launchSystemUptime + 600.0) {
        wallSinceBoot = s_launchSystemUptime + 600.0;
    }
    uint64_t ratioSeed = deterministicHash64(currentBootUUID);
    double awakeRatio = 0.72 + ((double)(ratioSeed % 17ULL) / 100.0);

    if (realBootSec > 0 && realBootSec > savedBootSec) {
        s_bootOffsetSec = realBootSec - savedBootSec;
        long long awakeAdd = (long long)((double)s_bootOffsetSec * awakeRatio);
        if (awakeAdd < 60LL) awakeAdd = 60LL;
        if (awakeAdd > s_bootOffsetSec) awakeAdd = s_bootOffsetSec;
        s_awakeOffsetSec = awakeAdd;
        s_baseAwakeUptimeSec = s_launchSystemUptime + (double)s_awakeOffsetSec;
    } else {
        s_bootOffsetSec = 0;
        s_awakeOffsetSec = 0;
        double candidateAwake = wallSinceBoot * awakeRatio;
        if (candidateAwake < s_launchSystemUptime + 60.0) candidateAwake = s_launchSystemUptime + 60.0;
        if (candidateAwake > wallSinceBoot - 30.0) candidateAwake = wallSinceBoot - 30.0;
        s_baseAwakeUptimeSec = candidateAwake;
    }

    // Resolver activacion en modo fail-closed (no activa blindaje sorpresa en contenedores sin auditar)
    if (canReadGlobal) {
        BOOL masterOn = [loadedGlobal[@"masterEnabled"] boolValue];
        BOOL appOn = isInstagramFamilyBundle(bundleID)
            ? [loadedGlobal[@"enableIG"] boolValue]
            : [loadedGlobal[@"enableReddit"] boolValue];
        BOOL effectiveContOn = (settingsEntry && settingsEntry[@"enabled"] != nil)
            ? [settingsEntry[@"enabled"] boolValue]
            : ([diskLoaded isKindOfClass:[NSDictionary class]] && diskLoaded[@"enabled"] != nil
                ? [diskLoaded[@"enabled"] boolValue]
                : NO);
        s_shieldActive = (masterOn && appOn && effectiveContOn);
        profile[@"enabled"] = @(effectiveContOn);
        profile[@"masterEnabled"] = @(masterOn);
        profile[@"appEnabled"] = @(appOn);
        profile[@"effectiveShieldActive"] = @(s_shieldActive);
        if (loadedGlobal[@"showDebugBadge"] != nil) {
            profile[@"showDebugBadge"] = loadedGlobal[@"showDebugBadge"];
        }
    } else if ([diskLoaded isKindOfClass:[NSDictionary class]] && diskLoaded[@"effectiveShieldActive"] != nil) {
        s_shieldActive = [diskLoaded[@"effectiveShieldActive"] boolValue];
    } else {
        s_shieldActive = NO;
    }

    s_liveProfile = profile;
    if ([diskLoaded isKindOfClass:[NSDictionary class]] || settingsEntry != nil) {
        persistLocalProfileIfChanged(localPlistPath, diskLoaded);
    }

    s_cachedContainerName = [profile[@"containerName"] ?: @"Default" copy];
    s_showDebugBadge = [profile[@"showDebugBadge"] boolValue];

    // Flags por modulo (desacoplados)
    s_spoofIDs = s_shieldActive && (profile[@"spoofIDs"] == nil ? YES : [profile[@"spoofIDs"] boolValue]);
    s_spoofLocation = s_shieldActive && (profile[@"spoofLocation"] == nil ? YES : [profile[@"spoofLocation"] boolValue]);
    s_spoofHardware = s_shieldActive && (profile[@"spoofHardware"] == nil ? YES : [profile[@"spoofHardware"] boolValue]);
    s_spoofSecurity = s_shieldActive && (profile[@"spoofSecurity"] == nil ? YES : [profile[@"spoofSecurity"] boolValue]);

    // 1. Sincronizar Zona Horaria e Idioma primero (para que la curva de bateria use la hora local spoofeada)
    if (s_spoofLocation) {
        NSString *tzName = profile[@"timeZone"];
        if ([tzName isKindOfClass:[NSString class]] && tzName.length > 0 &&
            ![tzName hasPrefix:@"Sincronizando"] && ![tzName hasPrefix:@"Sin "]) {
            NSTimeZone *tzObj = [NSTimeZone timeZoneWithName:tzName];
            if (tzObj) {
                s_cachedTimeZoneObj = tzObj;
                if (s_cachedCFTimeZone) CFRelease(s_cachedCFTimeZone);
                s_cachedCFTimeZone = CFTimeZoneCreateWithName(kCFAllocatorDefault, (__bridge CFStringRef)tzName, true);
                setenv("TZ", [tzName UTF8String], 1);
                tzset();
                CFTimeZoneResetSystem();
                [NSTimeZone setDefaultTimeZone:tzObj];
            }
        }

        NSString *locID = ([profile[@"localeID"] isKindOfClass:[NSString class]] && [profile[@"localeID"] length] > 0)
            ? profile[@"localeID"]
            : @"en_US";
        s_cachedLocaleID = [locID copy];
        s_cachedLocaleObj = [NSLocale localeWithLocaleIdentifier:locID];
        if (s_cachedCFLocale) CFRelease(s_cachedCFLocale);
        s_cachedCFLocale = CFLocaleCreate(kCFAllocatorDefault, (__bridge CFStringRef)locID);

        NSString *lang = [locID stringByReplacingOccurrencesOfString:@"_" withString:@"-"];
        if ([lang caseInsensitiveCompare:@"en-US"] == NSOrderedSame) {
            s_cachedPreferredLangs = @[@"en-US"];
        } else {
            s_cachedPreferredLangs = @[lang, @"en-US"];
        }
    }

    // 2. Sensores con variacion organica determinista (coherente entre Instagram y Edits)
    float rawBat = profile[@"batteryLevel"] ? [profile[@"batteryLevel"] floatValue] : 0.62f;
    float rawBri = profile[@"brightness"] ? [profile[@"brightness"] floatValue] : 0.48f;
    float rawVol = profile[@"audioVolume"] ? [profile[@"audioVolume"] floatValue] : 0.40f;
    NSInteger rawPb = profile[@"pasteboardCount"] ? [profile[@"pasteboardCount"] integerValue] : 8;

    NSTimeZone *tzForBattery = s_cachedTimeZoneObj ?: [NSTimeZone systemTimeZone];
    s_sessionBatteryBase = computeOrganicBatteryBase(currentBootUUID, rawBat, nowEpoch, tzForBattery);

    long long hourBucket = (long long)(nowEpoch / 3600);
    uint64_t jSeed = deterministicHash64([NSString stringWithFormat:@"%@_%lld", currentBootUUID, hourBucket]);
    float briJitter = ((int)((jSeed >> 4) % 5ULL) - 2) * 0.01f;
    float volJitter = ((int)((jSeed >> 8) % 5ULL) - 2) * 0.01f;
    NSInteger pbJitter = (NSInteger)((jSeed >> 12) % 3ULL);

    s_sessionBrightness = clampFloat(rawBri + briJitter, 0.15f, 0.92f);
    s_sessionVolume = clampFloat(rawVol + volJitter, 0.10f, 0.90f);
    s_sessionPasteboardCount = MAX(1, rawPb + pbJitter);

    // Offset determinista de disco libre por contenedor (1.2 GB - 8.8 GB alineado a bloques de 4 KB)
    uint64_t diskSeed = deterministicHash64([NSString stringWithFormat:@"disk_%@", currentBootUUID]);
    uint64_t minDiskOff = 1200ULL * 1024ULL * 1024ULL;
    uint64_t spanDiskOff = 7600ULL * 1024ULL * 1024ULL;
    s_diskFreeOffsetBytes = (minDiskOff + (diskSeed % spanDiskOff)) & ~4095ULL;

    __atomic_store_n(&s_profileInitialized, YES, __ATOMIC_RELEASE);
    s_inInternalCall = NO;
    os_unfair_lock_unlock(&s_profileInitLock);
}

// ============================================================================
// TOAST DE DIAGNOSTICO OPCIONAL (APAGADO EN PRODUCCION, SIN VENTANA PERSISTENTE)
// ============================================================================
static void showOptionalDebugToast(int attempt) {
    if (s_toastShownThisSession) return;
    ensureProfileReadyInline();
    if (!s_showDebugBadge || !s_liveProfile) return;

    UIWindow *targetWin = nil;
    for (UIScene *scene in [UIApplication sharedApplication].connectedScenes) {
        if ([scene isKindOfClass:[UIWindowScene class]]) {
            UIWindowScene *ws = (UIWindowScene *)scene;
            for (UIWindow *w in ws.windows) {
                if (!w.hidden && w.alpha > 0.01 && w.bounds.size.width > 100) {
                    if (w.isKeyWindow || !targetWin) targetWin = w;
                }
            }
        }
    }

    if (!targetWin) {
        if (attempt < 8) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.4 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                showOptionalDebugToast(attempt + 1);
            });
        }
        return;
    }

    s_toastShownThisSession = YES;
    CGRect bounds = targetWin.bounds;
    UILabel *toast = [[UILabel alloc] initWithFrame:CGRectMake(20, 48, bounds.size.width - 40, 38)];
    toast.layer.cornerRadius = 10.0;
    toast.clipsToBounds = YES;
    toast.textAlignment = NSTextAlignmentCenter;
    toast.font = [UIFont boldSystemFontOfSize:11.5];
    toast.numberOfLines = 2;
    toast.textColor = [UIColor whiteColor];
    toast.userInteractionEnabled = NO;

    NSString *appTag = s_isEditsProcess ? @" [Edits ↔ IG]" : @"";
    if (s_shieldActive) {
        toast.backgroundColor = [UIColor colorWithRed:0.06 green:0.48 blue:0.24 alpha:0.92];
        toast.text = [NSString stringWithFormat:@"IGFarmShield • %@%@\nTZ: %@ • Bat: %d%%",
                      s_cachedContainerName,
                      appTag,
                      s_cachedTimeZoneObj ? s_cachedTimeZoneObj.name : @"Sistema",
                      (int)(s_sessionBatteryBase * 100.0f)];
    } else {
        toast.backgroundColor = [UIColor colorWithRed:0.40 green:0.40 blue:0.44 alpha:0.90];
        toast.text = [NSString stringWithFormat:@"IGFarmShield • %@%@ (En Pausa)", s_cachedContainerName, appTag];
    }

    [targetWin addSubview:toast];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.4 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [UIView animateWithDuration:0.3 animations:^{
            toast.alpha = 0.0;
        } completion:^(BOOL finished) {
            [toast removeFromSuperview];
        }];
    });
}

// ============================================================================
// HOOKS C DE ESPACIO DE USUARIO (COHERENCIA CON OBJECTIVE-C Y RED)
// ============================================================================
static int writeStringToSysctlBuffer(const char *str, void *oldp, size_t *oldlenp) {
    size_t len = strlen(str) + 1;
    if (oldp == NULL) {
        *oldlenp = len;
        return 0;
    }
    if (*oldlenp < len) {
        *oldlenp = len;
        errno = ENOMEM;
        return -1;
    }
    memcpy(oldp, str, len);
    *oldlenp = len;
    return 0;
}

static int writeBootTimeToSysctlBuffer(void *oldp, size_t *oldlenp) {
    size_t len = sizeof(struct timeval);
    if (oldp == NULL) {
        *oldlenp = len;
        return 0;
    }
    if (*oldlenp < len) {
        *oldlenp = len;
        errno = ENOMEM;
        return -1;
    }
    struct timeval tv;
    tv.tv_sec = s_spoofedBootSec;
    tv.tv_usec = s_spoofedBootUsec;
    memcpy(oldp, &tv, len);
    *oldlenp = len;
    return 0;
}

static inline long long clockOffsetForClockID(clockid_t clk_id) {
#ifdef CLOCK_MONOTONIC
    if (clk_id == CLOCK_MONOTONIC) return s_bootOffsetSec;
#endif
#ifdef CLOCK_MONOTONIC_RAW
    if (clk_id == CLOCK_MONOTONIC_RAW) return s_bootOffsetSec;
#endif
#ifdef CLOCK_MONOTONIC_RAW_APPROX
    if (clk_id == CLOCK_MONOTONIC_RAW_APPROX) return s_bootOffsetSec;
#endif
#ifdef CLOCK_BOOTTIME
    if (clk_id == CLOCK_BOOTTIME) return s_bootOffsetSec;
#endif
#ifdef CLOCK_UPTIME_RAW
    if (clk_id == CLOCK_UPTIME_RAW) return s_awakeOffsetSec;
#endif
#ifdef CLOCK_UPTIME_RAW_APPROX
    if (clk_id == CLOCK_UPTIME_RAW_APPROX) return s_awakeOffsetSec;
#endif
    return 0;
}

static int custom_clock_gettime(clockid_t clk_id, struct timespec *tp) {
    if (!orig_clock_gettime) return -1;
    int rc = orig_clock_gettime(clk_id, tp);
    if (rc == 0 && tp && !s_inInternalCall && isProfileReadyAcquire() && s_spoofIDs) {
        long long addSec = clockOffsetForClockID(clk_id);
        if (addSec > 0) {
            tp->tv_sec += (time_t)addSec;
        }
    }
    return rc;
}

static uint64_t custom_clock_gettime_nsec_np(clockid_t clk_id) {
    if (!orig_clock_gettime_nsec_np) return 0;
    uint64_t ns = orig_clock_gettime_nsec_np(clk_id);
    if (ns > 0 && !s_inInternalCall && isProfileReadyAcquire() && s_spoofIDs) {
        long long addSec = clockOffsetForClockID(clk_id);
        if (addSec > 0) {
            ns += (uint64_t)addSec * 1000000000ULL;
        }
    }
    return ns;
}

static int custom_sysctlbyname(const char *name, void *oldp, size_t *oldlenp, void *newp, size_t newlen) {
    if (!orig_sysctlbyname) return -1;
    if (name && oldlenp && newp == NULL && !s_inInternalCall) {
        ensureProfileReadyInline();
        if (s_spoofIDs) {
            if (strcmp(name, "kern.bootsessionuuid") == 0 && s_cachedBootUUIDC[0] != '\0') {
                return writeStringToSysctlBuffer(s_cachedBootUUIDC, oldp, oldlenp);
            }
            if (strcmp(name, "kern.boottime") == 0 && s_spoofedBootSec > 0) {
                return writeBootTimeToSysctlBuffer(oldp, oldlenp);
            }
            if (strcmp(name, "kern.hostname") == 0) {
                return writeStringToSysctlBuffer("iPhone", oldp, oldlenp);
            }
        }
    }
    return orig_sysctlbyname(name, oldp, oldlenp, newp, newlen);
}

static int custom_sysctl(int *name, u_int namelen, void *oldp, size_t *oldlenp, void *newp, size_t newlen) {
    if (!orig_sysctl) return -1;
    if (name && namelen == 2 && name[0] == CTL_KERN && oldlenp && newp == NULL && !s_inInternalCall) {
        ensureProfileReadyInline();
        if (s_spoofIDs) {
            if (name[1] == KERN_BOOTTIME && s_spoofedBootSec > 0) {
                return writeBootTimeToSysctlBuffer(oldp, oldlenp);
            }
            if (name[1] == KERN_HOSTNAME) {
                return writeStringToSysctlBuffer("iPhone", oldp, oldlenp);
            }
        }
    }
    return orig_sysctl(name, namelen, oldp, oldlenp, newp, newlen);
}

static int custom_gethostname(char *name, size_t namelen) {
    if (!orig_gethostname) return -1;
    if (name && namelen > 0 && !s_inInternalCall) {
        ensureProfileReadyInline();
        if (s_spoofIDs) {
            strlcpy(name, "iPhone", namelen);
            return 0;
        }
    }
    return orig_gethostname(name, namelen);
}

static char *custom_getenv(const char *name) {
    if (!orig_getenv) return NULL;
    if (name && !s_inInternalCall && isSensitiveEnvVarName(name)) {
        ensureProfileReadyInline();
        if (s_spoofSecurity) {
            return NULL;
        }
    }
    return orig_getenv(name);
}

// Oculta interfaces tunel (utun/tun/tap/ppp/wg) preservando siempre el puntero base para freeifaddrs()
static int custom_getifaddrs(struct ifaddrs **ifap) {
    if (!orig_getifaddrs) return -1;
    int rc = orig_getifaddrs(ifap);
    if (rc != 0 || !ifap || !*ifap || s_inInternalCall || !isProfileReadyAcquire() || !s_spoofSecurity) {
        return rc;
    }

    struct ifaddrs *head = *ifap;
    if (head->ifa_name && isVPNInterfaceNameC(head->ifa_name)) {
        struct ifaddrs *good = head->ifa_next;
        while (good && good->ifa_name && isVPNInterfaceNameC(good->ifa_name)) {
            good = good->ifa_next;
        }
        if (good) {
            *head = *good;
        }
    }

    struct ifaddrs *prev = head;
    struct ifaddrs *cur = head->ifa_next;
    while (cur) {
        if (cur->ifa_name && isVPNInterfaceNameC(cur->ifa_name)) {
            prev->ifa_next = cur->ifa_next;
            cur = prev->ifa_next;
        } else {
            prev = cur;
            cur = cur->ifa_next;
        }
    }
    return rc;
}

// Limpia unicamente las claves de tunel en __SCOPED__ sin romper el enrutamiento real del proxy
static CFDictionaryRef custom_CFNetworkCopySystemProxySettings(void) {
    CFDictionaryRef orig = orig_CFNetworkCopySystemProxySettings ? orig_CFNetworkCopySystemProxySettings() : NULL;
    if (!orig || s_inInternalCall || !isProfileReadyAcquire() || !s_spoofSecurity) {
        return orig;
    }

    NSDictionary *dict = (__bridge NSDictionary *)orig;
    NSDictionary *scoped = [dict[@"__SCOPED__"] isKindOfClass:[NSDictionary class]] ? dict[@"__SCOPED__"] : nil;
    if (!scoped || scoped.count == 0) {
        return orig;
    }

    BOOL hasTunnelKey = NO;
    for (id key in scoped) {
        if ([key isKindOfClass:[NSString class]] && isVPNInterfaceNameC([(NSString *)key UTF8String])) {
            hasTunnelKey = YES;
            break;
        }
    }
    if (!hasTunnelKey) {
        return orig;
    }

    NSMutableDictionary *mutableDict = [dict mutableCopy];
    NSMutableDictionary *cleanScoped = [scoped mutableCopy];
    for (id key in [scoped allKeys]) {
        if ([key isKindOfClass:[NSString class]] && isVPNInterfaceNameC([(NSString *)key UTF8String])) {
            [cleanScoped removeObjectForKey:key];
        }
    }
    mutableDict[@"__SCOPED__"] = cleanScoped;
    CFRelease(orig);
    return (__bridge_retained CFDictionaryRef)mutableDict;
}

static CFPropertyListRef custom_CFPreferencesCopyAppValue(CFStringRef key, CFStringRef applicationID) {
    if (key && !s_inInternalCall && isProfileReadyAcquire() && s_spoofLocation) {
        if (CFStringCompare(key, CFSTR("AppleLanguages"), 0) == kCFCompareEqualTo && s_cachedPreferredLangs) {
            return CFRetain((__bridge CFArrayRef)s_cachedPreferredLangs);
        }
        if (CFStringCompare(key, CFSTR("AppleLocale"), 0) == kCFCompareEqualTo && s_cachedLocaleID) {
            return CFRetain((__bridge CFStringRef)s_cachedLocaleID);
        }
    }
    return orig_CFPreferencesCopyAppValue ? orig_CFPreferencesCopyAppValue(key, applicationID) : NULL;
}

static CFTimeZoneRef custom_CFTimeZoneCopySystem(void) {
    if (!s_inInternalCall) {
        ensureProfileReadyInline();
        if (s_spoofLocation && s_cachedCFTimeZone) {
            return (CFTimeZoneRef)CFRetain(s_cachedCFTimeZone);
        }
    }
    return orig_CFTimeZoneCopySystem ? orig_CFTimeZoneCopySystem() : NULL;
}

static CFTimeZoneRef custom_CFTimeZoneCopyDefault(void) {
    if (!s_inInternalCall) {
        ensureProfileReadyInline();
        if (s_spoofLocation && s_cachedCFTimeZone) {
            return (CFTimeZoneRef)CFRetain(s_cachedCFTimeZone);
        }
    }
    return orig_CFTimeZoneCopyDefault ? orig_CFTimeZoneCopyDefault() : NULL;
}

static CFLocaleRef custom_CFLocaleCopyCurrent(void) {
    if (!s_inInternalCall) {
        ensureProfileReadyInline();
        if (s_spoofLocation && s_cachedCFLocale) {
            return (CFLocaleRef)CFRetain(s_cachedCFLocale);
        }
    }
    return orig_CFLocaleCopyCurrent ? orig_CFLocaleCopyCurrent() : NULL;
}

static CFArrayRef custom_CFLocaleCopyPreferredLanguages(void) {
    if (!s_inInternalCall) {
        ensureProfileReadyInline();
        if (s_spoofLocation && s_cachedPreferredLangs) {
            return (CFArrayRef)CFRetain((__bridge CFArrayRef)s_cachedPreferredLangs);
        }
    }
    return orig_CFLocaleCopyPreferredLanguages ? orig_CFLocaleCopyPreferredLanguages() : NULL;
}

// ============================================================================
// HOOKS OBJECTIVE-C (AISLAMIENTO POR CONTENEDOR)
// ============================================================================
%hook UIApplication
- (instancetype)init {
    ensureProfileReadyInline();
    return %orig;
}
- (BOOL)canOpenURL:(NSURL *)url {
    if (url && !s_inInternalCall && isProfileReadyAcquire() && s_spoofSecurity) {
        if (isJailbreakURLScheme(url.scheme)) {
            return NO;
        }
    }
    return %orig;
}
%end

%hook UIDevice
- (NSString *)name {
    ensureProfileReadyInline();
    if (!s_spoofIDs) return %orig;
    return @"iPhone";
}
- (float)batteryLevel {
    ensureProfileReadyInline();
    if (!s_spoofHardware || s_inInternalCall) return %orig;
    if (![self isBatteryMonitoringEnabled]) return -1.0f;

    NSTimeInterval elapsedMinutes = (CFAbsoluteTimeGetCurrent() + kCFAbsoluteTimeIntervalSince1970 - s_sessionStartEpoch) / 60.0;
    if (elapsedMinutes < 0.0) elapsedMinutes = 0.0;
    float drop = (float)((int)(elapsedMinutes / 12.0)) * 0.01f;
    return MAX(0.15f, s_sessionBatteryBase - drop);
}
- (UIDeviceBatteryState)batteryState {
    ensureProfileReadyInline();
    if (!s_spoofHardware || s_inInternalCall) return %orig;
    if (![self isBatteryMonitoringEnabled]) return UIDeviceBatteryStateUnknown;
    return UIDeviceBatteryStateUnplugged;
}
%end

%hook AVAudioSession
- (float)outputVolume {
    ensureProfileReadyInline();
    if (!s_spoofHardware || s_inInternalCall) return %orig;
    return s_sessionVolume;
}
%end

%hook UIScreen
- (CGFloat)brightness {
    ensureProfileReadyInline();
    if (!s_spoofHardware || s_inInternalCall) return %orig;
    return s_sessionBrightness;
}
%end

// Contador aislado por contenedor con incremento natural si se copia dentro de la sesion
%hook UIPasteboard
- (NSInteger)changeCount {
    ensureProfileReadyInline();
    if (!s_spoofHardware && !s_spoofSecurity) return %orig;
    NSInteger realCount = %orig;
    if (s_launchPasteboardCount < 0) {
        s_launchPasteboardCount = realCount;
    }
    NSInteger delta = realCount - s_launchPasteboardCount;
    if (delta < 0) {
        s_launchPasteboardCount = realCount;
        delta = 0;
    }
    return s_sessionPasteboardCount + delta;
}
%end

%hook NSProcessInfo
- (NSString *)hostName {
    ensureProfileReadyInline();
    if (s_spoofIDs) {
        return @"iPhone.local";
    }
    return %orig;
}
- (NSTimeInterval)systemUptime {
    ensureProfileReadyInline();
    if (s_spoofIDs && s_spoofedBootSec > 0 && !s_inInternalCall) {
        return computeSpoofedSystemUptime();
    }
    return %orig;
}
- (NSDictionary<NSString *, NSString *> *)environment {
    ensureProfileReadyInline();
    NSDictionary *orig = %orig;
    if (!s_spoofSecurity || !orig || s_inInternalCall) return orig;

    NSMutableDictionary *cleanEnv = [orig mutableCopy];
    for (NSString *k in [orig allKeys]) {
        if ([k isEqualToString:@"DYLD_INSERT_LIBRARIES"] ||
            [k isEqualToString:@"_MSSafeMode"] ||
            [k isEqualToString:@"_SafeMode"] ||
            [k hasPrefix:@"CRANE_"]) {
            [cleanEnv removeObjectForKey:k];
        }
    }
    return cleanEnv;
}
%end

%hook NSTimeZone
+ (NSTimeZone *)systemTimeZone {
    ensureProfileReadyInline();
    if (!s_spoofLocation || s_inInternalCall || !s_cachedTimeZoneObj) return %orig;
    return s_cachedTimeZoneObj;
}
+ (NSTimeZone *)localTimeZone {
    ensureProfileReadyInline();
    if (!s_spoofLocation || s_inInternalCall || !s_cachedTimeZoneObj) return %orig;
    return s_cachedTimeZoneObj;
}
+ (NSTimeZone *)defaultTimeZone {
    ensureProfileReadyInline();
    if (!s_spoofLocation || s_inInternalCall || !s_cachedTimeZoneObj) return %orig;
    return s_cachedTimeZoneObj;
}
%end

%hook NSLocale
+ (NSLocale *)currentLocale {
    ensureProfileReadyInline();
    if (!s_spoofLocation || s_inInternalCall || !s_cachedLocaleObj) return %orig;
    return s_cachedLocaleObj;
}
+ (NSLocale *)autoupdatingCurrentLocale {
    ensureProfileReadyInline();
    if (!s_spoofLocation || s_inInternalCall || !s_cachedLocaleObj) return %orig;
    return s_cachedLocaleObj;
}
+ (NSArray<NSString *> *)preferredLanguages {
    ensureProfileReadyInline();
    if (!s_spoofLocation || s_inInternalCall || !s_cachedPreferredLangs) return %orig;
    return s_cachedPreferredLangs;
}
%end

%hook NSCalendar
+ (NSCalendar *)currentCalendar {
    NSCalendar *cal = %orig;
    if (!s_inInternalCall && isProfileReadyAcquire() && s_spoofLocation && cal) {
        BOOL tzDiff = (s_cachedTimeZoneObj && ![cal.timeZone.name isEqualToString:s_cachedTimeZoneObj.name]);
        BOOL locDiff = (s_cachedLocaleID && ![cal.locale.localeIdentifier isEqualToString:s_cachedLocaleID]);
        if (tzDiff || locDiff) {
            NSCalendar *adjusted = [cal copy];
            if (s_cachedTimeZoneObj) adjusted.timeZone = s_cachedTimeZoneObj;
            if (s_cachedLocaleObj) adjusted.locale = s_cachedLocaleObj;
            return adjusted;
        }
    }
    return cal;
}
+ (NSCalendar *)autoupdatingCurrentCalendar {
    NSCalendar *cal = %orig;
    if (!s_inInternalCall && isProfileReadyAcquire() && s_spoofLocation && cal) {
        BOOL tzDiff = (s_cachedTimeZoneObj && ![cal.timeZone.name isEqualToString:s_cachedTimeZoneObj.name]);
        BOOL locDiff = (s_cachedLocaleID && ![cal.locale.localeIdentifier isEqualToString:s_cachedLocaleID]);
        if (tzDiff || locDiff) {
            NSCalendar *adjusted = [cal copy];
            if (s_cachedTimeZoneObj) adjusted.timeZone = s_cachedTimeZoneObj;
            if (s_cachedLocaleObj) adjusted.locale = s_cachedLocaleObj;
            return adjusted;
        }
    }
    return cal;
}
%end

// Paridad de idioma en NSUserDefaults con inicializacion temprana garantizada
%hook NSUserDefaults
- (id)objectForKey:(NSString *)defaultName {
    if (defaultName && !s_inInternalCall) {
        BOOL isLangs = [defaultName isEqualToString:@"AppleLanguages"];
        BOOL isLoc = !isLangs && [defaultName isEqualToString:@"AppleLocale"];
        if (isLangs || isLoc) {
            ensureProfileReadyInline();
            if (s_spoofLocation) {
                if (isLangs && s_cachedPreferredLangs) return s_cachedPreferredLangs;
                if (isLoc && s_cachedLocaleID) return s_cachedLocaleID;
            }
        }
    }
    return %orig;
}
- (NSArray *)arrayForKey:(NSString *)defaultName {
    if (defaultName && !s_inInternalCall && [defaultName isEqualToString:@"AppleLanguages"]) {
        ensureProfileReadyInline();
        if (s_spoofLocation && s_cachedPreferredLangs) {
            return s_cachedPreferredLangs;
        }
    }
    return %orig;
}
- (NSArray<NSString *> *)stringArrayForKey:(NSString *)defaultName {
    if (defaultName && !s_inInternalCall && [defaultName isEqualToString:@"AppleLanguages"]) {
        ensureProfileReadyInline();
        if (s_spoofLocation && s_cachedPreferredLangs) {
            return s_cachedPreferredLangs;
        }
    }
    return %orig;
}
- (NSString *)stringForKey:(NSString *)defaultName {
    if (defaultName && !s_inInternalCall && [defaultName isEqualToString:@"AppleLocale"]) {
        ensureProfileReadyInline();
        if (s_spoofLocation && s_cachedLocaleID) {
            return s_cachedLocaleID;
        }
    }
    return %orig;
}
%end

// Ocultacion de archivo local, rutas JB y jitter de espacio libre en disco
%hook NSFileManager
- (BOOL)fileExistsAtPath:(NSString *)path {
    if (!s_inInternalCall && (isOwnConfigPath(path) || isJailbreakArtifactPath(path))) {
        ensureProfileReadyInline();
        if (s_spoofSecurity) return NO;
    }
    return %orig;
}
- (BOOL)fileExistsAtPath:(NSString *)path isDirectory:(BOOL *)isDirectory {
    if (!s_inInternalCall && (isOwnConfigPath(path) || isJailbreakArtifactPath(path))) {
        ensureProfileReadyInline();
        if (s_spoofSecurity) return NO;
    }
    return %orig;
}
- (NSDictionary<NSFileAttributeKey, id> *)attributesOfItemAtPath:(NSString *)path error:(NSError * _Nullable *)error {
    if (!s_inInternalCall && (isOwnConfigPath(path) || isJailbreakArtifactPath(path))) {
        ensureProfileReadyInline();
        if (s_spoofSecurity) {
            if (error) *error = [NSError errorWithDomain:NSCocoaErrorDomain code:NSFileReadNoSuchFileError userInfo:nil];
            return nil;
        }
    }
    return %orig;
}
- (NSArray<NSString *> *)contentsOfDirectoryAtPath:(NSString *)path error:(NSError * _Nullable *)error {
    NSArray<NSString *> *orig = %orig;
    if (!s_inInternalCall && orig && orig.count > 0 && [orig containsObject:LOCAL_PROFILE_FILENAME]) {
        ensureProfileReadyInline();
        if (s_spoofSecurity) {
            NSMutableArray<NSString *> *filtered = [orig mutableCopy];
            [filtered removeObject:LOCAL_PROFILE_FILENAME];
            return filtered;
        }
    }
    return orig;
}
- (NSDictionary<NSFileAttributeKey, id> *)attributesOfFileSystemForPath:(NSString *)path error:(NSError * _Nullable *)error {
    NSDictionary<NSFileAttributeKey, id> *orig = %orig;
    if (!orig || s_inInternalCall || !isProfileReadyAcquire() || !s_spoofHardware || s_diskFreeOffsetBytes == 0) {
        return orig;
    }
    NSNumber *freeNum = orig[NSFileSystemFreeSize];
    if (![freeNum isKindOfClass:[NSNumber class]]) return orig;

    uint64_t realFree = [freeNum unsignedLongLongValue];
    uint64_t adjFree = adjustFreeDiskBytes(realFree);
    if (adjFree == realFree) return orig;

    NSMutableDictionary *mut = [orig mutableCopy];
    mut[NSFileSystemFreeSize] = @(adjFree);
    return mut;
}
%end

%hook NSURL
- (BOOL)getResourceValue:(id *)value forKey:(NSURLResourceKey)key error:(NSError **)error {
    BOOL ok = %orig;
    if (ok && value && *value && !s_inInternalCall && isProfileReadyAcquire() && s_spoofHardware && s_diskFreeOffsetBytes > 0) {
        if (isFreeCapacityResourceKey(key) && [*value isKindOfClass:[NSNumber class]]) {
            uint64_t realFree = [(NSNumber *)(*value) unsignedLongLongValue];
            uint64_t adjFree = adjustFreeDiskBytes(realFree);
            if (adjFree != realFree) {
                *value = @(adjFree);
            }
        }
    }
    return ok;
}
- (NSDictionary<NSURLResourceKey, id> *)resourceValuesForKeys:(NSArray<NSURLResourceKey> *)keys error:(NSError **)error {
    NSDictionary<NSURLResourceKey, id> *orig = %orig;
    if (!orig || orig.count == 0 || s_inInternalCall || !isProfileReadyAcquire() || !s_spoofHardware || s_diskFreeOffsetBytes == 0) {
        return orig;
    }
    NSMutableDictionary *mut = nil;
    for (NSURLResourceKey k in orig) {
        if (isFreeCapacityResourceKey(k) && [orig[k] isKindOfClass:[NSNumber class]]) {
            uint64_t realFree = [orig[k] unsignedLongLongValue];
            uint64_t adjFree = adjustFreeDiskBytes(realFree);
            if (adjFree != realFree) {
                if (!mut) mut = [orig mutableCopy];
                mut[k] = @(adjFree);
            }
        }
    }
    return mut ?: orig;
}
%end

%ctor {
    // Cargar perfil en fase monohilo (dyld) antes de activar hooks: evita carreras POSIX en setenv("TZ")
    ensureProfileLoaded();

    void *symSysctlbyname = dlsym(RTLD_DEFAULT, "sysctlbyname");
    if (symSysctlbyname) MSHookFunction(symSysctlbyname, (void *)custom_sysctlbyname, (void **)&orig_sysctlbyname);

    void *symSysctl = dlsym(RTLD_DEFAULT, "sysctl");
    if (symSysctl) MSHookFunction(symSysctl, (void *)custom_sysctl, (void **)&orig_sysctl);

    void *symGethostname = dlsym(RTLD_DEFAULT, "gethostname");
    if (symGethostname) MSHookFunction(symGethostname, (void *)custom_gethostname, (void **)&orig_gethostname);

    void *symGetenv = dlsym(RTLD_DEFAULT, "getenv");
    if (symGetenv) MSHookFunction(symGetenv, (void *)custom_getenv, (void **)&orig_getenv);

    void *symGetifaddrs = dlsym(RTLD_DEFAULT, "getifaddrs");
    if (symGetifaddrs) MSHookFunction(symGetifaddrs, (void *)custom_getifaddrs, (void **)&orig_getifaddrs);

    void *symClockGettime = dlsym(RTLD_DEFAULT, "clock_gettime");
    if (symClockGettime) MSHookFunction(symClockGettime, (void *)custom_clock_gettime, (void **)&orig_clock_gettime);

    void *symClockGettimeNsec = dlsym(RTLD_DEFAULT, "clock_gettime_nsec_np");
    if (symClockGettimeNsec) MSHookFunction(symClockGettimeNsec, (void *)custom_clock_gettime_nsec_np, (void **)&orig_clock_gettime_nsec_np);

    void *symCFNetProxy = dlsym(RTLD_DEFAULT, "CFNetworkCopySystemProxySettings");
    if (symCFNetProxy) MSHookFunction(symCFNetProxy, (void *)custom_CFNetworkCopySystemProxySettings, (void **)&orig_CFNetworkCopySystemProxySettings);

    void *symCFPrefApp = dlsym(RTLD_DEFAULT, "CFPreferencesCopyAppValue");
    if (symCFPrefApp) MSHookFunction(symCFPrefApp, (void *)custom_CFPreferencesCopyAppValue, (void **)&orig_CFPreferencesCopyAppValue);

    void *symCFTimeZoneSys = dlsym(RTLD_DEFAULT, "CFTimeZoneCopySystem");
    if (symCFTimeZoneSys) MSHookFunction(symCFTimeZoneSys, (void *)custom_CFTimeZoneCopySystem, (void **)&orig_CFTimeZoneCopySystem);

    void *symCFTimeZoneDef = dlsym(RTLD_DEFAULT, "CFTimeZoneCopyDefault");
    if (symCFTimeZoneDef) MSHookFunction(symCFTimeZoneDef, (void *)custom_CFTimeZoneCopyDefault, (void **)&orig_CFTimeZoneCopyDefault);

    void *symCFLocaleCur = dlsym(RTLD_DEFAULT, "CFLocaleCopyCurrent");
    if (symCFLocaleCur) MSHookFunction(symCFLocaleCur, (void *)custom_CFLocaleCopyCurrent, (void **)&orig_CFLocaleCopyCurrent);

    void *symCFLocaleLangs = dlsym(RTLD_DEFAULT, "CFLocaleCopyPreferredLanguages");
    if (symCFLocaleLangs) MSHookFunction(symCFLocaleLangs, (void *)custom_CFLocaleCopyPreferredLanguages, (void **)&orig_CFLocaleCopyPreferredLanguages);

    %init;

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        showOptionalDebugToast(0);
    });
}
