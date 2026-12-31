#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <CoreFoundation/CoreFoundation.h>
#import <QuartzCore/QuartzCore.h>
#import <AVFoundation/AVFoundation.h>
#import <sys/types.h>
#import <sys/time.h>
#import <sys/sysctl.h>
#import <sys/socket.h>
#import <netinet/in.h>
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
static BOOL s_ctorFinished = NO;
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

static float s_sessionBatteryBase = 0.62f;
static float s_sessionBrightness = 0.48f;
static float s_sessionVolume = 0.40f;
static NSInteger s_sessionPasteboardCount = 8;
static NSInteger s_launchPasteboardCount = -1;
static uint64_t s_diskFreeOffsetBytes = 0;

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

// Hooks C seguros en ElleKit ARM64 (sin funciones hoja de reloj ni bloqueo de dyld)
static int (*orig_sysctlbyname)(const char *, void *, size_t *, void *, size_t) = NULL;
static int (*orig_sysctl)(int *, u_int, void *, size_t *, void *, size_t) = NULL;
static int (*orig_gethostname)(char *, size_t) = NULL;
static char *(*orig_getenv)(const char *) = NULL;
static int (*orig_getifaddrs)(struct ifaddrs **) = NULL;
static CFTimeZoneRef (*orig_CFTimeZoneCopySystem)(void) = NULL;
static CFTimeZoneRef (*orig_CFTimeZoneCopyDefault)(void) = NULL;
static CFLocaleRef (*orig_CFLocaleCopyCurrent)(void) = NULL;
static CFArrayRef (*orig_CFLocaleCopyPreferredLanguages)(void) = NULL;

static void ensureProfileLoaded(void);

static inline BOOL isCtorFinishedAcquire(void) {
    return __atomic_load_n(&s_ctorFinished, __ATOMIC_ACQUIRE);
}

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

// Filtra tuneles VPN activos (Shadowrocket IPv4 / IPv6 global) dejando intactas utun link-local nativas de iOS
static inline BOOL isShadowrocketOrVPNIfa(const struct ifaddrs *ifa) {
    if (!ifa || !ifa->ifa_name || ifa->ifa_name[0] == '\0') return NO;
    const char *name = ifa->ifa_name;

    if (strncasecmp(name, "tun", 3) == 0 ||
        strncasecmp(name, "tap", 3) == 0 ||
        strncasecmp(name, "ppp", 3) == 0 ||
        strncasecmp(name, "wg", 2) == 0) {
        return YES;
    }

    if (strncasecmp(name, "utun", 4) == 0 && ifa->ifa_addr) {
        sa_family_t fam = ifa->ifa_addr->sa_family;
        if (fam == AF_INET) {
            return YES;
        }
        if (fam == AF_INET6) {
            const struct sockaddr_in6 *sin6 = (const struct sockaddr_in6 *)ifa->ifa_addr;
            if (!IN6_IS_ADDR_LINKLOCAL(&sin6->sin6_addr)) {
                return YES;
            }
        }
    }
    return NO;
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
            [s isEqualToString:@"trollstore"]);
}

static BOOL isInstagramFamilyBundle(NSString *bundleID) {
    if (!bundleID) return NO;
    return ([bundleID caseInsensitiveCompare:BUNDLE_ID_INSTAGRAM] == NSOrderedSame ||
            [bundleID caseInsensitiveCompare:BUNDLE_ID_EDITS] == NSOrderedSame);
}

// Compara locale ignorando sufijos de iOS (@calendar=gregorian, @rg=...) para evitar copias en cada scroll
static BOOL localeMatchesTarget(NSLocale *loc, NSString *targetID) {
    if (!loc || targetID.length == 0) return YES;
    NSString *curID = loc.localeIdentifier;
    if (!curID || curID.length == 0) return NO;
    if ([curID caseInsensitiveCompare:targetID] == NSOrderedSame) return YES;
    NSRange atRange = [curID rangeOfString:@"@"];
    if (atRange.location != NSNotFound) {
        NSString *baseID = [curID substringToIndex:atRange.location];
        if ([baseID caseInsensitiveCompare:targetID] == NSOrderedSame) return YES;
    }
    return NO;
}

static uint64_t adjustFreeDiskBytes(uint64_t realFree) {
    static const uint64_t kMinSafeFreeBytes = 2ULL * 1024ULL * 1024ULL * 1024ULL;
    if (s_diskFreeOffsetBytes == 0 || realFree <= kMinSafeFreeBytes) return realFree;
    if (realFree > s_diskFreeOffsetBytes + kMinSafeFreeBytes) {
        return realFree - s_diskFreeOffsetBytes;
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

    int wakeHour = 6 + (int)(dSeed % 5ULL);
    float morningCharge = 0.84f + ((float)((dSeed >> 4) % 13ULL) * 0.01f);
    float drainPerHour = 0.032f + ((float)((dSeed >> 10) % 21ULL) * 0.001f);
    BOOL middayTopUp = (((dSeed >> 16) % 3ULL) == 0ULL);
    int topUpHour = 14 + (int)((dSeed >> 18) % 5ULL);
    float topUpGain = 0.22f + ((float)((dSeed >> 22) % 18ULL) * 0.01f);

    int hoursSinceWake = localHour - wakeHour;
    if (hoursSinceWake < 0) hoursSinceWake += 24;

    float level = morningCharge - ((float)hoursSinceWake * drainPerHour);
    if (middayTopUp && localHour >= topUpHour && localHour <= 23) {
        level += topUpGain;
    }

    uint64_t hSeed = deterministicHash64([NSString stringWithFormat:@"%@_%lld_%d", dayKey, localDay, localHour]);
    float micro = ((int)(hSeed % 3ULL) - 1) * 0.01f;
    return clampFloat(level + micro, 0.19f, 0.96f);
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

static void ensureProfileLoaded(void) {
    if (isProfileReadyAcquire() || s_inInternalCall) return;
    os_unfair_lock_lock(&s_profileInitLock);
    if (isProfileReadyAcquire()) {
        os_unfair_lock_unlock(&s_profileInitLock);
        return;
    }
    s_inInternalCall = YES;

    s_sessionStartEpoch = CFAbsoluteTimeGetCurrent() + kCFAbsoluteTimeIntervalSince1970;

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

    // Boot Session UUID aislado por contenedor (sin alterar boottime/uptime para 100% coherencia con relojes del kernel)
    NSString *currentBootUUID = profile[@"bootSessionUUID"] ?: [[NSUUID UUID] UUIDString];
    strlcpy(s_cachedBootUUIDC, [currentBootUUID UTF8String], sizeof(s_cachedBootUUIDC));
    time_t nowEpoch = time(NULL);

    // Resolver activacion en modo fail-closed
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

    // 1. Sincronizar Zona Horaria e Idioma primero (para que la curva de bateria use la hora local del proxy)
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

    // 2. Sensores con curva diaria organica (coherente entre Instagram y Edits)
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

    // Offset determinista de disco libre por contenedor (1.2 GB - 8.8 GB alineado a 4 KB)
    uint64_t diskSeed = deterministicHash64([NSString stringWithFormat:@"disk_%@", currentBootUUID]);
    uint64_t minDiskOff = 1200ULL * 1024ULL * 1024ULL;
    uint64_t spanDiskOff = 7600ULL * 1024ULL * 1024ULL;
    s_diskFreeOffsetBytes = (minDiskOff + (diskSeed % spanDiskOff)) & ~4095ULL;

    __atomic_store_n(&s_profileInitialized, YES, __ATOMIC_RELEASE);
    s_inInternalCall = NO;
    os_unfair_lock_unlock(&s_profileInitLock);
}

// ============================================================================
// TOAST DE DIAGNOSTICO OPCIONAL (APAGADO EN PRODUCCION)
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

static int custom_sysctlbyname(const char *name, void *oldp, size_t *oldlenp, void *newp, size_t newlen) {
    if (!orig_sysctlbyname) return -1;
    if (name && oldlenp && newp == NULL && !s_inInternalCall) {
        ensureProfileReadyInline();
        if (s_spoofIDs) {
            if (strcmp(name, "kern.bootsessionuuid") == 0 && s_cachedBootUUIDC[0] != '\0') {
                return writeStringToSysctlBuffer(s_cachedBootUUIDC, oldp, oldlenp);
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
    if (name && namelen == 2 && name[0] == CTL_KERN && name[1] == KERN_HOSTNAME &&
        oldlenp && newp == NULL && !s_inInternalCall) {
        ensureProfileReadyInline();
        if (s_spoofIDs) {
            return writeStringToSysctlBuffer("iPhone", oldp, oldlenp);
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

// Lock-free: solo filtra tras cargar el perfil, nunca bloquea dyld ni el arranque de Crane
static char *custom_getenv(const char *name) {
    if (!orig_getenv) return NULL;
    if (name && !s_inInternalCall && isProfileReadyAcquire() && s_spoofSecurity && isSensitiveEnvVarName(name)) {
        return NULL;
    }
    return orig_getenv(name);
}

// Oculta tuneles activos de Shadowrocket preservando siempre el puntero base para freeifaddrs()
static int custom_getifaddrs(struct ifaddrs **ifap) {
    if (!orig_getifaddrs) return -1;
    int rc = orig_getifaddrs(ifap);
    if (rc != 0 || !ifap || !*ifap || s_inInternalCall || !isProfileReadyAcquire() || !s_spoofSecurity) {
        return rc;
    }

    struct ifaddrs *head = *ifap;
    if (isShadowrocketOrVPNIfa(head)) {
        struct ifaddrs *good = head->ifa_next;
        while (good && isShadowrocketOrVPNIfa(good)) {
            good = good->ifa_next;
        }
        if (good) {
            *head = *good;
        }
    }

    struct ifaddrs *prev = head;
    struct ifaddrs *cur = head->ifa_next;
    while (cur) {
        if (isShadowrocketOrVPNIfa(cur)) {
            prev->ifa_next = cur->ifa_next;
            cur = prev->ifa_next;
        } else {
            prev = cur;
            cur = cur->ifa_next;
        }
    }
    return rc;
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
        BOOL locDiff = (s_cachedLocaleID && !localeMatchesTarget(cal.locale, s_cachedLocaleID));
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
        BOOL locDiff = (s_cachedLocaleID && !localeMatchesTarget(cal.locale, s_cachedLocaleID));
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

// Paridad de idioma en NSUserDefaults: dispara carga temprana solo tras terminar %ctor (Crane ya listo)
%hook NSUserDefaults
- (id)objectForKey:(NSString *)defaultName {
    if (defaultName && !s_inInternalCall) {
        BOOL isLangs = [defaultName isEqualToString:@"AppleLanguages"];
        BOOL isLoc = !isLangs && [defaultName isEqualToString:@"AppleLocale"];
        if ((isLangs || isLoc) && isCtorFinishedAcquire()) {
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
    if (defaultName && !s_inInternalCall && [defaultName isEqualToString:@"AppleLanguages"] && isCtorFinishedAcquire()) {
        ensureProfileReadyInline();
        if (s_spoofLocation && s_cachedPreferredLangs) {
            return s_cachedPreferredLangs;
        }
    }
    return %orig;
}
- (NSArray<NSString *> *)stringArrayForKey:(NSString *)defaultName {
    if (defaultName && !s_inInternalCall && [defaultName isEqualToString:@"AppleLanguages"] && isCtorFinishedAcquire()) {
        ensureProfileReadyInline();
        if (s_spoofLocation && s_cachedPreferredLangs) {
            return s_cachedPreferredLangs;
        }
    }
    return %orig;
}
- (NSString *)stringForKey:(NSString *)defaultName {
    if (defaultName && !s_inInternalCall && [defaultName isEqualToString:@"AppleLocale"] && isCtorFinishedAcquire()) {
        ensureProfileReadyInline();
        if (s_spoofLocation && s_cachedLocaleID) {
            return s_cachedLocaleID;
        }
    }
    return %orig;
}
%end

// Ocultar unicamente nuestro archivo local dentro de Library/ del contenedor + offset de disco libre
%hook NSFileManager
- (BOOL)fileExistsAtPath:(NSString *)path {
    if (!s_inInternalCall && isOwnConfigPath(path)) {
        ensureProfileReadyInline();
        if (s_spoofSecurity) return NO;
    }
    return %orig;
}
- (BOOL)fileExistsAtPath:(NSString *)path isDirectory:(BOOL *)isDirectory {
    if (!s_inInternalCall && isOwnConfigPath(path)) {
        ensureProfileReadyInline();
        if (s_spoofSecurity) return NO;
    }
    return %orig;
}
- (NSDictionary<NSFileAttributeKey, id> *)attributesOfItemAtPath:(NSString *)path error:(NSError * _Nullable *)error {
    if (!s_inInternalCall && isOwnConfigPath(path)) {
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

    void *symCFTimeZoneSys = dlsym(RTLD_DEFAULT, "CFTimeZoneCopySystem");
    if (symCFTimeZoneSys) MSHookFunction(symCFTimeZoneSys, (void *)custom_CFTimeZoneCopySystem, (void **)&orig_CFTimeZoneCopySystem);

    void *symCFTimeZoneDef = dlsym(RTLD_DEFAULT, "CFTimeZoneCopyDefault");
    if (symCFTimeZoneDef) MSHookFunction(symCFTimeZoneDef, (void *)custom_CFTimeZoneCopyDefault, (void **)&orig_CFTimeZoneCopyDefault);

    void *symCFLocaleCur = dlsym(RTLD_DEFAULT, "CFLocaleCopyCurrent");
    if (symCFLocaleCur) MSHookFunction(symCFLocaleCur, (void *)custom_CFLocaleCopyCurrent, (void **)&orig_CFLocaleCopyCurrent);

    void *symCFLocaleLangs = dlsym(RTLD_DEFAULT, "CFLocaleCopyPreferredLanguages");
    if (symCFLocaleLangs) MSHookFunction(symCFLocaleLangs, (void *)custom_CFLocaleCopyPreferredLanguages, (void **)&orig_CFLocaleCopyPreferredLanguages);

    %init;
    __atomic_store_n(&s_ctorFinished, YES, __ATOMIC_RELEASE);

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        showOptionalDebugToast(0);
    });
}
