#import <UIKit/UIKit.h>
#import <Foundation/Foundation.h>
#import <CoreFoundation/CoreFoundation.h>
#import <QuartzCore/QuartzCore.h>
#import <sys/types.h>
#import <sys/time.h>
#import <sys/sysctl.h>
#import <sys/socket.h>
#import <sys/wait.h>
#import <netinet/in.h>
#import <ifaddrs.h>
#import <arpa/inet.h>
#import <net/if.h>
#import <sys/stat.h>
#import <unistd.h>
#import <stdlib.h>
#import <string.h>
#import <time.h>
#import <spawn.h>

extern char **environ;

#define STATE_PLIST @"/var/jb/var/mobile/Library/Preferences/com.ivm.igfarmshield.state.plist"
#define MIRROR_STATE_DIR @"/var/jb/Library/Application Support/IGFarmShield"
#define MIRROR_STATE_PLIST @"/var/jb/Library/Application Support/IGFarmShield/state_mirror.plist"
#define CRANE_PREFS_JB @"/var/jb/var/mobile/Library/Preferences/com.opa334.craneprefs.plist"
#define CRANE_PREFS_VAR @"/var/mobile/Library/Preferences/com.opa334.craneprefs.plist"
#define CRANE_MAIN_JB @"/var/jb/var/mobile/Library/Preferences/com.opa334.crane.plist"
#define CRANE_MAIN_VAR @"/var/mobile/Library/Preferences/com.opa334.crane.plist"
#define LOCAL_PROFILE_FILENAME @".igshield_container.plist"

#define BUNDLE_ID_INSTAGRAM @"com.burbn.instagram"
#define BUNDLE_ID_EDITS @"com.burbn.basel"
#define BUNDLE_ID_REDDIT @"com.reddit.Reddit"
#define CURRENT_SCHEMA_VERSION 42
#define MAX_IP_HISTORY_ITEMS 10
#define REBOOT_GUARD_WINDOW_SEC 86400LL
#define REBOOT_GUARD_MAX_CONTAINERS 3
#define REBOOT_ADVISOR_EXTRA_DAYS_SEC (10LL * 86400LL)
#define REBOOT_ADVISOR_STALE_SEC (14LL * 86400LL)

// ============================================================================
// UTILIDADES VISUALES Y DE FORMATO
// ============================================================================
static NSString *safeJSONString(id val, NSString *fallback) {
    if ([val isKindOfClass:[NSString class]] && [(NSString *)val length] > 0) {
        return (NSString *)val;
    }
    return fallback ?: @"";
}

static BOOL safeJSONBool(id val) {
    if ([val respondsToSelector:@selector(boolValue)]) {
        return [val boolValue];
    }
    return NO;
}

static double parseAbuserScoreDouble(id val) {
    if ([val isKindOfClass:[NSNumber class]]) {
        return [val doubleValue];
    }
    if ([val isKindOfClass:[NSString class]]) {
        const char *cstr = [(NSString *)val UTF8String];
        if (cstr) {
            return strtod(cstr, NULL);
        }
    }
    return 0.0;
}

static BOOL isUUIDLikeString(NSString *str) {
    if (![str isKindOfClass:[NSString class]] || str.length != 36) return NO;
    return ([str characterAtIndex:8] == '-' &&
            [str characterAtIndex:13] == '-' &&
            [str characterAtIndex:18] == '-' &&
            [str characterAtIndex:23] == '-');
}

static NSString *shortTimezoneCityName(NSString *tz) {
    if (![tz isKindOfClass:[NSString class]] || tz.length == 0) return @"New York";
    NSArray<NSString *> *parts = [tz componentsSeparatedByString:@"/"];
    NSString *last = parts.lastObject ?: tz;
    return [last stringByReplacingOccurrencesOfString:@"_" withString:@" "];
}

static NSString *formatBytesReadable(unsigned long long bytes) {
    if (bytes < 1024ULL) return [NSString stringWithFormat:@"%llu B", bytes];
    if (bytes < (1024ULL * 1024ULL)) return [NSString stringWithFormat:@"%.1f KB", (double)bytes / 1024.0];
    return [NSString stringWithFormat:@"%.2f MB", (double)bytes / (1024.0 * 1024.0)];
}

static UIImage *renderGhostLogoIcon(CGSize size, UIColor *bgColor) {
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:size];
    return [renderer imageWithActions:^(UIGraphicsImageRendererContext * _Nonnull ctx) {
        CGFloat w = size.width;
        CGFloat h = size.height;

        UIBezierPath *bg = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, w, h) cornerRadius:w * 0.22];
        [bgColor setFill];
        [bg fill];

        UIBezierPath *ghost = [UIBezierPath bezierPath];
        [ghost moveToPoint:CGPointMake(w * 0.24, h * 0.78)];
        [ghost addLineToPoint:CGPointMake(w * 0.24, h * 0.44)];
        [ghost addArcWithCenter:CGPointMake(w * 0.50, h * 0.44)
                         radius:w * 0.26
                     startAngle:M_PI
                       endAngle:0
                      clockwise:YES];
        [ghost addLineToPoint:CGPointMake(w * 0.76, h * 0.78)];
        [ghost addLineToPoint:CGPointMake(w * 0.67, h * 0.69)];
        [ghost addLineToPoint:CGPointMake(w * 0.58, h * 0.78)];
        [ghost addLineToPoint:CGPointMake(w * 0.50, h * 0.69)];
        [ghost addLineToPoint:CGPointMake(w * 0.42, h * 0.78)];
        [ghost addLineToPoint:CGPointMake(w * 0.33, h * 0.69)];
        [ghost closePath];

        [[UIColor whiteColor] setFill];
        [ghost fill];

        [bgColor setFill];
        UIBezierPath *leftEye = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(w * 0.35, h * 0.38, w * 0.10, h * 0.13)];
        UIBezierPath *rightEye = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(w * 0.55, h * 0.38, w * 0.10, h * 0.13)];
        [leftEye fill];
        [rightEye fill];
    }];
}

static UIImage *settingsBadgeIcon(NSString *symbolName, UIColor *bgColor) {
    static NSMutableDictionary *iconCache = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{ iconCache = [NSMutableDictionary dictionary]; });

    NSString *cacheKey = [NSString stringWithFormat:@"%@_%@", symbolName, bgColor.description];
    if (iconCache[cacheKey]) return iconCache[cacheKey];

    if ([symbolName isEqualToString:@"ghost.custom"]) {
        UIImage *ghostImg = renderGhostLogoIcon(CGSizeMake(29, 29), bgColor);
        if (ghostImg) iconCache[cacheKey] = ghostImg;
        return ghostImg;
    }

    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(29, 29)];
    UIImage *img = [renderer imageWithActions:^(UIGraphicsImageRendererContext * _Nonnull ctx) {
        UIBezierPath *path = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, 29, 29) cornerRadius:6.5];
        [bgColor setFill];
        [path fill];

        UIImageSymbolConfiguration *cfg = [UIImageSymbolConfiguration configurationWithPointSize:15.0 weight:UIImageSymbolWeightSemibold];
        UIImage *sym = [[UIImage systemImageNamed:symbolName withConfiguration:cfg] imageWithTintColor:[UIColor whiteColor] renderingMode:UIImageRenderingModeAlwaysOriginal];
        if (sym) {
            CGRect r = CGRectMake((29.0 - sym.size.width) / 2.0, (29.0 - sym.size.height) / 2.0, sym.size.width, sym.size.height);
            [sym drawInRect:r];
        }
    }];

    if (img) iconCache[cacheKey] = img;
    return img;
}

static void triggerHaptic(void) {
    UIImpactFeedbackGenerator *gen = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight];
    [gen prepare];
    [gen impactOccurred];
}

static uint64_t randomSeedPrefs64(NSString *input) {
    uint64_t hash = 14695981039346656037ULL;
    const char *bytes = [input UTF8String];
    if (bytes) {
        while (*bytes) {
            hash ^= (uint8_t)(*bytes++);
            hash *= 1099511628211ULL;
        }
    }
    uint64_t r = 0;
    arc4random_buf(&r, sizeof(r));
    return hash ^ r;
}

// ============================================================================
// PISO FISICO REAL, GUARDIAN 24H Y ASESOR INTELIGENTE DE REINICIO
// ============================================================================
static long long readRealKernelBootSecPrefs(void) {
    int mib[2] = {CTL_KERN, KERN_BOOTTIME};
    struct timeval realBoot = {0, 0};
    size_t sz = sizeof(realBoot);
    if (sysctl(mib, 2, &realBoot, &sz, NULL, 0) == 0 && realBoot.tv_sec > 1577836800LL) {
        return (long long)realBoot.tv_sec;
    }
    return 0;
}

static NSString *formatDurationShort(long long diffSec) {
    if (diffSec < 60LL) return @"<1m";
    long long days = diffSec / 86400LL;
    long long hours = (diffSec % 86400LL) / 3600LL;
    long long mins = (diffSec % 3600LL) / 60LL;
    if (days > 0) return [NSString stringWithFormat:@"%lldd %lldh", days, hours];
    if (hours > 0) return [NSString stringWithFormat:@"%lldh %lldm", hours, mins];
    return [NSString stringWithFormat:@"%lldm", mins];
}

static NSString *formatPhysicalUptimeSummary(void) {
    long long realBoot = readRealKernelBootSecPrefs();
    time_t nowEpoch = time(NULL);
    if (realBoot <= 0 || realBoot >= (long long)nowEpoch) return @"N/A";
    return formatDurationShort((long long)nowEpoch - realBoot);
}

static void assignSpoofedBootTimeToProfile(NSMutableDictionary *prof, BOOL recentReboot) {
    if (!prof) return;
    NSString *bootUUID = prof[@"bootSessionUUID"] ?: [[NSUUID UUID] UUIDString];
    prof[@"bootSessionUUID"] = bootUUID;

    uint64_t bSeed = randomSeedPrefs64(bootUUID);
    time_t nowEpoch = time(NULL);
    long long realBootSec = readRealKernelBootSecPrefs();
    long long anchorBase = (realBootSec > 0 && realBootSec < (long long)nowEpoch)
        ? realBootSec
        : (long long)nowEpoch;

    long long offsetSec = recentReboot
        ? (1800LL + (long long)(bSeed % 14400ULL))
        : (21600LL + (long long)(bSeed % 669600ULL));

    long long bootSec = anchorBase - offsetSec;
    int bootUsec = (int)((bSeed >> 12) % 999999ULL);

    prof[@"spoofedBootEpoch"] = @(bootSec);
    prof[@"spoofedBootUsec"] = @(bootUsec);
    prof[@"lastBootUUIDForTime"] = bootUUID;
}

static NSString *formatBootUptimeSummary(NSDictionary *prof) {
    if (!prof) return @"N/A";
    long long bootSec = [prof[@"spoofedBootEpoch"] longLongValue];
    time_t nowEpoch = time(NULL);
    if (bootSec <= 0 || bootSec >= (long long)nowEpoch) return @"Listo";
    return formatDurationShort((long long)nowEpoch - bootSec);
}

static NSMutableArray<NSDictionary *> *prunedRebootGuardEvents24h(NSDictionary *stateDict) {
    NSMutableArray<NSDictionary *> *clean = [NSMutableArray array];
    NSArray *raw = [stateDict[@"rebootGuardLog"] isKindOfClass:[NSArray class]] ? stateDict[@"rebootGuardLog"] : @[];
    long long nowEpoch = (long long)time(NULL);

    for (id item in raw) {
        if (![item isKindOfClass:[NSDictionary class]]) continue;
        NSDictionary *ev = (NSDictionary *)item;
        NSString *u = [ev[@"uuid"] isKindOfClass:[NSString class]] ? ev[@"uuid"] : @"";
        long long ts = [ev[@"ts"] longLongValue];
        if (u.length == 0 || ts <= 0) continue;
        if ((nowEpoch - ts) >= 0 && (nowEpoch - ts) <= REBOOT_GUARD_WINDOW_SEC) {
            [clean addObject:ev];
        }
    }
    return clean;
}

static NSDictionary *evaluateRebootGuard24h(NSDictionary *stateDict, NSString *targetUUID) {
    NSArray<NSDictionary *> *events = prunedRebootGuardEvents24h(stateDict);
    long long nowEpoch = (long long)time(NULL);

    NSMutableDictionary<NSString *, NSDictionary *> *latestByUUID = [NSMutableDictionary dictionary];
    for (NSDictionary *ev in events) {
        NSString *u = ev[@"uuid"];
        NSDictionary *prev = latestByUUID[u];
        if (!prev || [ev[@"ts"] longLongValue] > [prev[@"ts"] longLongValue]) {
            latestByUUID[u] = ev;
        }
    }

    NSUInteger otherDistinct = 0;
    BOOL targetAlreadyInWindow = NO;
    NSMutableArray<NSDictionary *> *sorted = [[latestByUUID allValues] mutableCopy];
    [sorted sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        long long ta = [a[@"ts"] longLongValue];
        long long tb = [b[@"ts"] longLongValue];
        if (ta > tb) return NSOrderedAscending;
        if (ta < tb) return NSOrderedDescending;
        return NSOrderedSame;
    }];

    NSMutableArray<NSString *> *summaryLines = [NSMutableArray array];
    for (NSDictionary *ev in sorted) {
        NSString *u = ev[@"uuid"] ?: @"";
        if (targetUUID.length > 0 && [u isEqualToString:targetUUID]) {
            targetAlreadyInWindow = YES;
        } else {
            otherDistinct++;
        }
        NSString *name = [ev[@"name"] isKindOfClass:[NSString class]] ? ev[@"name"] : @"Cuenta";
        NSString *app = [ev[@"bundleID"] isEqualToString:BUNDLE_ID_INSTAGRAM] ? @"IG" : @"Reddit";
        long long ago = MAX(0LL, nowEpoch - [ev[@"ts"] longLongValue]);
        [summaryLines addObject:[NSString stringWithFormat:@"• %@ (%@) — hace %@", name, app, formatDurationShort(ago)]];
    }

    BOOL wouldExceed = (!targetAlreadyInWindow && otherDistinct >= REBOOT_GUARD_MAX_CONTAINERS);
    return @{
        @"distinctCount": @(latestByUUID.count),
        @"otherDistinctCount": @(otherDistinct),
        @"targetAlreadyCounted": @(targetAlreadyInWindow),
        @"wouldExceedLimit": @(wouldExceed),
        @"summaryLines": summaryLines
    };
}

// Evalua si una cuenta realmente requiere simular reinicio o conviene esperar
static NSDictionary *evaluateRebootAdvisorForProfile(NSDictionary *stateDict, NSDictionary *prof) {
    NSString *uuid = [prof[@"containerUUID"] isKindOfClass:[NSString class]] ? prof[@"containerUUID"] : @"";
    NSDictionary *guard = evaluateRebootGuard24h(stateDict, uuid);
    BOOL wouldExceed = [guard[@"wouldExceedLimit"] boolValue];
    NSUInteger cnt = [guard[@"distinctCount"] unsignedIntegerValue];
    long long nowEpoch = (long long)time(NULL);

    long long lastSimTs = [prof[@"lastSimulatedRebootTs"] longLongValue];
    long long spoofBoot = [prof[@"spoofedBootEpoch"] longLongValue];
    long long realBoot = readRealKernelBootSecPrefs();
    NSString *flagReason = [prof[@"needsRebootReason"] isKindOfClass:[NSString class]] ? prof[@"needsRebootReason"] : @"";

    if (wouldExceed) {
        return @{
            @"status": @"ESPERAR",
            @"shortLabel": [NSString stringWithFormat:@"Esperar · %lu/%d", (unsigned long)cnt, REBOOT_GUARD_MAX_CONTAINERS],
            @"reason": @"Límite preventivo de 3 cuentas en 24h alcanzado."
        };
    }

    if (lastSimTs > 0 && (nowEpoch - lastSimTs) < REBOOT_GUARD_WINDOW_SEC) {
        return @{
            @"status": @"RECIENTE",
            @"shortLabel": [NSString stringWithFormat:@"Reciente · %lu/%d", (unsigned long)cnt, REBOOT_GUARD_MAX_CONTAINERS],
            @"reason": [NSString stringWithFormat:@"Esta cuenta ya rotó arranque hace %@. No conviene repetir hoy.", formatDurationShort(nowEpoch - lastSimTs)]
        };
    }

    if (flagReason.length > 0) {
        return @{
            @"status": @"SUGERIDO",
            @"shortLabel": @"Sugerido",
            @"reason": flagReason
        };
    }

    if (realBoot > 0 && spoofBoot > 0 && (realBoot - spoofBoot) > REBOOT_ADVISOR_EXTRA_DAYS_SEC) {
        return @{
            @"status": @"SUGERIDO",
            @"shortLabel": @"Sugerido",
            @"reason": [NSString stringWithFormat:@"El arranque simulado supera en +%@ al piso físico real.", formatDurationShort(realBoot - spoofBoot)]
        };
    }

    if (lastSimTs > 0 && (nowEpoch - lastSimTs) > REBOOT_ADVISOR_STALE_SEC) {
        return @{
            @"status": @"SUGERIDO",
            @"shortLabel": @"Sugerido",
            @"reason": [NSString stringWithFormat:@"Última rotación hace %@.", formatDurationShort(nowEpoch - lastSimTs)]
        };
    }

    return @{
        @"status": @"OK",
        @"shortLabel": [NSString stringWithFormat:@"%@ · %lu/%d", formatBootUptimeSummary(prof), (unsigned long)cnt, REBOOT_GUARD_MAX_CONTAINERS],
        @"reason": @"Arranque saludable dentro del piso físico. No hace falta reiniciar."
    };
}

static void recordRebootGuardEvent(NSMutableDictionary *stateDict, NSString *uuid, NSString *name, NSString *bundleID) {
    if (!stateDict || uuid.length == 0) return;
    NSMutableArray<NSDictionary *> *events = prunedRebootGuardEvents24h(stateDict);
    NSDictionary *entry = @{
        @"uuid": uuid,
        @"name": (name.length > 0 ? name : @"Cuenta"),
        @"bundleID": (bundleID.length > 0 ? bundleID : BUNDLE_ID_INSTAGRAM),
        @"ts": @((long long)time(NULL))
    };
    [events insertObject:entry atIndex:0];
    while (events.count > 40) [events removeLastObject];
    stateDict[@"rebootGuardLog"] = events;
}

static NSString *localeForCountryCode(NSString *ccRaw) {
    NSString *cc = [ccRaw ?: @"US" uppercaseString];
    static NSDictionary<NSString *, NSString *> *map = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        map = @{
            @"US": @"en_US", @"GB": @"en_GB", @"UK": @"en_GB", @"CA": @"en_CA",
            @"AU": @"en_AU", @"NZ": @"en_NZ", @"IE": @"en_IE",
            @"ES": @"es_ES", @"MX": @"es_MX", @"CO": @"es_CO", @"AR": @"es_AR",
            @"CL": @"es_CL", @"PE": @"es_PE", @"VE": @"es_VE", @"EC": @"es_EC",
            @"DE": @"de_DE", @"AT": @"de_AT", @"CH": @"de_CH",
            @"FR": @"fr_FR", @"BE": @"fr_BE",
            @"IT": @"it_IT", @"PT": @"pt_PT", @"BR": @"pt_BR",
            @"NL": @"nl_NL", @"PL": @"pl_PL", @"SE": @"sv_SE", @"NO": @"nb_NO",
            @"JP": @"ja_JP", @"KR": @"ko_KR"
        };
    });
    return map[cc] ?: @"en_US";
}

// Cierre limpio solo al cambiar opciones de una cuenta (nunca al limpiar basura)
static void killProcessesListAsync(NSArray<NSString *> *procNames, void (^completion)(void)) {
    NSArray<NSString *> *namesCopy = [procNames copy];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        for (NSString *procName in namesCopy) {
            if (![procName isKindOfClass:[NSString class]] || procName.length == 0) continue;
            pid_t pid = 0;
            const char *args[] = {"/var/jb/usr/bin/killall", "-9", [procName UTF8String], NULL};
            if (posix_spawn(&pid, args[0], NULL, NULL, (char *const *)args, environ) == 0 && pid > 0) {
                int status = 0;
                waitpid(pid, &status, 0);
            }
        }
        if (completion) {
            dispatch_async(dispatch_get_main_queue(), completion);
        }
    });
}

static void killBundleProcessesAsync(NSString *bundleID) {
    if (!bundleID || bundleID.length == 0) return;
    if ([bundleID caseInsensitiveCompare:BUNDLE_ID_INSTAGRAM] == NSOrderedSame ||
        [bundleID caseInsensitiveCompare:BUNDLE_ID_EDITS] == NSOrderedSame) {
        killProcessesListAsync(@[@"Instagram", @"Basel", @"Edits"], nil);
    } else if ([bundleID caseInsensitiveCompare:BUNDLE_ID_REDDIT] == NSOrderedSame) {
        killProcessesListAsync(@[@"Reddit"], nil);
    }
}

static void killAllManagedAppsAsync(void (^completion)(void)) {
    killProcessesListAsync(@[@"Instagram", @"Basel", @"Edits", @"Reddit"], completion);
}

// Excluye ipsec* para evitar falsos positivos con Wi-Fi Calling (VoWiFi)
static BOOL isProxyTunnelInterfaceName(NSString *ifName) {
    if (!ifName) return NO;
    NSString *low = [ifName lowercaseString];
    return ([low hasPrefix:@"utun"] ||
            [low hasPrefix:@"tun"] ||
            [low hasPrefix:@"tap"] ||
            [low hasPrefix:@"wg"] ||
            [low hasPrefix:@"ppp"]);
}

static BOOL detectLiveProxyTunnel(NSString **outIfName, NSString **outIP) {
    struct ifaddrs *interfaces = NULL;
    BOOL found = NO;
    NSString *foundIf = @"Inactivo";
    NSString *foundIP = @"";

    if (getifaddrs(&interfaces) == 0 && interfaces != NULL) {
        for (struct ifaddrs *cur = interfaces; cur != NULL; cur = cur->ifa_next) {
            if (!cur->ifa_name || !cur->ifa_addr) continue;
            unsigned int flags = cur->ifa_flags;
            if ((flags & IFF_UP) == 0 || (flags & IFF_RUNNING) == 0) continue;
            if (cur->ifa_addr->sa_family != AF_INET) continue;

            NSString *ifName = [NSString stringWithUTF8String:cur->ifa_name];
            if (!isProxyTunnelInterfaceName(ifName)) continue;

            struct sockaddr_in sin;
            memcpy(&sin, cur->ifa_addr, sizeof(sin));
            if (sin.sin_addr.s_addr == 0) continue;

            char addrBuf[INET_ADDRSTRLEN] = {0};
            inet_ntop(AF_INET, &sin.sin_addr, addrBuf, INET_ADDRSTRLEN);
            NSString *ipStr = [NSString stringWithUTF8String:addrBuf];
            if (ipStr.length > 0 && ![ipStr hasPrefix:@"127."]) {
                found = YES;
                foundIf = ifName;
                foundIP = ipStr;
                break;
            }
        }
        freeifaddrs(interfaces);
    }

    if (outIfName) *outIfName = foundIf;
    if (outIP) *outIP = foundIP;
    return found;
}

static void writeContainerLocalPlistSafely(NSDictionary *prof) {
    if (!prof) return;
    NSString *cPath = prof[@"path"];
    if (![cPath isKindOfClass:[NSString class]] || cPath.length == 0) return;

    NSFileManager *fm = [NSFileManager defaultManager];
    if (![fm fileExistsAtPath:cPath]) return;

    NSString *libDir = [cPath stringByAppendingPathComponent:@"Library"];
    if (![fm fileExistsAtPath:libDir]) {
        [fm createDirectoryAtPath:libDir withIntermediateDirectories:YES attributes:nil error:nil];
    }
    NSString *localPlist = [libDir stringByAppendingPathComponent:LOCAL_PROFILE_FILENAME];
    NSDictionary *existing = [NSDictionary dictionaryWithContentsOfFile:localPlist];
    if ([existing isKindOfClass:[NSDictionary class]] && [existing isEqualToDictionary:prof]) {
        return;
    }
    [prof writeToFile:localPlist atomically:YES];
    chmod([localPlist fileSystemRepresentation], 0644);
}

static void syncMirroredEditsPlistForIGProfile(NSDictionary *igProf, NSDictionary *editsByName) {
    if (![igProf isKindOfClass:[NSDictionary class]] || ![editsByName isKindOfClass:[NSDictionary class]]) return;
    NSString *igName = [igProf[@"containerName"] isKindOfClass:[NSString class]] ? igProf[@"containerName"] : @"";
    if (igName.length == 0) return;

    NSDictionary *editsMeta = editsByName[[igName lowercaseString]];
    if (![editsMeta isKindOfClass:[NSDictionary class]]) return;

    NSString *editsPath = editsMeta[@"path"];
    if (![editsPath isKindOfClass:[NSString class]] || editsPath.length == 0) return;

    NSMutableDictionary *mirrored = [igProf mutableCopy];
    [mirrored removeObjectForKey:@"ipHistory"];
    mirrored[@"schemaVersion"] = @(CURRENT_SCHEMA_VERSION);
    mirrored[@"bundleID"] = BUNDLE_ID_EDITS;
    mirrored[@"containerUUID"] = editsMeta[@"uuid"] ?: igProf[@"containerUUID"];
    mirrored[@"craneIdentifier"] = editsMeta[@"craneID"] ?: igName;
    mirrored[@"containerName"] = editsMeta[@"name"] ?: igName;
    mirrored[@"path"] = editsPath;
    mirrored[@"mirroredFromIG"] = @YES;

    writeContainerLocalPlistSafely(mirrored);
}

static void writeGlobalStateSafely(NSDictionary *stateDict) {
    if (!stateDict) return;
    [stateDict writeToFile:STATE_PLIST atomically:YES];
    chmod([STATE_PLIST fileSystemRepresentation], 0644);

    NSFileManager *fm = [NSFileManager defaultManager];
    if ([fm isWritableFileAtPath:MIRROR_STATE_DIR] || [fm isWritableFileAtPath:@"/var/jb/Library/Application Support"]) {
        if (![fm fileExistsAtPath:MIRROR_STATE_DIR]) {
            [fm createDirectoryAtPath:MIRROR_STATE_DIR withIntermediateDirectories:YES attributes:nil error:nil];
        }
        [stateDict writeToFile:MIRROR_STATE_PLIST atomically:YES];
        chmod([MIRROR_STATE_PLIST fileSystemRepresentation], 0644);
    }
}

// ============================================================================
// LIMPIEZA SEGURA DE BASURA DE TWEAKS (USUARIO MOBILE, SIN CERRAR APPS)
// ============================================================================
static BOOL isDeletableCrashLogFilename(NSString *name) {
    if (![name isKindOfClass:[NSString class]] || name.length == 0) return NO;
    NSString *low = [name lowercaseString];
    return ([low hasSuffix:@".ips"] ||
            [low hasSuffix:@".ips.synced"] ||
            [low hasSuffix:@".crash"] ||
            [low hasSuffix:@".diag"] ||
            [low hasSuffix:@".synced"] ||
            [low hasSuffix:@".panic"] ||
            [low hasSuffix:@".log"]);
}

static NSDictionary *runSafeTweakJunkCleanup(NSMutableDictionary *stateDict, NSSet<NSString *> *activeUUIDs) {
    NSFileManager *fm = [NSFileManager defaultManager];
    uid_t myUID = getuid();
    time_t nowEpoch = time(NULL);

    NSUInteger crashLogsRemoved = 0;
    NSUInteger tmpFilesRemoved = 0;
    NSUInteger orphansRemoved = 0;
    unsigned long long bytesFreed = 0;

    NSArray<NSString *> *crashDirs = @[
        @"/var/mobile/Library/Logs/CrashReporter",
        @"/var/jb/var/mobile/Library/Logs"
    ];
    for (NSString *dir in crashDirs) {
        if (![fm fileExistsAtPath:dir]) continue;
        NSDirectoryEnumerator<NSString *> *en = [fm enumeratorAtPath:dir];
        NSString *relPath = nil;
        while ((relPath = [en nextObject]) != nil) {
            NSString *fullPath = [dir stringByAppendingPathComponent:relPath];
            struct stat st;
            if (lstat([fullPath fileSystemRepresentation], &st) != 0) continue;
            if (!S_ISREG(st.st_mode)) continue;
            if (!isDeletableCrashLogFilename([fullPath lastPathComponent])) continue;

            unsigned long long fSize = (st.st_size > 0) ? (unsigned long long)st.st_size : 0ULL;
            if ([fm removeItemAtPath:fullPath error:nil]) {
                crashLogsRemoved++;
                bytesFreed += fSize;
            }
        }
    }

    NSArray<NSString *> *tmpDirs = @[@"/var/jb/tmp", @"/tmp"];
    for (NSString *dir in tmpDirs) {
        NSArray<NSString *> *entries = [fm contentsOfDirectoryAtPath:dir error:nil];
        for (NSString *entry in entries) {
            if ([entry hasPrefix:@"."]) continue;
            NSString *fullPath = [dir stringByAppendingPathComponent:entry];
            struct stat st;
            if (lstat([fullPath fileSystemRepresentation], &st) != 0) continue;
            if (!S_ISREG(st.st_mode)) continue;
            if (st.st_uid != myUID) continue;
            if ((nowEpoch - st.st_mtime) < 600) continue;

            unsigned long long fSize = (st.st_size > 0) ? (unsigned long long)st.st_size : 0ULL;
            if ([fm removeItemAtPath:fullPath error:nil]) {
                tmpFilesRemoved++;
                bytesFreed += fSize;
            }
        }
    }

    if ([stateDict isKindOfClass:[NSMutableDictionary class]]) {
        NSMutableDictionary *byUUID = [stateDict[@"containersByUUID"] isKindOfClass:[NSDictionary class]]
            ? [stateDict[@"containersByUUID"] mutableCopy]
            : [NSMutableDictionary dictionary];

        if (activeUUIDs.count > 0) {
            NSMutableArray<NSString *> *keysToRemove = [NSMutableArray array];
            for (NSString *k in byUUID) {
                if (![activeUUIDs containsObject:k]) {
                    NSDictionary *p = byUUID[k];
                    NSString *pPath = [p isKindOfClass:[NSDictionary class]] ? p[@"path"] : nil;
                    BOOL dirMissing = (![pPath isKindOfClass:[NSString class]] || pPath.length == 0 || ![fm fileExistsAtPath:pPath]);
                    if (dirMissing) [keysToRemove addObject:k];
                }
            }
            for (NSString *k in keysToRemove) {
                [byUUID removeObjectForKey:k];
                orphansRemoved++;
            }
            stateDict[@"containersByUUID"] = byUUID;
        }

        stateDict[@"rebootGuardLog"] = prunedRebootGuardEvents24h(stateDict);
        writeGlobalStateSafely(stateDict);
    }

    return @{
        @"crashLogsRemoved": @(crashLogsRemoved),
        @"tmpFilesRemoved": @(tmpFilesRemoved),
        @"orphansRemoved": @(orphansRemoved),
        @"totalFilesRemoved": @(crashLogsRemoved + tmpFilesRemoved),
        @"bytesFreed": @(bytesFreed)
    };
}

// ============================================================================
// MOTOR DE AUDITORIA EXACTA (INTELIGENCIA REAL DE RED + COLISIONES LOCALES)
// ============================================================================
static NSString *subnet24FromIPv4(NSString *ip) {
    if (![ip isKindOfClass:[NSString class]]) return nil;
    NSArray<NSString *> *parts = [ip componentsSeparatedByString:@"."];
    if (parts.count != 4) return nil;
    return [NSString stringWithFormat:@"%@.%@.%@", parts[0], parts[1], parts[2]];
}

static BOOL isSuspiciousDatacenterISP(NSString *ispRaw) {
    if (![ispRaw isKindOfClass:[NSString class]] || ispRaw.length == 0) return NO;
    NSString *low = [ispRaw lowercaseString];
    NSArray<NSString *> *badTokens = @[
        @"amazon", @"aws", @"google", @"microsoft", @"azure", @"digitalocean",
        @"hetzner", @"ovh", @"linode", @"akamai", @"vultr", @"choopa",
        @"cloudflare", @"datacenter", @"data center", @"hosting", @"server",
        @"leaseweb", @"contabo", @"oracle", @"alibaba", @"m247", @"packethub",
        @"datacamp", @"cdn77", @"scalaxy", @"tzulo", @"frantech", @"quadranet"
    ];
    for (NSString *tok in badTokens) {
        if ([low containsString:tok]) return YES;
    }
    return NO;
}

static NSDictionary *runLocalIPAudit(NSDictionary *stateDict,
                                     NSString *currentUUID,
                                     NSDictionary *currentProf,
                                     NSDictionary *parsedGeo) {
    NSString *newIP = parsedGeo[@"ip"] ?: @"";
    NSString *newISP = parsedGeo[@"isp"] ?: @"ISP";
    NSString *newCC = [parsedGeo[@"cc"] ?: @"US" uppercaseString];
    NSString *newTZ = parsedGeo[@"tz"] ?: @"";
    NSString *newSub = subnet24FromIPv4(newIP);

    BOOL isDC = safeJSONBool(parsedGeo[@"isDatacenter"]);
    BOOL isVPN = safeJSONBool(parsedGeo[@"isVPN"]);
    BOOL isProxy = safeJSONBool(parsedGeo[@"isProxy"]);
    BOOL isTor = safeJSONBool(parsedGeo[@"isTor"]);
    BOOL isAbuser = safeJSONBool(parsedGeo[@"isAbuser"]);
    BOOL isCrawler = safeJSONBool(parsedGeo[@"isCrawler"]);
    BOOL isMobile = safeJSONBool(parsedGeo[@"isMobile"]);
    double abuserScore = [parsedGeo[@"abuserScore"] doubleValue];
    NSString *connType = parsedGeo[@"connType"] ?: @"ISP";

    NSInteger score = 100;
    NSMutableArray<NSString *> *warnings = [NSMutableArray array];
    NSMutableSet<NSString *> *exactMatches = [NSMutableSet set];
    NSMutableSet<NSString *> *subnetMatches = [NSMutableSet set];

    NSDictionary *byUUID = [stateDict[@"containersByUUID"] isKindOfClass:[NSDictionary class]] ? stateDict[@"containersByUUID"] : @{};
    for (NSString *otherKey in byUUID) {
        if ([otherKey isEqualToString:currentUUID]) continue;
        NSDictionary *other = byUUID[otherKey];
        if (![other isKindOfClass:[NSDictionary class]]) continue;
        NSString *otherName = other[@"containerName"] ?: @"Cuenta";
        NSString *otherBundle = [other[@"bundleID"] isEqualToString:BUNDLE_ID_INSTAGRAM] ? @"IG" : @"Reddit";
        NSString *tag = [NSString stringWithFormat:@"%@ (%@)", otherName, otherBundle];

        NSMutableArray<NSString *> *otherIPs = [NSMutableArray array];
        NSString *lastIP = other[@"lastSyncedIP"];
        if ([lastIP isKindOfClass:[NSString class]] && [lastIP containsString:@"."]) [otherIPs addObject:lastIP];
        NSArray *hist = [other[@"ipHistory"] isKindOfClass:[NSArray class]] ? other[@"ipHistory"] : @[];
        for (NSDictionary *h in hist) {
            if ([h isKindOfClass:[NSDictionary class]] && [h[@"ip"] isKindOfClass:[NSString class]]) [otherIPs addObject:h[@"ip"]];
        }

        for (NSString *oIP in otherIPs) {
            if ([oIP isEqualToString:newIP]) {
                [exactMatches addObject:tag];
            } else if (newSub.length > 0 && [(subnet24FromIPv4(oIP) ?: @"") isEqualToString:newSub]) {
                [subnetMatches addObject:tag];
            }
        }
    }

    if (exactMatches.count > 0) {
        score -= 55;
        [warnings addObject:[NSString stringWithFormat:@"IP exacta repetida con: %@", [[exactMatches allObjects] componentsJoinedByString:@", "]]];
    } else if (subnetMatches.count > 0) {
        score -= 20;
        [warnings addObject:[NSString stringWithFormat:@"Misma subred %@.x en: %@", newSub, [[subnetMatches allObjects] componentsJoinedByString:@", "]]];
    }

    if (isTor) {
        score -= 50;
        [warnings addObject:@"Nodo Tor detectado"];
    } else if (isVPN || isProxy) {
        score -= 45;
        NSString *kind = (isVPN && isProxy) ? @"VPN/Proxy público" : (isVPN ? @"VPN detectada" : @"Proxy público detectado");
        [warnings addObject:kind];
    }

    if (isDC || isSuspiciousDatacenterISP(newISP)) {
        score -= 40;
        [warnings addObject:[NSString stringWithFormat:@"Red de Datacenter/Hosting (%@)", newISP]];
    }

    if (isAbuser || abuserScore >= 0.03) {
        score -= 30;
        [warnings addObject:[NSString stringWithFormat:@"IP reportada por abuso (índice %.3f)", abuserScore]];
    } else if (abuserScore >= 0.01) {
        score -= 12;
        [warnings addObject:[NSString stringWithFormat:@"Riesgo de abuso moderado (%.3f)", abuserScore]];
    }

    if (isCrawler || (!isMobile && [connType isEqualToString:@"Empresa"])) {
        score -= 15;
        [warnings addObject:isCrawler ? @"IP asociada a crawler/bot" : @"Red corporativa/empresarial (no móvil)"];
    }

    BOOL countryChanged = NO;
    NSString *prevCC = [currentProf[@"anchoredCountry"] isKindOfClass:[NSString class]] ? currentProf[@"anchoredCountry"] : @"";
    if ([currentProf[@"locationAnchored"] boolValue] && prevCC.length > 0 && ![prevCC isEqualToString:newCC]) {
        score -= 25;
        countryChanged = YES;
        [warnings addObject:[NSString stringWithFormat:@"Salto de país (%@ → %@)", prevCC, newCC]];
    }

    if (newTZ.length == 0 || ![NSTimeZone timeZoneWithName:newTZ]) {
        score -= 10;
        [warnings addObject:@"Zona horaria IANA no verificable"];
    }

    if (score < 0) score = 0;
    NSString *status = (score >= 85) ? @"LIMPIA" : ((score >= 60) ? @"ALERTA" : @"RIESGO");

    return @{
        @"score": @(score),
        @"status": status,
        @"warnings": warnings,
        @"countryChanged": @(countryChanged),
        @"prevCountry": prevCC ?: @""
    };
}

static void appendLocalIPHistory(NSMutableDictionary *prof, NSDictionary *parsedGeo, NSDictionary *auditResult) {
    if (!prof || !parsedGeo) return;
    NSMutableArray *hist = [prof[@"ipHistory"] isKindOfClass:[NSArray class]]
        ? [prof[@"ipHistory"] mutableCopy]
        : [NSMutableArray array];

    NSDateFormatter *fmt = [[NSDateFormatter alloc] init];
    fmt.dateFormat = @"dd/MM HH:mm";
    NSString *stamp = [fmt stringFromDate:[NSDate date]];

    NSDictionary *entry = @{
        @"ip": parsedGeo[@"ip"] ?: @"",
        @"isp": parsedGeo[@"isp"] ?: @"ISP",
        @"connType": parsedGeo[@"connType"] ?: @"ISP",
        @"cc": parsedGeo[@"cc"] ?: @"US",
        @"city": parsedGeo[@"city"] ?: @"",
        @"tz": parsedGeo[@"tz"] ?: @"",
        @"score": auditResult[@"score"] ?: @(100),
        @"status": auditResult[@"status"] ?: @"LIMPIA",
        @"date": stamp ?: @""
    };

    if (hist.count > 0 && [hist.firstObject isKindOfClass:[NSDictionary class]] &&
        [hist.firstObject[@"ip"] isEqualToString:entry[@"ip"]]) {
        hist[0] = entry;
    } else {
        [hist insertObject:entry atIndex:0];
    }

    while (hist.count > MAX_IP_HISTORY_ITEMS) [hist removeLastObject];
    prof[@"ipHistory"] = hist;
}

static NSArray<NSString *> *scanAllContainerIPCollisions(NSDictionary *stateDict) {
    NSMutableDictionary<NSString *, NSMutableArray<NSString *> *> *byExactIP = [NSMutableDictionary dictionary];
    NSDictionary *byUUID = [stateDict[@"containersByUUID"] isKindOfClass:[NSDictionary class]] ? stateDict[@"containersByUUID"] : @{};

    for (NSString *k in byUUID) {
        NSDictionary *p = byUUID[k];
        if (![p isKindOfClass:[NSDictionary class]]) continue;
        NSString *ip = p[@"lastSyncedIP"];
        if (![ip isKindOfClass:[NSString class]] || ![ip containsString:@"."]) continue;
        NSString *label = [NSString stringWithFormat:@"%@ (%@)",
                           p[@"containerName"] ?: @"Cuenta",
                           [p[@"bundleID"] isEqualToString:BUNDLE_ID_INSTAGRAM] ? @"IG" : @"Reddit"];
        if (!byExactIP[ip]) byExactIP[ip] = [NSMutableArray array];
        [byExactIP[ip] addObject:label];
    }

    NSMutableArray<NSString *> *conflicts = [NSMutableArray array];
    for (NSString *ip in byExactIP) {
        if (byExactIP[ip].count > 1) {
            [conflicts addObject:[NSString stringWithFormat:@"• %@ → %@", ip, [byExactIP[ip] componentsJoinedByString:@", "]]];
        }
    }
    return conflicts;
}

// ============================================================================
// DETECCION Y TRADUCCION DE NOMBRES DE CRANE (SIN EXPONER UUIDS)
// ============================================================================
static void parseCraneAppSubtree(id node, NSMutableDictionary *outContainers) {
    if (!node || !outContainers) return;
    if ([node isKindOfClass:[NSDictionary class]]) {
        NSDictionary *dict = (NSDictionary *)node;

        for (NSString *ak in @[@"activeContainer", @"selectedContainer", @"currentContainer", @"activeContainerIdentifier", @"active", @"defaultContainer", @"selected"]) {
            if ([dict[ak] isKindOfClass:[NSString class]] && [dict[ak] length] > 0) {
                outContainers[@"__ACTIVE_ID__"] = dict[ak];
            }
        }

        NSString *cID = nil;
        NSString *cName = nil;
        for (NSString *ik in @[@"identifier", @"id", @"UUID", @"uuid", @"containerIdentifier", @"craneIdentifier"]) {
            if ([dict[ik] isKindOfClass:[NSString class]] && [dict[ik] length] > 0) { cID = dict[ik]; break; }
        }
        for (NSString *nk in @[@"name", @"displayName", @"label", @"title", @"containerName"]) {
            if ([dict[nk] isKindOfClass:[NSString class]] && [dict[nk] length] > 0) { cName = dict[nk]; break; }
        }
        if (cID && cName) {
            outContainers[[cID lowercaseString]] = @{@"id": cID, @"name": cName};
        } else if (!cID && cName) {
            outContainers[[cName lowercaseString]] = @{@"id": cName, @"name": cName};
        }

        for (id k in dict) {
            NSString *kStr = [k description];
            id val = dict[k];
            if ([val isKindOfClass:[NSDictionary class]]) {
                NSDictionary *sub = (NSDictionary *)val;
                NSString *subName = nil;
                for (NSString *nk in @[@"name", @"displayName", @"label", @"title", @"containerName"]) {
                    if ([sub[nk] isKindOfClass:[NSString class]] && [sub[nk] length] > 0) {
                        subName = sub[nk];
                        break;
                    }
                }
                if (subName) {
                    NSString *subID = kStr;
                    for (NSString *ik in @[@"identifier", @"id", @"UUID", @"uuid", @"containerIdentifier", @"craneIdentifier"]) {
                        if ([sub[ik] isKindOfClass:[NSString class]] && [sub[ik] length] > 0) {
                            subID = sub[ik];
                            break;
                        }
                    }
                    outContainers[[subID lowercaseString]] = @{@"id": subID, @"name": subName};
                } else {
                    parseCraneAppSubtree(val, outContainers);
                }
            } else if ([val isKindOfClass:[NSArray class]]) {
                parseCraneAppSubtree(val, outContainers);
            } else if ([val isKindOfClass:[NSString class]]) {
                NSString *vStr = (NSString *)val;
                NSString *kLow = [kStr lowercaseString];
                BOOL isMetaKey = ([kLow containsString:@"active"] ||
                                  [kLow containsString:@"selected"] ||
                                  [kLow containsString:@"default"] ||
                                  [kLow containsString:@"bundle"] ||
                                  [kLow containsString:@"version"] ||
                                  [kLow containsString:@"identifier"] ||
                                  [kLow containsString:@"path"]);
                if (!isMetaKey && vStr.length > 0 && vStr.length < 50 && ![vStr containsString:@"/"] && ![vStr hasPrefix:@"com."]) {
                    outContainers[kLow] = @{@"id": kStr, @"name": vStr};
                }
            }
        }
    } else if ([node isKindOfClass:[NSArray class]]) {
        for (id item in (NSArray *)node) {
            if ([item isKindOfClass:[NSString class]]) {
                NSString *s = (NSString *)item;
                if (s.length > 0 && s.length < 50 && ![s containsString:@"/"]) {
                    outContainers[[s lowercaseString]] = @{@"id": s, @"name": s};
                }
            } else {
                parseCraneAppSubtree(item, outContainers);
            }
        }
    }
}

static void extractCraneConfigForBundle(id node, NSString *bundleID, NSMutableDictionary *outContainers) {
    if (!node || !bundleID || !outContainers) return;
    if ([node isKindOfClass:[NSDictionary class]]) {
        NSDictionary *dict = (NSDictionary *)node;
        for (NSString *bk in @[@"bundleIdentifier", @"appIdentifier", @"bundleID", @"MCMMetadataIdentifier"]) {
            if ([dict[bk] isKindOfClass:[NSString class]] && [dict[bk] caseInsensitiveCompare:bundleID] == NSOrderedSame) {
                parseCraneAppSubtree(dict, outContainers);
                return;
            }
        }
        for (id k in dict) {
            NSString *kStr = [k description];
            id val = dict[k];
            if ([kStr rangeOfString:bundleID options:NSCaseInsensitiveSearch].location != NSNotFound) {
                if ([val isKindOfClass:[NSString class]] && [(NSString *)val length] > 0) {
                    outContainers[@"__ACTIVE_ID__"] = val;
                } else {
                    parseCraneAppSubtree(val, outContainers);
                }
            } else if ([val isKindOfClass:[NSDictionary class]] || [val isKindOfClass:[NSArray class]]) {
                extractCraneConfigForBundle(val, bundleID, outContainers);
            }
        }
    } else if ([node isKindOfClass:[NSArray class]]) {
        for (id item in (NSArray *)node) {
            extractCraneConfigForBundle(item, bundleID, outContainers);
        }
    }
}

static NSString *findCraneNameByID(id node, NSString *targetID) {
    if (!node || !targetID || targetID.length == 0) return nil;
    if ([node isKindOfClass:[NSDictionary class]]) {
        NSDictionary *dict = (NSDictionary *)node;
        for (id k in dict) {
            NSString *kStr = [k description];
            id val = dict[k];
            if ([kStr caseInsensitiveCompare:targetID] == NSOrderedSame) {
                if ([val isKindOfClass:[NSString class]] && [val length] > 0 && !isUUIDLikeString(val)) return val;
                if ([val isKindOfClass:[NSDictionary class]]) {
                    for (NSString *nk in @[@"name", @"displayName", @"label", @"title", @"containerName"]) {
                        if ([val[nk] isKindOfClass:[NSString class]] && [val[nk] length] > 0 && !isUUIDLikeString(val[nk])) return val[nk];
                    }
                }
            }
            if ([val isKindOfClass:[NSString class]] && [val caseInsensitiveCompare:targetID] == NSOrderedSame) {
                for (NSString *nk in @[@"name", @"displayName", @"label", @"title", @"containerName"]) {
                    if ([dict[nk] isKindOfClass:[NSString class]] && [dict[nk] length] > 0 &&
                        ![dict[nk] isEqualToString:targetID] && !isUUIDLikeString(dict[nk])) {
                        return dict[nk];
                    }
                }
            }
            if ([val isKindOfClass:[NSDictionary class]] || [val isKindOfClass:[NSArray class]]) {
                NSString *found = findCraneNameByID(val, targetID);
                if (found) return found;
            }
        }
    } else if ([node isKindOfClass:[NSArray class]]) {
        for (id item in (NSArray *)node) {
            NSString *found = findCraneNameByID(item, targetID);
            if (found) return found;
        }
    }
    return nil;
}

static NSString *resolveReadableNameForCraneActiveID(NSString *activeID,
                                                     NSArray *containersList,
                                                     NSDictionary *craneMap,
                                                     NSArray *craneSources) {
    if (![activeID isKindOfClass:[NSString class]] || activeID.length == 0) return @"";
    if ([activeID caseInsensitiveCompare:@"default"] == NSOrderedSame) return @"Default";

    for (NSDictionary *p in containersList) {
        if (![p isKindOfClass:[NSDictionary class]]) continue;
        NSString *u = p[@"containerUUID"] ?: (p[@"uuid"] ?: @"");
        NSString *cid = p[@"craneIdentifier"] ?: (p[@"craneID"] ?: @"");
        NSString *mcm = p[@"mcmUUID"] ?: @"";
        NSString *name = p[@"containerName"] ?: (p[@"name"] ?: @"");
        if ([activeID caseInsensitiveCompare:u] == NSOrderedSame ||
            [activeID caseInsensitiveCompare:cid] == NSOrderedSame ||
            (mcm.length > 0 && [activeID caseInsensitiveCompare:mcm] == NSOrderedSame) ||
            [activeID caseInsensitiveCompare:name] == NSOrderedSame) {
            if (name.length > 0 && !isUUIDLikeString(name)) return name;
        }
    }

    NSDictionary *entry = [craneMap isKindOfClass:[NSDictionary class]] ? craneMap[[activeID lowercaseString]] : nil;
    if ([entry isKindOfClass:[NSDictionary class]] && [entry[@"name"] isKindOfClass:[NSString class]] &&
        [entry[@"name"] length] > 0 && !isUUIDLikeString(entry[@"name"])) {
        return entry[@"name"];
    }

    for (NSDictionary *src in craneSources) {
        NSString *found = findCraneNameByID(src, activeID);
        if (found.length > 0 && !isUUIDLikeString(found)) return found;
    }

    return isUUIDLikeString(activeID) ? @"" : activeID;
}

static NSMutableDictionary *buildOrMergeProfile(NSMutableDictionary *stateDict,
                                                NSMutableDictionary *byUUID,
                                                NSString *bundleID,
                                                NSString *uuid,
                                                NSString *craneID,
                                                NSString *mcmUUID,
                                                NSString *dName,
                                                NSString *path) {
    if (!bundleID) bundleID = BUNDLE_ID_INSTAGRAM;
    if (!uuid || uuid.length == 0) uuid = craneID ?: @"Default";
    if (!craneID || craneID.length == 0) craneID = uuid;

    NSMutableDictionary *profile = nil;
    NSString *preservedPath = (path && path.length > 0) ? path : nil;

    if ([byUUID[uuid] isKindOfClass:[NSDictionary class]] && byUUID[uuid][@"bootSessionUUID"]) {
        profile = [byUUID[uuid] mutableCopy];
        if (!preservedPath && [profile[@"path"] isKindOfClass:[NSString class]] && [profile[@"path"] length] > 0) {
            preservedPath = profile[@"path"];
        }
    }

    if (!profile) {
        for (NSString *existingKey in [byUUID allKeys]) {
            NSDictionary *cand = byUUID[existingKey];
            if (![cand isKindOfClass:[NSDictionary class]] || ![cand[@"bundleID"] isEqualToString:bundleID] || !cand[@"bootSessionUUID"]) continue;
            NSString *candCraneID = cand[@"craneIdentifier"] ?: @"";
            NSString *candName = cand[@"containerName"] ?: @"";
            NSString *candPath = cand[@"path"] ?: @"";
            if ([existingKey caseInsensitiveCompare:uuid] == NSOrderedSame ||
                (![craneID isEqualToString:@"Default"] && ([existingKey caseInsensitiveCompare:craneID] == NSOrderedSame ||
                                                           [candCraneID caseInsensitiveCompare:craneID] == NSOrderedSame)) ||
                (path.length > 0 && [candPath isEqualToString:path]) ||
                (dName.length > 0 && ![dName isEqualToString:@"Default"] && [candName caseInsensitiveCompare:dName] == NSOrderedSame)) {
                profile = [cand mutableCopy];
                if (!preservedPath && candPath.length > 0) preservedPath = candPath;
                if (![existingKey isEqualToString:uuid]) [byUUID removeObjectForKey:existingKey];
                break;
            }
        }
    }

    NSDictionary *disk = nil;
    if (preservedPath.length > 0) {
        disk = [NSDictionary dictionaryWithContentsOfFile:[preservedPath stringByAppendingPathComponent:[@"Library" stringByAppendingPathComponent:LOCAL_PROFILE_FILENAME]]];
        if (!profile && [disk isKindOfClass:[NSDictionary class]] && disk[@"bootSessionUUID"]) {
            profile = [disk mutableCopy];
        }
    }

    if (profile && [disk isKindOfClass:[NSDictionary class]]) {
        for (NSString *rk in @[@"spoofedBootEpoch", @"spoofedBootUsec", @"lastBootUUIDForTime"]) {
            if (!profile[rk] && disk[rk]) profile[rk] = disk[rk];
        }
        if ([disk[@"locationAnchored"] boolValue] && ![profile[@"locationAnchored"] boolValue]) {
            for (NSString *lk in @[@"locationAnchored", @"anchoredCountry", @"lastSyncedIP", @"lastAuditStatus", @"lastAuditScore", @"ispName", @"connType", @"cityCountry", @"timeZone", @"localeID", @"ipHistory"]) {
                if (disk[lk] != nil) profile[lk] = disk[lk];
            }
        }
    }

    NSString *cleanName = (dName && dName.length > 0) ? dName : @"Default";
    BOOL isNew = (!profile || !profile[@"bootSessionUUID"]);

    if (isNew) {
        uint64_t seed = randomSeedPrefs64(uuid);
        NSString *newBootUUID = [[NSUUID UUID] UUIDString];
        BOOL wasEnabled = (profile && profile[@"enabled"] != nil) ? [profile[@"enabled"] boolValue] : NO;

        profile = [@{
            @"schemaVersion": @(CURRENT_SCHEMA_VERSION),
            @"containerUUID": uuid,
            @"craneIdentifier": craneID,
            @"mcmUUID": mcmUUID ?: @"",
            @"containerName": cleanName,
            @"bundleID": bundleID,
            @"path": preservedPath ?: @"",
            @"enabled": @(wasEnabled),
            @"showDebugBadge": stateDict[@"showDebugBadge"] ?: @NO,
            @"spoofIDs": @YES,
            @"spoofLocation": @YES,
            @"spoofHardware": @YES,
            @"spoofSecurity": @YES,
            @"locationAnchored": @NO,
            @"anchoredCountry": @"",
            @"bootSessionUUID": newBootUUID,
            @"batteryLevel": @(0.28f + ((seed % 64) / 100.0f)),
            @"brightness": @(0.25f + (((seed >> 4) % 65) / 100.0f)),
            @"audioVolume": @(0.18f + (((seed >> 6) % 72) / 100.0f)),
            @"pasteboardCount": @(4 + (seed % 95)),
            @"lastSyncedIP": @"Sin auditar",
            @"lastAuditStatus": @"PENDIENTE",
            @"lastAuditScore": @(0),
            @"ispName": @"",
            @"connType": @"",
            @"cityCountry": @"No anclado",
            @"timeZone": @"America/New_York",
            @"localeID": @"en_US",
            @"ipHistory": @[]
        } mutableCopy];
        assignSpoofedBootTimeToProfile(profile, NO);
    } else {
        profile[@"schemaVersion"] = @(CURRENT_SCHEMA_VERSION);
        profile[@"containerUUID"] = uuid;
        profile[@"craneIdentifier"] = craneID;
        if (mcmUUID.length > 0) profile[@"mcmUUID"] = mcmUUID;
        profile[@"containerName"] = cleanName;
        profile[@"bundleID"] = bundleID;
        if (preservedPath.length > 0) profile[@"path"] = preservedPath;
        if (![profile[@"ipHistory"] isKindOfClass:[NSArray class]]) profile[@"ipHistory"] = @[];
    }

    long long savedBootSec = [profile[@"spoofedBootEpoch"] longLongValue];
    NSString *savedBootRef = profile[@"lastBootUUIDForTime"] ?: @"";
    time_t nowEpoch = time(NULL);
    long long realBootSec = readRealKernelBootSecPrefs();
    long long realUptimeWall = (realBootSec > 0 && realBootSec < (long long)nowEpoch) ? ((long long)nowEpoch - realBootSec) : 0;
    long long maxAllowedBootSec = (realBootSec > 0 && realBootSec < (long long)nowEpoch)
        ? (realBootSec - 600LL)
        : ((long long)nowEpoch - 600LL);
    long long maxHistorySpan = (realUptimeWall > 0) ? (realUptimeWall + (30LL * 86400LL)) : (30LL * 86400LL);

    if (savedBootSec <= 0 ||
        savedBootSec > maxAllowedBootSec ||
        ((long long)nowEpoch - savedBootSec) > maxHistorySpan ||
        ![savedBootRef isEqualToString:(profile[@"bootSessionUUID"] ?: @"")]) {
        assignSpoofedBootTimeToProfile(profile, NO);
    }

    BOOL masterOn = [stateDict[@"masterEnabled"] boolValue];
    BOOL appOn = [bundleID isEqualToString:BUNDLE_ID_INSTAGRAM]
        ? [stateDict[@"enableIG"] boolValue]
        : [stateDict[@"enableReddit"] boolValue];
    BOOL contOn = [profile[@"enabled"] boolValue];

    profile[@"masterEnabled"] = @(masterOn);
    profile[@"appEnabled"] = @(appOn);
    profile[@"effectiveShieldActive"] = @(masterOn && appOn && contOn);
    profile[@"showDebugBadge"] = stateDict[@"showDebugBadge"] ?: @NO;

    byUUID[uuid] = profile;
    writeContainerLocalPlistSafely(profile);
    return profile;
}

// ============================================================================
// CONSULTA HTTPS DE INTELIGENCIA DE RED (ipapi.is + FALLBACKS)
// ============================================================================
static void fetchLiveGeoFromHTTPS(NSArray<NSString *> *urls,
                                  NSUInteger index,
                                  NSString *ipapiKey,
                                  void (^completion)(NSDictionary *parsed, NSError *error)) {
    if (index >= urls.count) {
        if (completion) completion(nil, [NSError errorWithDomain:@"IGFarmShield" code:-1 userInfo:nil]);
        return;
    }

    NSString *urlStr = urls[index];
    NSURL *url = [NSURL URLWithString:urlStr];
    NSURLSessionConfiguration *cfg = [NSURLSessionConfiguration ephemeralSessionConfiguration];
    cfg.requestCachePolicy = NSURLRequestReloadIgnoringLocalCacheData;
    cfg.URLCache = nil;
    cfg.HTTPCookieStorage = nil;
    cfg.timeoutIntervalForRequest = 10.0;
    NSURLSession *session = [NSURLSession sessionWithConfiguration:cfg];

    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:url];
    [req setValue:@"Mozilla/5.0 (iPhone; CPU iPhone OS 16_6 like Mac OS X)" forHTTPHeaderField:@"User-Agent"];
    if ([urlStr containsString:@"api.ipapi.is"] && ipapiKey.length > 0) {
        [req setValue:ipapiKey forHTTPHeaderField:@"X-API-Key"];
    }

    [[session dataTaskWithRequest:req completionHandler:^(NSData *data, NSURLResponse *resp, NSError *err) {
        if (!data || err) {
            fetchLiveGeoFromHTTPS(urls, index + 1, ipapiKey, completion);
            return;
        }
        NSDictionary *json = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
        if (![json isKindOfClass:[NSDictionary class]] || json[@"error"] != nil) {
            fetchLiveGeoFromHTTPS(urls, index + 1, ipapiKey, completion);
            return;
        }

        NSString *ip = nil, *isp = nil, *cc = nil, *city = nil, *region = nil, *tz = nil;
        NSString *source = @"HTTPS";
        NSString *connType = @"ISP";
        BOOL hasThreat = NO, isDC = NO, isVPN = NO, isProxy = NO, isTor = NO, isAbuser = NO, isMobile = NO, isCrawler = NO;
        double abuserScore = 0.0;

        // 1. Parser de api.ipapi.is (inteligencia completa de red + amenazas)
        if ([urlStr containsString:@"api.ipapi.is"] && [json[@"ip"] isKindOfClass:[NSString class]]) {
            source = @"ipapi.is";
            ip = safeJSONString(json[@"ip"], @"");
            NSDictionary *loc = [json[@"location"] isKindOfClass:[NSDictionary class]] ? json[@"location"] : @{};
            NSDictionary *comp = [json[@"company"] isKindOfClass:[NSDictionary class]] ? json[@"company"] : @{};
            NSDictionary *asn = [json[@"asn"] isKindOfClass:[NSDictionary class]] ? json[@"asn"] : @{};

            cc = safeJSONString(loc[@"country_code"], safeJSONString(json[@"country_code"], @"US"));
            city = safeJSONString(loc[@"city"], safeJSONString(json[@"city"], @""));
            region = safeJSONString(loc[@"state"], safeJSONString(json[@"region"], @""));
            tz = safeJSONString(loc[@"timezone"], safeJSONString(json[@"timezone"], @""));
            isp = safeJSONString(comp[@"name"], safeJSONString(asn[@"org"], safeJSONString(asn[@"descr"], @"ISP")));

            hasThreat = YES;
            isDC = safeJSONBool(json[@"is_datacenter"]);
            isVPN = safeJSONBool(json[@"is_vpn"]);
            isProxy = safeJSONBool(json[@"is_proxy"]);
            isTor = safeJSONBool(json[@"is_tor"]);
            isAbuser = safeJSONBool(json[@"is_abuser"]);
            isMobile = safeJSONBool(json[@"is_mobile"]);
            isCrawler = safeJSONBool(json[@"is_crawler"]);

            double compAbuse = parseAbuserScoreDouble(comp[@"abuser_score"]);
            double asnAbuse = parseAbuserScoreDouble(asn[@"abuser_score"]);
            abuserScore = MAX(compAbuse, asnAbuse);

            NSString *cType = [safeJSONString(comp[@"type"], safeJSONString(asn[@"type"], @"")) lowercaseString];
            if ([cType isEqualToString:@"hosting"]) isDC = YES;

            if (isDC) connType = @"Datacenter";
            else if (isMobile) connType = @"Móvil";
            else if ([cType isEqualToString:@"isp"]) connType = @"Residencial";
            else if ([cType isEqualToString:@"business"] || [cType isEqualToString:@"education"]) connType = @"Empresa";
            else connType = @"ISP";
        }
        // 2. Parser de ipwho.is
        else if ([json[@"ip"] isKindOfClass:[NSString class]] && [json[@"success"] respondsToSelector:@selector(boolValue)] && [json[@"success"] boolValue]) {
            source = @"ipwho.is";
            ip = safeJSONString(json[@"ip"], @"");
            NSDictionary *conn = [json[@"connection"] isKindOfClass:[NSDictionary class]] ? json[@"connection"] : @{};
            NSDictionary *tzD = [json[@"timezone"] isKindOfClass:[NSDictionary class]] ? json[@"timezone"] : @{};
            isp = safeJSONString(conn[@"isp"], safeJSONString(conn[@"org"], @"ISP"));
            cc = safeJSONString(json[@"country_code"], @"US");
            city = safeJSONString(json[@"city"], @"");
            region = safeJSONString(json[@"region"], @"");
            tz = safeJSONString(tzD[@"id"], @"");
            if ([json[@"security"] isKindOfClass:[NSDictionary class]]) {
                NSDictionary *sec = json[@"security"];
                hasThreat = YES;
                isDC = safeJSONBool(sec[@"hosting"]);
                isVPN = safeJSONBool(sec[@"vpn"]);
                isProxy = safeJSONBool(sec[@"proxy"]);
                isTor = safeJSONBool(sec[@"tor"]);
                isMobile = safeJSONBool(sec[@"mobile"]);
                connType = isDC ? @"Datacenter" : (isMobile ? @"Móvil" : @"ISP");
            }
        }
        // 3. Parser de ipapi.co
        else if ([json[@"ip"] isKindOfClass:[NSString class]] && [json[@"country_code"] isKindOfClass:[NSString class]]) {
            source = @"ipapi.co";
            ip = safeJSONString(json[@"ip"], @"");
            isp = safeJSONString(json[@"org"], @"ISP");
            cc = safeJSONString(json[@"country_code"], @"US");
            city = safeJSONString(json[@"city"], @"");
            region = safeJSONString(json[@"region"], @"");
            tz = safeJSONString(json[@"timezone"], @"");
        }
        // 4. Parser de ipinfo.io
        else if ([json[@"ip"] isKindOfClass:[NSString class]] && [json[@"country"] isKindOfClass:[NSString class]] && [json[@"timezone"] isKindOfClass:[NSString class]]) {
            source = @"ipinfo.io";
            ip = safeJSONString(json[@"ip"], @"");
            isp = safeJSONString(json[@"org"], @"ISP");
            cc = safeJSONString(json[@"country"], @"US");
            city = safeJSONString(json[@"city"], @"");
            region = safeJSONString(json[@"region"], @"");
            tz = safeJSONString(json[@"timezone"], @"");
        }
        // 5. Parser de freeipapi.com
        else if ([json[@"ipAddress"] isKindOfClass:[NSString class]] && [json[@"countryCode"] isKindOfClass:[NSString class]]) {
            source = @"freeipapi";
            ip = safeJSONString(json[@"ipAddress"], @"");
            isp = safeJSONString(json[@"asnOrganization"], @"ISP");
            cc = safeJSONString(json[@"countryCode"], @"US");
            city = safeJSONString(json[@"cityName"], @"");
            region = safeJSONString(json[@"regionName"], @"");
            NSArray *tzArr = [json[@"timeZones"] isKindOfClass:[NSArray class]] ? json[@"timeZones"] : nil;
            tz = (tzArr && tzArr.count > 0) ? safeJSONString(tzArr.firstObject, @"America/New_York") : @"America/New_York";
        }

        if (ip.length > 0 && tz.length > 0) {
            if (completion) {
                completion(@{
                    @"ip": ip,
                    @"isp": isp.length > 0 ? isp : @"ISP",
                    @"cc": [cc.length > 0 ? cc : @"US" uppercaseString],
                    @"city": city ?: @"",
                    @"region": region ?: @"",
                    @"tz": tz,
                    @"source": source,
                    @"connType": connType,
                    @"hasThreatIntel": @(hasThreat),
                    @"isDatacenter": @(isDC),
                    @"isVPN": @(isVPN),
                    @"isProxy": @(isProxy),
                    @"isTor": @(isTor),
                    @"isAbuser": @(isAbuser),
                    @"isMobile": @(isMobile),
                    @"isCrawler": @(isCrawler),
                    @"abuserScore": @(abuserScore)
                }, nil);
            }
        } else {
            fetchLiveGeoFromHTTPS(urls, index + 1, ipapiKey, completion);
        }
    }] resume];
    [session finishTasksAndInvalidate];
}

// ============================================================================
// DECLARACION DE CONTROLADORES (v2.5.3)
// ============================================================================
@interface IGFarmRootListController : UIViewController <UITableViewDelegate, UITableViewDataSource>
@property (nonatomic, weak) id rootController;
@property (nonatomic, weak) id parentController;
@property (nonatomic, strong) id specifier;
@property (nonatomic, strong) UITableView *tableView;
@property (nonatomic, strong) NSMutableDictionary *state;
@property (nonatomic, strong) NSMutableArray *igContainersList;
@property (nonatomic, strong) NSMutableArray *redditContainersList;
@property (nonatomic, strong) NSMutableDictionary *editsContainersByName;
@property (nonatomic, assign) NSUInteger editsContainerCount;
@property (nonatomic, strong) NSString *igActiveCraneName;
@property (nonatomic, strong) NSString *editsActiveCraneName;
@property (nonatomic, assign) BOOL craneEditsDesync;
@property (nonatomic, assign) BOOL tunnelActive;
@property (nonatomic, strong) NSString *tunnelInterfaceName;
@property (nonatomic, strong) NSString *tunnelLocalIP;
@property (nonatomic, assign) BOOL isScanning;
@property (nonatomic, assign) BOOL isCleaning;
@property (nonatomic, strong) NSString *lastCleanupSummary;
- (void)refreshAllAsyncWithCompletion:(void (^)(void))completion;
- (void)syncAllContainerLocalPlists;
- (BOOL)hasMirroredEditsForContainerName:(NSString *)cName;
- (NSUInteger)mirroredEditsPairedCount;
- (NSArray<NSString *> *)unpairedEditsNames;
- (NSUInteger)containersNeedingRebootCount;
- (NSMutableDictionary *)profileForUUID:(NSString *)uuid;
- (void)saveProfile:(NSMutableDictionary *)profile forUUID:(NSString *)uuid killBundle:(NSString *)bundleID;
- (void)setContainer:(NSString *)targetUUID enabled:(BOOL)enabled inBundle:(NSString *)bundleID;
- (NSDictionary *)rebootGuardStatusForUUID:(NSString *)uuid;
- (void)recordSimulatedRebootForProfile:(NSDictionary *)profile;
- (void)clearRebootGuardLog;
- (void)setShowDebugBadgeEnabled:(BOOL)enabled;
- (void)setIpapiKey:(NSString *)apiKey;
- (void)presentRebootGuardReportFrom:(UIViewController *)vc;
@end

@interface IGFarmAppContainersController : UIViewController <UITableViewDelegate, UITableViewDataSource>
@property (nonatomic, strong) NSString *bundleID;
@property (nonatomic, strong) NSString *appTitle;
@property (nonatomic, strong) NSString *appStateKey;
@property (nonatomic, strong) NSMutableArray *containers;
@property (nonatomic, weak) IGFarmRootListController *parentRoot;
@property (nonatomic, strong) UITableView *tableView;
@end

@interface IGFarmContainerDetailController : UIViewController <UITableViewDelegate, UITableViewDataSource>
@property (nonatomic, strong) NSString *bundleID;
@property (nonatomic, strong) NSString *containerUUID;
@property (nonatomic, strong) NSMutableDictionary *profile;
@property (nonatomic, weak) IGFarmRootListController *parentRoot;
@property (nonatomic, strong) UITableView *tableView;
@end

@interface IGFarmDiagnosticsController : UIViewController <UITableViewDelegate, UITableViewDataSource>
@property (nonatomic, weak) IGFarmRootListController *parentRoot;
@property (nonatomic, strong) UITableView *tableView;
@end

// ===================== FIN PARTE 1 DE 2 =====================
// ===================== INICIO PARTE 2 DE 2 =====================

static UILabel *makeStatusPill(NSString *text, UIColor *tintColor) {
    UILabel *lbl = [[UILabel alloc] init];
    lbl.text = text;
    lbl.font = [UIFont systemFontOfSize:11.0 weight:UIFontWeightSemibold];
    lbl.textAlignment = NSTextAlignmentCenter;
    lbl.textColor = tintColor;
    lbl.backgroundColor = [tintColor colorWithAlphaComponent:0.13];
    lbl.layer.cornerRadius = 8.0;
    lbl.clipsToBounds = YES;
    lbl.adjustsFontSizeToFitWidth = YES;
    lbl.minimumScaleFactor = 0.78;
    return lbl;
}

static BOOL isAuditWarningStatus(NSString *st) {
    if (![st isKindOfClass:[NSString class]]) return NO;
    return ([st isEqualToString:@"ALERTA"] || [st isEqualToString:@"ADVERTENCIA"]);
}

// ============================================================================
// 1. PANTALLA PRINCIPAL (DASHBOARD COMPACTO EN ESPAÑOL)
// ============================================================================
@implementation IGFarmRootListController

// Compatibilidad con PreferenceLoader
- (instancetype)initForContentSize:(CGSize)contentSize { return [self init]; }
- (void)viewWillBecomeVisible:(void *)source {}
- (void)setRootController:(id)rootController { _rootController = rootController; }
- (void)setParentController:(id)parentController { _parentController = parentController; }
- (void)setSpecifier:(id)specifier { _specifier = specifier; }
- (void)handleURL:(NSDictionary *)dictionary {}
- (BOOL)canBeShownFromSuspendedState { return YES; }
- (void)willResignActive {}
- (void)willBecomeActive {}
- (void)suspend {}
- (void)didLock {}
- (void)willUnlock {}
- (void)didUnlock {}
- (void)didWake {}
- (void)showController:(id)controller {}
- (void)showController:(id)controller animate:(BOOL)animate {}
- (void)statusBarWillAnimateByHeight:(double)height {}
- (void)setPreferenceValue:(id)value specifier:(id)specifier {}
- (id)readPreferenceValue:(id)specifier { return nil; }

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"IGFarmShield";

    NSDictionary *loaded = [NSDictionary dictionaryWithContentsOfFile:STATE_PLIST];
    if (!loaded) loaded = [NSDictionary dictionaryWithContentsOfFile:MIRROR_STATE_PLIST];
    self.state = loaded ? [loaded mutableCopy] : [NSMutableDictionary dictionary];

    if (!self.state[@"masterEnabled"]) self.state[@"masterEnabled"] = @NO;
    if (!self.state[@"exclusiveMode"]) self.state[@"exclusiveMode"] = @NO;
    if (!self.state[@"enableIG"]) self.state[@"enableIG"] = @NO;
    if (!self.state[@"enableReddit"]) self.state[@"enableReddit"] = @NO;
    if (!self.state[@"showDebugBadge"]) self.state[@"showDebugBadge"] = @NO;
    if (![self.state[@"ipapiKey"] isKindOfClass:[NSString class]]) self.state[@"ipapiKey"] = @"";
    if (![self.state[@"containersByUUID"] isKindOfClass:[NSDictionary class]]) {
        self.state[@"containersByUUID"] = [NSMutableDictionary dictionary];
    }
    if (![self.state[@"rebootGuardLog"] isKindOfClass:[NSArray class]]) {
        self.state[@"rebootGuardLog"] = @[];
    }
    self.state[@"schemaVersion"] = @(CURRENT_SCHEMA_VERSION);

    self.igContainersList = [NSMutableArray array];
    self.redditContainersList = [NSMutableArray array];
    self.editsContainersByName = [NSMutableDictionary dictionary];
    self.editsContainerCount = 0;
    self.igActiveCraneName = @"";
    self.editsActiveCraneName = @"";
    self.craneEditsDesync = NO;
    self.tunnelInterfaceName = @"Inactivo";
    self.tunnelLocalIP = @"";
    self.isCleaning = NO;
    self.lastCleanupSummary = nil;

    self.tableView = [[UITableView alloc] initWithFrame:self.view.bounds style:UITableViewStyleInsetGrouped];
    self.tableView.delegate = self;
    self.tableView.dataSource = self;
    self.tableView.rowHeight = 46.0;
    self.tableView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;

    UIRefreshControl *rc = [[UIRefreshControl alloc] init];
    [rc addTarget:self action:@selector(handlePullRefresh:) forControlEvents:UIControlEventValueChanged];
    self.tableView.refreshControl = rc;

    self.tableView.tableHeaderView = [self buildHeaderBannerView];
    [self.view addSubview:self.tableView];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self refreshAllAsyncWithCompletion:nil];
}

- (void)handlePullRefresh:(UIRefreshControl *)rc {
    triggerHaptic();
    [self refreshAllAsyncWithCompletion:^{
        [rc endRefreshing];
    }];
}

- (BOOL)hasMirroredEditsForContainerName:(NSString *)cName {
    if (![cName isKindOfClass:[NSString class]] || cName.length == 0) return NO;
    return (self.editsContainersByName[[cName lowercaseString]] != nil);
}

- (NSUInteger)mirroredEditsPairedCount {
    NSUInteger paired = 0;
    for (NSDictionary *ig in self.igContainersList) {
        if ([self hasMirroredEditsForContainerName:ig[@"containerName"]]) {
            paired++;
        }
    }
    return paired;
}

- (NSArray<NSString *> *)unpairedEditsNames {
    NSMutableSet<NSString *> *igNamesLower = [NSMutableSet set];
    for (NSDictionary *ig in self.igContainersList) {
        NSString *n = ig[@"containerName"] ?: @"";
        if (n.length > 0) [igNamesLower addObject:[n lowercaseString]];
    }
    NSMutableArray<NSString *> *unpaired = [NSMutableArray array];
    for (NSString *k in self.editsContainersByName) {
        if (![igNamesLower containsObject:k]) {
            NSDictionary *meta = self.editsContainersByName[k];
            NSString *name = [meta[@"name"] isKindOfClass:[NSString class]] ? meta[@"name"] : k;
            if (name.length > 0 && !isUUIDLikeString(name)) {
                [unpaired addObject:name];
            }
        }
    }
    [unpaired sortUsingSelector:@selector(localizedCaseInsensitiveCompare:)];
    return unpaired;
}

- (NSUInteger)containersNeedingRebootCount {
    NSUInteger count = 0;
    for (NSArray *list in @[self.igContainersList ?: @[], self.redditContainersList ?: @[]]) {
        for (NSDictionary *p in list) {
            if (![p[@"enabled"] boolValue]) continue;
            NSDictionary *adv = evaluateRebootAdvisorForProfile(self.state, p);
            if ([adv[@"status"] isEqualToString:@"SUGERIDO"]) {
                count++;
            }
        }
    }
    return count;
}

- (NSUInteger)totalActiveContainersCount {
    BOOL masterOn = [self.state[@"masterEnabled"] boolValue];
    if (!masterOn) return 0;
    NSUInteger count = 0;
    if ([self.state[@"enableIG"] boolValue]) {
        for (NSDictionary *p in self.igContainersList) {
            if ([p[@"enabled"] boolValue]) count++;
        }
    }
    if ([self.state[@"enableReddit"] boolValue]) {
        for (NSDictionary *p in self.redditContainersList) {
            if ([p[@"enabled"] boolValue]) count++;
        }
    }
    return count;
}

- (NSDictionary *)rebootGuardStatusForUUID:(NSString *)uuid {
    return evaluateRebootGuard24h(self.state, uuid);
}

- (void)recordSimulatedRebootForProfile:(NSDictionary *)profile {
    if (![profile isKindOfClass:[NSDictionary class]]) return;
    NSString *uuid = [profile[@"containerUUID"] isKindOfClass:[NSString class]] ? profile[@"containerUUID"] : @"";
    NSString *name = [profile[@"containerName"] isKindOfClass:[NSString class]] ? profile[@"containerName"] : @"Cuenta";
    NSString *bID = [profile[@"bundleID"] isKindOfClass:[NSString class]] ? profile[@"bundleID"] : BUNDLE_ID_INSTAGRAM;
    recordRebootGuardEvent(self.state, uuid, name, bID);
    writeGlobalStateSafely(self.state);
}

- (void)clearRebootGuardLog {
    self.state[@"rebootGuardLog"] = @[];
    writeGlobalStateSafely(self.state);
    [self.tableView reloadData];
}

- (void)setShowDebugBadgeEnabled:(BOOL)enabled {
    self.state[@"showDebugBadge"] = @(enabled);
    [self syncAllContainerLocalPlists];
    killAllManagedAppsAsync(nil);
    [self.tableView reloadData];
}

- (void)setIpapiKey:(NSString *)apiKey {
    NSString *clean = [apiKey isKindOfClass:[NSString class]]
        ? [apiKey stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]]
        : @"";
    self.state[@"ipapiKey"] = clean ?: @"";
    writeGlobalStateSafely(self.state);
    [self.tableView reloadData];
}

- (UIView *)buildHeaderBannerView {
    CGFloat width = self.tableView.bounds.size.width > 0 ? self.tableView.bounds.size.width : [UIScreen mainScreen].bounds.size.width;
    UIView *header = [[UIView alloc] initWithFrame:CGRectMake(0, 0, width, 118)];
    header.backgroundColor = [UIColor clearColor];

    CGFloat cardW = width - 32.0;
    UIView *card = [[UIView alloc] initWithFrame:CGRectMake(16, 10, cardW, 100)];
    card.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    card.backgroundColor = [UIColor secondarySystemGroupedBackgroundColor];
    card.layer.cornerRadius = 14.0;
    card.clipsToBounds = YES;

    BOOL masterOn = [self.state[@"masterEnabled"] boolValue];
    NSUInteger activeCount = [self totalActiveContainersCount];
    BOOL shielded = (masterOn && activeCount > 0);
    NSUInteger pairedEdits = [self mirroredEditsPairedCount];

    UIColor *logoColor = self.craneEditsDesync
        ? [UIColor systemRedColor]
        : ((shielded && !self.tunnelActive)
            ? [UIColor systemOrangeColor]
            : (shielded ? [UIColor colorWithRed:0.10 green:0.15 blue:0.34 alpha:1.0] : [UIColor systemGrayColor]));

    UIImageView *ghostView = [[UIImageView alloc] initWithFrame:CGRectMake(14, 13, 40, 40)];
    ghostView.image = renderGhostLogoIcon(CGSizeMake(40, 40), logoColor);
    ghostView.layer.cornerRadius = 10.0;
    ghostView.clipsToBounds = YES;
    [card addSubview:ghostView];

    UILabel *titleLbl = [[UILabel alloc] initWithFrame:CGRectMake(64, 13, cardW - 134, 21)];
    titleLbl.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    titleLbl.font = [UIFont systemFontOfSize:17.0 weight:UIFontWeightBold];
    titleLbl.text = @"IGFarmShield";
    [card addSubview:titleLbl];

    UILabel *verPill = [[UILabel alloc] initWithFrame:CGRectMake(cardW - 62, 14, 48, 20)];
    verPill.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin;
    verPill.text = @"v2.5.3";
    verPill.font = [UIFont monospacedDigitSystemFontOfSize:11.0 weight:UIFontWeightSemibold];
    verPill.textAlignment = NSTextAlignmentCenter;
    verPill.textColor = [UIColor secondaryLabelColor];
    verPill.backgroundColor = [[UIColor tertiaryLabelColor] colorWithAlphaComponent:0.16];
    verPill.layer.cornerRadius = 6.0;
    verPill.clipsToBounds = YES;
    [card addSubview:verPill];

    UILabel *subLbl = [[UILabel alloc] initWithFrame:CGRectMake(64, 35, cardW - 78, 16)];
    subLbl.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    subLbl.font = [UIFont systemFontOfSize:12.5 weight:UIFontWeightRegular];
    subLbl.textColor = [UIColor secondaryLabelColor];
    subLbl.text = self.isScanning ? @"Actualizando Crane..." : @"Blindaje pasivo · Crane";
    [card addSubview:subLbl];

    NSString *shieldTxt = shielded
        ? [NSString stringWithFormat:@"Escudo · %lu", (unsigned long)activeCount]
        : @"Escudo · Off";
    UIColor *shieldCol = shielded ? [UIColor systemGreenColor] : [UIColor systemGrayColor];

    NSString *proxyTxt = self.tunnelActive
        ? [NSString stringWithFormat:@"Proxy · %@", [self.tunnelInterfaceName uppercaseString]]
        : @"Proxy · Off";
    UIColor *proxyCol = self.tunnelActive
        ? [UIColor systemGreenColor]
        : (shielded ? [UIColor systemOrangeColor] : [UIColor systemGrayColor]);

    NSString *editsTxt = @"Edits · —";
    UIColor *editsCol = [UIColor systemGrayColor];
    if (self.craneEditsDesync) {
        editsTxt = @"Edits · Cruzado";
        editsCol = [UIColor systemRedColor];
    } else if (self.editsContainerCount > 0) {
        editsTxt = (pairedEdits > 0)
            ? [NSString stringWithFormat:@"Edits · %lu/%lu", (unsigned long)pairedEdits, (unsigned long)self.editsContainerCount]
            : @"Edits · Sin par";
        editsCol = (pairedEdits > 0) ? [UIColor systemPurpleColor] : [UIColor systemOrangeColor];
    }

    UIStackView *pillsStack = [[UIStackView alloc] initWithArrangedSubviews:@[
        makeStatusPill(shieldTxt, shieldCol),
        makeStatusPill(proxyTxt, proxyCol),
        makeStatusPill(editsTxt, editsCol)
    ]];
    pillsStack.frame = CGRectMake(14, 63, cardW - 28, 24);
    pillsStack.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    pillsStack.axis = UILayoutConstraintAxisHorizontal;
    pillsStack.distribution = UIStackViewDistributionFillEqually;
    pillsStack.spacing = 8.0;
    [card addSubview:pillsStack];

    [header addSubview:card];
    return header;
}

- (void)refreshAllAsyncWithCompletion:(void (^)(void))completion {
    if (self.isScanning) {
        if (completion) completion();
        return;
    }
    self.isScanning = YES;

    NSMutableDictionary *workingState = [[NSMutableDictionary alloc] initWithDictionary:self.state copyItems:NO];
    NSDictionary *origByUUID = [self.state[@"containersByUUID"] isKindOfClass:[NSDictionary class]] ? self.state[@"containersByUUID"] : @{};
    NSMutableDictionary *workingByUUID = [NSMutableDictionary dictionary];
    for (NSString *k in origByUUID) {
        if ([origByUUID[k] isKindOfClass:[NSDictionary class]]) {
            workingByUUID[k] = [origByUUID[k] mutableCopy];
        }
    }
    workingState[@"containersByUUID"] = workingByUUID;
    workingState[@"rebootGuardLog"] = prunedRebootGuardEvents24h(workingState);

    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSString *tIf = @"Inactivo";
        NSString *tIP = @"";
        BOOL tUp = detectLiveProxyTunnel(&tIf, &tIP);

        NSFileManager *fm = [NSFileManager defaultManager];
        NSMutableArray *craneSources = [NSMutableArray array];

        for (NSString *pPath in @[CRANE_PREFS_JB, CRANE_MAIN_JB, CRANE_PREFS_VAR, CRANE_MAIN_VAR]) {
            NSDictionary *d = [NSDictionary dictionaryWithContentsOfFile:pPath];
            if ([d isKindOfClass:[NSDictionary class]] && d.count > 0) [craneSources addObject:d];
        }

        NSArray *craneDirs = @[
            @"/var/jb/var/mobile/Library/Application Support/Crane",
            @"/var/mobile/Library/Application Support/Crane",
            @"/var/jb/var/mobile/Library/Crane",
            @"/var/mobile/Library/Crane"
        ];
        for (NSString *cDir in craneDirs) {
            if (![fm fileExistsAtPath:cDir]) continue;
            NSArray *files = [fm subpathsOfDirectoryAtPath:cDir error:nil];
            for (NSString *f in files) {
                if ([f hasSuffix:@".plist"]) {
                    NSDictionary *d = [NSDictionary dictionaryWithContentsOfFile:[cDir stringByAppendingPathComponent:f]];
                    if ([d isKindOfClass:[NSDictionary class]] && d.count > 0) [craneSources addObject:d];
                }
            }
        }

        for (NSString *domain in @[@"com.opa334.crane", @"com.opa334.craneprefs"]) {
            CFPreferencesAppSynchronize((__bridge CFStringRef)domain);
            for (NSString *user in @[@"mobile", @"root"]) {
                CFDictionaryRef cfDict = CFPreferencesCopyMultiple(NULL, (__bridge CFStringRef)domain, (__bridge CFStringRef)user, kCFPreferencesAnyHost);
                if (cfDict) {
                    NSDictionary *d = CFBridgingRelease(cfDict);
                    if (d.count > 0) [craneSources addObject:d];
                }
            }
            NSDictionary *ud = [[[NSUserDefaults alloc] initWithSuiteName:domain] dictionaryRepresentation];
            if (ud.count > 0) [craneSources addObject:ud];
        }

        NSMutableDictionary *igCraneMap = [NSMutableDictionary dictionary];
        NSMutableDictionary *editsCraneMap = [NSMutableDictionary dictionary];
        NSMutableDictionary *rdCraneMap = [NSMutableDictionary dictionary];
        for (NSDictionary *src in craneSources) {
            extractCraneConfigForBundle(src, BUNDLE_ID_INSTAGRAM, igCraneMap);
            extractCraneConfigForBundle(src, BUNDLE_ID_EDITS, editsCraneMap);
            extractCraneConfigForBundle(src, BUNDLE_ID_REDDIT, rdCraneMap);
        }

        NSString *igActiveID = igCraneMap[@"__ACTIVE_ID__"];
        NSString *editsActiveID = editsCraneMap[@"__ACTIVE_ID__"];
        NSString *rdActiveID = rdCraneMap[@"__ACTIVE_ID__"];
        [igCraneMap removeObjectForKey:@"__ACTIVE_ID__"];
        [editsCraneMap removeObjectForKey:@"__ACTIVE_ID__"];
        [rdCraneMap removeObjectForKey:@"__ACTIVE_ID__"];

        BOOL igHasCrane = (igCraneMap.count > 0 || igActiveID.length > 0);
        BOOL editsHasCrane = (editsCraneMap.count > 0 || editsActiveID.length > 0);
        BOOL rdHasCrane = (rdCraneMap.count > 0 || rdActiveID.length > 0);

        NSMutableArray *igList = [NSMutableArray array];
        NSMutableArray *rdList = [NSMutableArray array];
        NSMutableArray *editsList = [NSMutableArray array];
        NSMutableDictionary *editsByName = [NSMutableDictionary dictionary];
        NSMutableSet *seenIG = [NSMutableSet set];
        NSMutableSet *seenRD = [NSMutableSet set];
        NSMutableSet *seenEdits = [NSMutableSet set];

        NSString *appsDir = @"/var/mobile/Containers/Data/Application";
        NSArray *uuids = [fm contentsOfDirectoryAtPath:appsDir error:nil];

        for (NSString *folderUUID in uuids) {
            NSString *fullPath = [appsDir stringByAppendingPathComponent:folderUUID];
            NSString *metaPath = [fullPath stringByAppendingPathComponent:@".com.apple.mobile_container_manager.metadata.plist"];
            NSDictionary *meta = [NSDictionary dictionaryWithContentsOfFile:metaPath];
            if (![meta isKindOfClass:[NSDictionary class]]) continue;

            NSString *mcmID = meta[@"MCMMetadataIdentifier"] ?: @"";
            BOOL isIG = ([mcmID caseInsensitiveCompare:BUNDLE_ID_INSTAGRAM] == NSOrderedSame);
            BOOL isEdits = ([mcmID caseInsensitiveCompare:BUNDLE_ID_EDITS] == NSOrderedSame);
            BOOL isRD = ([mcmID caseInsensitiveCompare:BUNDLE_ID_REDDIT] == NSOrderedSame);
            if (!isIG && !isEdits && !isRD) continue;

            NSString *bundleID = isIG ? BUNDLE_ID_INSTAGRAM : (isEdits ? BUNDLE_ID_EDITS : BUNDLE_ID_REDDIT);
            NSMutableDictionary *craneMap = isIG ? igCraneMap : (isEdits ? editsCraneMap : rdCraneMap);
            NSMutableSet *seenKeys = isIG ? seenIG : (isEdits ? seenEdits : seenRD);

            NSString *craneID = nil;
            NSString *detectedName = nil;
            NSString *mcmUUID = [meta[@"MCMMetadataUUID"] isKindOfClass:[NSString class]] ? meta[@"MCMMetadataUUID"] : nil;

            for (NSString *rk in @[@"com.opa334.crane.container.name", @"craneContainerName"]) {
                if ([meta[rk] isKindOfClass:[NSString class]] && [meta[rk] length] > 0) detectedName = meta[rk];
            }
            for (NSString *ik in @[@"com.opa334.crane.container.identifier", @"com.opa334.crane.container.id", @"craneContainerIdentifier"]) {
                if ([meta[ik] isKindOfClass:[NSString class]] && [meta[ik] length] > 0) craneID = meta[ik];
            }
            NSDictionary *userInfo = meta[@"MCMMetadataUserInfo"];
            if ([userInfo isKindOfClass:[NSDictionary class]] && userInfo.count > 0) {
                for (NSString *k in userInfo) {
                    NSString *kl = [k lowercaseString];
                    id val = userInfo[k];
                    if ([val isKindOfClass:[NSString class]] && [val length] > 0) {
                        if ([kl containsString:@"name"] || [kl containsString:@"label"] || [kl containsString:@"title"]) {
                            detectedName = val;
                        } else if (([kl containsString:@"id"] || [kl containsString:@"crane"] || [kl containsString:@"container"] || [kl containsString:@"uuid"]) && ![val isEqualToString:bundleID]) {
                            craneID = val;
                        }
                    }
                }
            }

            NSDictionary *localSaved = [NSDictionary dictionaryWithContentsOfFile:[fullPath stringByAppendingPathComponent:[@"Library" stringByAppendingPathComponent:LOCAL_PROFILE_FILENAME]]];
            if ([localSaved isKindOfClass:[NSDictionary class]]) {
                NSString *savedCID = localSaved[@"craneIdentifier"];
                if (!craneID && [savedCID isKindOfClass:[NSString class]] && savedCID.length > 0 && [savedCID caseInsensitiveCompare:@"Default"] != NSOrderedSame) {
                    craneID = savedCID;
                }
                NSString *savedName = localSaved[@"containerName"];
                if (!detectedName && [savedName isKindOfClass:[NSString class]] && savedName.length > 0 &&
                    [savedName caseInsensitiveCompare:@"Default"] != NSOrderedSame && !isUUIDLikeString(savedName)) {
                    detectedName = savedName;
                }
            }

            NSDictionary *cEntry = nil;
            if (craneID.length > 0) cEntry = craneMap[[craneID lowercaseString]];
            if (!cEntry && mcmUUID.length > 0) cEntry = craneMap[[mcmUUID lowercaseString]];
            if (!cEntry) cEntry = craneMap[[folderUUID lowercaseString]];
            if (!cEntry && detectedName.length > 0) cEntry = craneMap[[detectedName lowercaseString]];

            if ([cEntry isKindOfClass:[NSDictionary class]]) {
                if ([cEntry[@"name"] length] > 0 && !isUUIDLikeString(cEntry[@"name"])) detectedName = cEntry[@"name"];
                if ([cEntry[@"id"] length] > 0) craneID = cEntry[@"id"];
            }

            if (!detectedName || isUUIDLikeString(detectedName)) {
                for (NSDictionary *src in craneSources) {
                    if (craneID.length > 0) detectedName = findCraneNameByID(src, craneID);
                    if (detectedName) break;
                    if (mcmUUID.length > 0) detectedName = findCraneNameByID(src, mcmUUID);
                    if (detectedName) break;
                    detectedName = findCraneNameByID(src, folderUUID);
                    if (detectedName) break;
                }
            }

            if (!craneID || craneID.length == 0) {
                if ((!userInfo || userInfo.count == 0) && ![seenKeys containsObject:@"default"]) {
                    craneID = @"Default";
                } else if (mcmUUID.length > 0) {
                    craneID = mcmUUID;
                } else {
                    craneID = folderUUID;
                }
            }
            if (!detectedName || detectedName.length == 0 || isUUIDLikeString(detectedName)) {
                detectedName = ([craneID caseInsensitiveCompare:@"default"] == NSOrderedSame) ? @"Default" : @"Sin nombre";
            }

            if ([seenKeys containsObject:[folderUUID lowercaseString]] || [seenKeys containsObject:[craneID lowercaseString]]) {
                continue;
            }

            [seenKeys addObject:[folderUUID lowercaseString]];
            [seenKeys addObject:[craneID lowercaseString]];
            if (mcmUUID.length > 0) [seenKeys addObject:[mcmUUID lowercaseString]];
            if (![detectedName isEqualToString:@"Sin nombre"]) {
                [seenKeys addObject:[detectedName lowercaseString]];
            }

            if (isEdits) {
                NSDictionary *eMeta = @{
                    @"uuid": folderUUID,
                    @"craneID": craneID,
                    @"mcmUUID": mcmUUID ?: @"",
                    @"name": detectedName,
                    @"path": fullPath
                };
                editsByName[[detectedName lowercaseString]] = eMeta;
                [editsList addObject:eMeta];
            } else {
                NSMutableArray *targetList = isIG ? igList : rdList;
                NSMutableDictionary *prof = buildOrMergeProfile(workingState, workingByUUID, bundleID, folderUUID, craneID, mcmUUID, detectedName, fullPath);
                [targetList addObject:prof];
            }
        }

        for (NSString *bID in @[BUNDLE_ID_INSTAGRAM, BUNDLE_ID_REDDIT]) {
            BOOL isIG = [bID isEqualToString:BUNDLE_ID_INSTAGRAM];
            if (!(isIG ? igHasCrane : rdHasCrane)) continue;

            NSMutableDictionary *craneMap = isIG ? igCraneMap : rdCraneMap;
            NSMutableArray *targetList = isIG ? igList : rdList;
            NSMutableSet *seenKeys = isIG ? seenIG : seenRD;

            for (NSString *cKey in craneMap) {
                NSDictionary *cEntry = craneMap[cKey];
                NSString *cID = [cEntry isKindOfClass:[NSDictionary class]] ? (cEntry[@"id"] ?: cKey) : cKey;
                NSString *cName = [cEntry isKindOfClass:[NSDictionary class]] ? (cEntry[@"name"] ?: cID) : [cEntry description];
                if (cName.length == 0 || isUUIDLikeString(cName)) continue;
                if ([seenKeys containsObject:[cID lowercaseString]] || [seenKeys containsObject:[cName lowercaseString]]) continue;

                NSMutableDictionary *prof = buildOrMergeProfile(workingState, workingByUUID, bID, cID, cID, @"", cName, @"");
                [seenKeys addObject:[cID lowercaseString]];
                [seenKeys addObject:[cName lowercaseString]];
                [targetList addObject:prof];
            }
        }

        if (editsHasCrane) {
            for (NSString *cKey in editsCraneMap) {
                NSDictionary *cEntry = editsCraneMap[cKey];
                NSString *cID = [cEntry isKindOfClass:[NSDictionary class]] ? (cEntry[@"id"] ?: cKey) : cKey;
                NSString *cName = [cEntry isKindOfClass:[NSDictionary class]] ? (cEntry[@"name"] ?: cID) : [cEntry description];
                if (cName.length == 0 || isUUIDLikeString(cName)) continue;
                if ([seenEdits containsObject:[cID lowercaseString]] || [seenEdits containsObject:[cName lowercaseString]]) continue;

                NSDictionary *eMeta = @{
                    @"uuid": cID,
                    @"craneID": cID,
                    @"mcmUUID": @"",
                    @"name": cName,
                    @"path": @""
                };
                editsByName[[cName lowercaseString]] = eMeta;
                [editsList addObject:eMeta];
                [seenEdits addObject:[cID lowercaseString]];
                [seenEdits addObject:[cName lowercaseString]];
            }
        }

        NSComparator sortBlock = ^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
            NSString *na = a[@"containerName"] ?: @"";
            NSString *nb = b[@"containerName"] ?: @"";
            if ([na caseInsensitiveCompare:@"Default"] == NSOrderedSame) return NSOrderedAscending;
            if ([nb caseInsensitiveCompare:@"Default"] == NSOrderedSame) return NSOrderedDescending;
            return [na localizedCaseInsensitiveCompare:nb];
        };
        [igList sortUsingComparator:sortBlock];
        [rdList sortUsingComparator:sortBlock];

        for (NSDictionary *igProf in igList) {
            syncMirroredEditsPlistForIGProfile(igProf, editsByName);
        }

        NSMutableDictionary *activeMap = [workingState[@"activeInCrane"] isKindOfClass:[NSDictionary class]]
            ? [workingState[@"activeInCrane"] mutableCopy]
            : [NSMutableDictionary dictionary];
        if (igActiveID.length > 0) activeMap[BUNDLE_ID_INSTAGRAM] = igActiveID;
        if (editsActiveID.length > 0) activeMap[BUNDLE_ID_EDITS] = editsActiveID;
        if (rdActiveID.length > 0) activeMap[BUNDLE_ID_REDDIT] = rdActiveID;
        workingState[@"activeInCrane"] = activeMap;
        workingState[@"schemaVersion"] = @(CURRENT_SCHEMA_VERSION);

        NSString *igActiveName = resolveReadableNameForCraneActiveID(igActiveID, igList, igCraneMap, craneSources);
        NSString *editsActiveName = resolveReadableNameForCraneActiveID(editsActiveID, editsList, editsCraneMap, craneSources);
        BOOL desync = (editsList.count > 0 &&
                       igActiveName.length > 0 &&
                       editsActiveName.length > 0 &&
                       [igActiveName caseInsensitiveCompare:editsActiveName] != NSOrderedSame);

        writeGlobalStateSafely(workingState);

        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (!strongSelf) return;
            strongSelf.tunnelActive = tUp;
            strongSelf.tunnelInterfaceName = tIf;
            strongSelf.tunnelLocalIP = tIP;
            strongSelf.state = workingState;
            strongSelf.igContainersList = igList;
            strongSelf.redditContainersList = rdList;
            strongSelf.editsContainersByName = editsByName;
            strongSelf.editsContainerCount = editsList.count;
            strongSelf.igActiveCraneName = igActiveName ?: @"";
            strongSelf.editsActiveCraneName = editsActiveName ?: @"";
            strongSelf.craneEditsDesync = desync;
            strongSelf.isScanning = NO;
            strongSelf.tableView.tableHeaderView = [strongSelf buildHeaderBannerView];
            [strongSelf.tableView reloadData];
            if (completion) completion();
        });
    });
}

- (void)syncAllContainerLocalPlists {
    BOOL masterOn = [self.state[@"masterEnabled"] boolValue];
    BOOL igOn = [self.state[@"enableIG"] boolValue];
    BOOL rdOn = [self.state[@"enableReddit"] boolValue];
    BOOL showBadge = [self.state[@"showDebugBadge"] boolValue];

    NSMutableDictionary *byUUID = [self.state[@"containersByUUID"] isKindOfClass:[NSDictionary class]]
        ? [self.state[@"containersByUUID"] mutableCopy]
        : [NSMutableDictionary dictionary];

    NSArray *groups = @[
        @[@(igOn), @(YES), self.igContainersList ?: @[]],
        @[@(rdOn), @(NO), self.redditContainersList ?: @[]]
    ];

    for (NSArray *grp in groups) {
        BOOL appOn = [grp[0] boolValue];
        BOOL isIGGroup = [grp[1] boolValue];
        NSMutableArray *list = grp[2];
        if (![list isKindOfClass:[NSMutableArray class]]) continue;

        for (NSUInteger i = 0; i < list.count; i++) {
            NSMutableDictionary *prof = [list[i] isKindOfClass:[NSMutableDictionary class]] ? list[i] : [list[i] mutableCopy];
            if (!prof) continue;

            BOOL contOn = [prof[@"enabled"] boolValue];
            prof[@"masterEnabled"] = @(masterOn);
            prof[@"appEnabled"] = @(appOn);
            prof[@"effectiveShieldActive"] = @(masterOn && appOn && contOn);
            prof[@"showDebugBadge"] = @(showBadge);
            prof[@"schemaVersion"] = @(CURRENT_SCHEMA_VERSION);

            list[i] = prof;
            NSString *u = prof[@"containerUUID"];
            if (u.length > 0) byUUID[u] = prof;
            writeContainerLocalPlistSafely(prof);
            if (isIGGroup) {
                syncMirroredEditsPlistForIGProfile(prof, self.editsContainersByName);
            }
        }
    }

    self.state[@"containersByUUID"] = byUUID;
    self.state[@"schemaVersion"] = @(CURRENT_SCHEMA_VERSION);
    writeGlobalStateSafely(self.state);
}

- (NSMutableDictionary *)profileForUUID:(NSString *)uuid {
    if (!uuid) return nil;
    NSDictionary *byUUID = self.state[@"containersByUUID"];
    if ([byUUID isKindOfClass:[NSDictionary class]] && [byUUID[uuid] isKindOfClass:[NSDictionary class]]) {
        return [byUUID[uuid] mutableCopy];
    }
    return nil;
}

- (void)saveProfile:(NSMutableDictionary *)profile forUUID:(NSString *)uuid killBundle:(NSString *)bundleID {
    if (!profile || uuid.length == 0) return;

    NSString *bID = bundleID ?: (profile[@"bundleID"] ?: BUNDLE_ID_INSTAGRAM);
    BOOL isIG = [bID isEqualToString:BUNDLE_ID_INSTAGRAM];
    BOOL masterOn = [self.state[@"masterEnabled"] boolValue];
    BOOL appOn = isIG ? [self.state[@"enableIG"] boolValue] : [self.state[@"enableReddit"] boolValue];
    BOOL contOn = [profile[@"enabled"] boolValue];

    profile[@"containerUUID"] = uuid;
    profile[@"schemaVersion"] = @(CURRENT_SCHEMA_VERSION);
    profile[@"masterEnabled"] = @(masterOn);
    profile[@"appEnabled"] = @(appOn);
    profile[@"effectiveShieldActive"] = @(masterOn && appOn && contOn);
    profile[@"showDebugBadge"] = self.state[@"showDebugBadge"] ?: @NO;

    NSMutableArray *list = isIG ? self.igContainersList : self.redditContainersList;
    for (NSUInteger i = 0; i < list.count; i++) {
        if ([list[i][@"containerUUID"] isEqualToString:uuid]) {
            list[i] = profile;
            break;
        }
    }

    NSMutableDictionary *byUUID = [self.state[@"containersByUUID"] isKindOfClass:[NSDictionary class]]
        ? [self.state[@"containersByUUID"] mutableCopy]
        : [NSMutableDictionary dictionary];
    byUUID[uuid] = profile;
    self.state[@"containersByUUID"] = byUUID;

    writeContainerLocalPlistSafely(profile);
    if (isIG) {
        syncMirroredEditsPlistForIGProfile(profile, self.editsContainersByName);
    }
    writeGlobalStateSafely(self.state);

    if (bundleID.length > 0) {
        killBundleProcessesAsync(bundleID);
    }
}

- (void)setContainer:(NSString *)targetUUID enabled:(BOOL)enabled inBundle:(NSString *)bundleID {
    if (!targetUUID || !bundleID) return;
    BOOL exclusive = [self.state[@"exclusiveMode"] boolValue];
    NSMutableArray *list = [bundleID isEqualToString:BUNDLE_ID_INSTAGRAM] ? self.igContainersList : self.redditContainersList;

    for (NSUInteger i = 0; i < list.count; i++) {
        NSMutableDictionary *p = [list[i] isKindOfClass:[NSMutableDictionary class]] ? list[i] : [list[i] mutableCopy];
        NSString *u = p[@"containerUUID"];
        if (!u) continue;
        if ([u isEqualToString:targetUUID]) {
            p[@"enabled"] = @(enabled);
        } else if (enabled && exclusive && [p[@"enabled"] boolValue]) {
            p[@"enabled"] = @NO;
        }
        list[i] = p;
    }

    [self syncAllContainerLocalPlists];
    killBundleProcessesAsync(bundleID);
}

- (NSString *)enforceExclusiveModeNow {
    NSDictionary *activeMap = [self.state[@"activeInCrane"] isKindOfClass:[NSDictionary class]] ? self.state[@"activeInCrane"] : @{};
    NSMutableArray *kept = [NSMutableArray array];

    for (NSString *bID in @[BUNDLE_ID_INSTAGRAM, BUNDLE_ID_REDDIT]) {
        BOOL isIG = [bID isEqualToString:BUNDLE_ID_INSTAGRAM];
        NSMutableArray *list = isIG ? self.igContainersList : self.redditContainersList;
        if (list.count == 0) continue;

        NSString *preferredID = [activeMap[bID] isKindOfClass:[NSString class]] ? activeMap[bID] : nil;
        NSString *chosenUUID = nil;

        for (NSDictionary *p in list) {
            NSString *u = [p[@"containerUUID"] isKindOfClass:[NSString class]] ? p[@"containerUUID"] : @"";
            NSString *cid = [p[@"craneIdentifier"] isKindOfClass:[NSString class]] ? p[@"craneIdentifier"] : @"";
            NSString *mcm = [p[@"mcmUUID"] isKindOfClass:[NSString class]] ? p[@"mcmUUID"] : @"";
            NSString *name = [p[@"containerName"] isKindOfClass:[NSString class]] ? p[@"containerName"] : @"";
            if ([p[@"enabled"] boolValue] && preferredID.length > 0 &&
                ((u.length > 0 && [u caseInsensitiveCompare:preferredID] == NSOrderedSame) ||
                 (cid.length > 0 && [cid caseInsensitiveCompare:preferredID] == NSOrderedSame) ||
                 (mcm.length > 0 && [mcm caseInsensitiveCompare:preferredID] == NSOrderedSame) ||
                 (name.length > 0 && [name caseInsensitiveCompare:preferredID] == NSOrderedSame))) {
                chosenUUID = u;
                break;
            }
        }
        if (!chosenUUID) {
            for (NSDictionary *p in list) {
                if ([p[@"enabled"] boolValue]) {
                    chosenUUID = p[@"containerUUID"];
                    break;
                }
            }
        }

        for (NSUInteger i = 0; i < list.count; i++) {
            NSMutableDictionary *p = [list[i] isKindOfClass:[NSMutableDictionary class]] ? list[i] : [list[i] mutableCopy];
            BOOL keepOn = (chosenUUID && [p[@"containerUUID"] isEqualToString:chosenUUID]);
            p[@"enabled"] = @(keepOn);
            list[i] = p;
            if (keepOn) {
                [kept addObject:[NSString stringWithFormat:@"%@: %@", isIG ? @"Instagram" : @"Reddit", p[@"containerName"] ?: @"Default"]];
            }
        }
    }

    [self syncAllContainerLocalPlists];
    return kept.count > 0 ? [kept componentsJoinedByString:@"\n• "] : @"Ninguno";
}

- (void)presentRebootGuardReportFrom:(UIViewController *)vc {
    UIViewController *host = vc ?: self;
    NSDictionary *guard = [self rebootGuardStatusForUUID:nil];
    NSUInteger cnt = [guard[@"distinctCount"] unsignedIntegerValue];
    NSArray<NSString *> *lines = [guard[@"summaryLines"] isKindOfClass:[NSArray class]] ? guard[@"summaryLines"] : @[];

    NSMutableArray<NSString *> *suggestedLines = [NSMutableArray array];
    for (NSArray *list in @[self.igContainersList ?: @[], self.redditContainersList ?: @[]]) {
        for (NSDictionary *p in list) {
            if (![p[@"enabled"] boolValue]) continue;
            NSDictionary *adv = evaluateRebootAdvisorForProfile(self.state, p);
            if ([adv[@"status"] isEqualToString:@"SUGERIDO"]) {
                [suggestedLines addObject:[NSString stringWithFormat:@"• %@: %@", p[@"containerName"] ?: @"Cuenta", adv[@"reason"]]];
            }
        }
    }

    NSMutableString *msg = [NSMutableString stringWithFormat:
        @"Uptime físico real: %@\n"
        @"Rotados hoy: %lu/%d\n",
        formatPhysicalUptimeSummary(), (unsigned long)cnt, REBOOT_GUARD_MAX_CONTAINERS];

    if (suggestedLines.count > 0) {
        [msg appendFormat:@"\nReinicio sugerido:\n%@\n", [suggestedLines componentsJoinedByString:@"\n"]];
    } else {
        [msg appendString:@"\nNinguna cuenta requiere reinicio ahora.\n"];
    }

    if (lines.count > 0) {
        [msg appendFormat:@"\nÚltimas 24h:\n%@", [lines componentsJoinedByString:@"\n"]];
    }

    UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"Reinicios (24h)"
                                                                message:msg
                                                         preferredStyle:UIAlertControllerStyleAlert];
    if (lines.count > 0) {
        [ac addAction:[UIAlertAction actionWithTitle:@"Reiniciar contador" style:UIAlertActionStyleDestructive handler:^(UIAlertAction * _Nonnull action) {
            [self clearRebootGuardLog];
            if ([host isKindOfClass:[IGFarmDiagnosticsController class]]) {
                [((IGFarmDiagnosticsController *)host).tableView reloadData];
            }
        }]];
    }
    [ac addAction:[UIAlertAction actionWithTitle:@"Cerrar" style:UIAlertActionStyleCancel handler:nil]];
    [host presentViewController:ac animated:YES completion:nil];
}

- (void)executeSafeJunkCleanupAsync {
    if (self.isCleaning) return;
    self.isCleaning = YES;
    [self.tableView reloadData];

    NSUInteger clipItems = [UIPasteboard generalPasteboard].items.count;
    [UIPasteboard generalPasteboard].items = @[];

    NSMutableSet<NSString *> *activeUUIDs = [NSMutableSet set];
    for (NSDictionary *p in self.igContainersList) {
        if ([p[@"containerUUID"] isKindOfClass:[NSString class]]) [activeUUIDs addObject:p[@"containerUUID"]];
    }
    for (NSDictionary *p in self.redditContainersList) {
        if ([p[@"containerUUID"] isKindOfClass:[NSString class]]) [activeUUIDs addObject:p[@"containerUUID"]];
    }

    NSMutableDictionary *workingState = [[NSMutableDictionary alloc] initWithDictionary:self.state copyItems:NO];
    if ([self.state[@"containersByUUID"] isKindOfClass:[NSDictionary class]]) {
        workingState[@"containersByUUID"] = [self.state[@"containersByUUID"] mutableCopy];
    }

    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        NSDictionary *res = runSafeTweakJunkCleanup(workingState, activeUUIDs);

        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (!strongSelf) return;

            strongSelf.state = workingState;
            strongSelf.isCleaning = NO;

            NSUInteger crashes = [res[@"crashLogsRemoved"] unsignedIntegerValue];
            NSUInteger tmps = [res[@"tmpFilesRemoved"] unsignedIntegerValue];
            NSUInteger orphans = [res[@"orphansRemoved"] unsignedIntegerValue];
            NSUInteger totalFiles = [res[@"totalFilesRemoved"] unsignedIntegerValue];
            unsigned long long freed = [res[@"bytesFreed"] unsignedLongLongValue];

            if (totalFiles > 0) {
                strongSelf.lastCleanupSummary = [NSString stringWithFormat:@"%lu · %@", (unsigned long)totalFiles, formatBytesReadable(freed)];
            } else if (orphans > 0 || clipItems > 0) {
                strongSelf.lastCleanupSummary = @"Limpio";
            } else {
                strongSelf.lastCleanupSummary = @"0 residuos";
            }
            [strongSelf.tableView reloadData];

            NSString *msg = [NSString stringWithFormat:
                @"• Crash logs: %lu\n"
                @"• Temporales: %lu\n"
                @"• Perfiles viejos: %lu\n"
                @"• Portapapeles: %lu\n"
                @"• Liberado: %@\n\n"
                @"Tus apps y sesiones siguen intactas.",
                (unsigned long)crashes,
                (unsigned long)tmps,
                (unsigned long)orphans,
                (unsigned long)clipItems,
                formatBytesReadable(freed)];

            UIAlertController *done = [UIAlertController alertControllerWithTitle:@"Limpieza lista"
                                                                          message:msg
                                                                   preferredStyle:UIAlertControllerStyleAlert];
            [done addAction:[UIAlertAction actionWithTitle:@"Listo" style:UIAlertActionStyleDefault handler:nil]];
            [strongSelf presentViewController:done animated:YES completion:nil];
        });
    });
}

#pragma mark - UITableViewDataSource

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return 3;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    if (section == 0) return @"CONTROL";
    if (section == 1) return @"CUENTAS";
    return @"SISTEMA";
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if (section == 2) return @"Limpiar basura borra logs de crash y temporales sin cerrar tus apps.";
    return nil;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if (section == 0) return 2;
    if (section == 1) return 2;
    return 3;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    BOOL masterOn = [self.state[@"masterEnabled"] boolValue];

    if (indexPath.section == 0) {
        UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"RootSwitch"];
        if (!cell) {
            cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"RootSwitch"];
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
        }
        UISwitch *sw = [cell.accessoryView isKindOfClass:[UISwitch class]] ? (UISwitch *)cell.accessoryView : [[UISwitch alloc] init];
        [sw removeTarget:nil action:NULL forControlEvents:UIControlEventAllEvents];
        [sw addTarget:self action:@selector(toggleRootSwitch:) forControlEvents:UIControlEventValueChanged];
        cell.accessoryView = sw;
        cell.textLabel.font = [UIFont systemFontOfSize:16.0 weight:UIFontWeightRegular];
        cell.textLabel.numberOfLines = 1;

        if (indexPath.row == 0) {
            cell.imageView.image = settingsBadgeIcon(@"ghost.custom", masterOn ? [UIColor colorWithRed:0.10 green:0.15 blue:0.34 alpha:1.0] : [UIColor systemGrayColor]);
            cell.textLabel.text = @"Protección general";
            sw.on = masterOn;
            sw.tag = 10;
        } else {
            BOOL excl = [self.state[@"exclusiveMode"] boolValue];
            cell.imageView.image = settingsBadgeIcon(@"lock.fill", excl ? [UIColor systemIndigoColor] : [UIColor systemGrayColor]);
            cell.textLabel.text = @"Una cuenta a la vez";
            sw.on = excl;
            sw.tag = 11;
        }
        return cell;
    }

    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"RootValue1"];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:@"RootValue1"];
    }
    cell.accessoryView = nil;
    cell.selectionStyle = UITableViewCellSelectionStyleDefault;
    cell.textLabel.font = [UIFont systemFontOfSize:16.0 weight:UIFontWeightRegular];
    cell.textLabel.textColor = [UIColor labelColor];
    cell.textLabel.numberOfLines = 1;
    cell.detailTextLabel.font = [UIFont systemFontOfSize:14.5 weight:UIFontWeightRegular];
    cell.detailTextLabel.numberOfLines = 1;

    if (indexPath.section == 1) {
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        BOOL isIG = (indexPath.row == 0);
        BOOL appOn = [self.state[isIG ? @"enableIG" : @"enableReddit"] boolValue];
        NSArray *list = isIG ? self.igContainersList : self.redditContainersList;

        cell.imageView.image = settingsBadgeIcon(isIG ? @"camera.fill" : @"bubble.left.and.bubble.right.fill",
                                                 isIG ? [UIColor systemPinkColor] : [UIColor systemOrangeColor]);
        cell.textLabel.text = isIG ? @"Instagram y Edits" : @"Reddit";

        NSUInteger onCount = 0;
        for (NSDictionary *p in list) {
            if ([p[@"enabled"] boolValue]) onCount++;
        }

        if (isIG && self.craneEditsDesync) {
            cell.detailTextLabel.textColor = [UIColor systemRedColor];
            cell.detailTextLabel.text = @"Revisar Crane";
        } else if (list.count == 0) {
            cell.detailTextLabel.textColor = [UIColor secondaryLabelColor];
            cell.detailTextLabel.text = @"Sin cuentas";
        } else if (!masterOn || !appOn || onCount == 0) {
            cell.detailTextLabel.textColor = [UIColor secondaryLabelColor];
            cell.detailTextLabel.text = [NSString stringWithFormat:@"En pausa (%lu)", (unsigned long)list.count];
        } else {
            cell.detailTextLabel.textColor = [UIColor systemGreenColor];
            cell.detailTextLabel.text = [NSString stringWithFormat:@"%lu de %lu", (unsigned long)onCount, (unsigned long)list.count];
        }
        return cell;
    }

    if (indexPath.row == 0) {
        cell.accessoryType = UITableViewCellAccessoryNone;
        cell.imageView.image = settingsBadgeIcon(@"network", self.tunnelActive ? [UIColor systemGreenColor] : [UIColor systemOrangeColor]);
        cell.textLabel.text = @"Túnel Proxy";
        cell.detailTextLabel.textColor = self.tunnelActive ? [UIColor systemGreenColor] : [UIColor systemOrangeColor];
        cell.detailTextLabel.text = self.tunnelActive
            ? [NSString stringWithFormat:@"%@ · OK", self.tunnelInterfaceName]
            : @"Inactivo";
    } else if (indexPath.row == 1) {
        NSArray<NSString *> *conflicts = scanAllContainerIPCollisions(self.state);
        NSDictionary *guard = [self rebootGuardStatusForUUID:nil];
        BOOL rebootLimit = ([guard[@"distinctCount"] unsignedIntegerValue] >= REBOOT_GUARD_MAX_CONTAINERS);
        NSUInteger rebootSuggested = [self containersNeedingRebootCount];
        BOOL hasAlert = (self.craneEditsDesync || conflicts.count > 0);

        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        cell.imageView.image = settingsBadgeIcon(hasAlert ? @"exclamationmark.triangle.fill" : @"stethoscope",
                                                 hasAlert ? [UIColor systemRedColor] : ((rebootLimit || rebootSuggested > 0) ? [UIColor systemOrangeColor] : [UIColor systemBlueColor]));
        cell.textLabel.text = @"Diagnóstico";
        if (hasAlert) {
            cell.detailTextLabel.textColor = [UIColor systemRedColor];
            cell.detailTextLabel.text = @"Revisar";
        } else if (rebootSuggested > 0) {
            cell.detailTextLabel.textColor = [UIColor systemOrangeColor];
            cell.detailTextLabel.text = [NSString stringWithFormat:@"Reinicio (%lu)", (unsigned long)rebootSuggested];
        } else if (rebootLimit) {
            cell.detailTextLabel.textColor = [UIColor systemOrangeColor];
            cell.detailTextLabel.text = @"Límite 24h";
        } else {
            cell.detailTextLabel.textColor = [UIColor systemGreenColor];
            cell.detailTextLabel.text = @"Todo OK";
        }
    } else {
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        cell.imageView.image = settingsBadgeIcon(@"sparkles", [UIColor systemTealColor]);
        cell.textLabel.text = @"Limpiar basura";
        cell.detailTextLabel.textColor = [UIColor secondaryLabelColor];
        cell.detailTextLabel.text = self.isCleaning
            ? @"Limpiando..."
            : (self.lastCleanupSummary ?: @"Ejecutar");
    }
    return cell;
}

- (void)toggleRootSwitch:(UISwitch *)sender {
    triggerHaptic();
    BOOL isOn = sender.isOn;

    if (sender.tag == 10) {
        self.state[@"masterEnabled"] = @(isOn);
        [self syncAllContainerLocalPlists];
        killAllManagedAppsAsync(nil);
        self.tableView.tableHeaderView = [self buildHeaderBannerView];
        [self.tableView reloadData];
    } else if (sender.tag == 11) {
        self.state[@"exclusiveMode"] = @(isOn);
        if (isOn) {
            NSString *kept = [self enforceExclusiveModeNow];
            killAllManagedAppsAsync(nil);
            self.tableView.tableHeaderView = [self buildHeaderBannerView];
            [self.tableView reloadData];

            UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"Una cuenta a la vez"
                                                                        message:[NSString stringWithFormat:@"Activa ahora:\n• %@", kept]
                                                                 preferredStyle:UIAlertControllerStyleAlert];
            [ac addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
            [self presentViewController:ac animated:YES completion:nil];
        } else {
            [self syncAllContainerLocalPlists];
            [self.tableView reloadData];
        }
    }
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    triggerHaptic();

    if (indexPath.section == 1) {
        IGFarmAppContainersController *appVC = [[IGFarmAppContainersController alloc] init];
        appVC.parentRoot = self;
        if (indexPath.row == 0) {
            appVC.bundleID = BUNDLE_ID_INSTAGRAM;
            appVC.appTitle = @"Instagram y Edits";
            appVC.appStateKey = @"enableIG";
            appVC.containers = self.igContainersList;
        } else {
            appVC.bundleID = BUNDLE_ID_REDDIT;
            appVC.appTitle = @"Reddit";
            appVC.appStateKey = @"enableReddit";
            appVC.containers = self.redditContainersList;
        }
        [self.navigationController pushViewController:appVC animated:YES];
        return;
    }

    if (indexPath.section == 2) {
        if (indexPath.row == 0) {
            [self refreshAllAsyncWithCompletion:nil];
        } else if (indexPath.row == 1) {
            IGFarmDiagnosticsController *diagVC = [[IGFarmDiagnosticsController alloc] init];
            diagVC.parentRoot = self;
            [self.navigationController pushViewController:diagVC animated:YES];
        } else if (indexPath.row == 2) {
            UIAlertController *confirm = [UIAlertController alertControllerWithTitle:@"Limpiar basura"
                                                                             message:@"Borra crash logs, temporales de usuario, perfiles viejos y vacía el portapapeles.\n\nNo cierra apps ni borra sesiones."
                                                                      preferredStyle:UIAlertControllerStyleAlert];
            [confirm addAction:[UIAlertAction actionWithTitle:@"Cancelar" style:UIAlertActionStyleCancel handler:nil]];
            [confirm addAction:[UIAlertAction actionWithTitle:@"Limpiar" style:UIAlertActionStyleDefault handler:^(UIAlertAction * _Nonnull action) {
                [self executeSafeJunkCleanupAsync];
            }]];
            [self presentViewController:confirm animated:YES completion:nil];
        }
    }
}

@end

// ============================================================================
// 2. LISTA UNIFICADA DE CUENTAS (INSTAGRAM + EDITS / REDDIT)
// ============================================================================
@implementation IGFarmAppContainersController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = self.appTitle;

    self.tableView = [[UITableView alloc] initWithFrame:self.view.bounds style:UITableViewStyleInsetGrouped];
    self.tableView.delegate = self;
    self.tableView.dataSource = self;
    self.tableView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;

    UIRefreshControl *rc = [[UIRefreshControl alloc] init];
    [rc addTarget:self action:@selector(handleRefresh:) forControlEvents:UIControlEventValueChanged];
    self.tableView.refreshControl = rc;

    [self.view addSubview:self.tableView];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self reloadContainersReference];
    [self.tableView reloadData];
}

- (void)reloadContainersReference {
    self.containers = [self.bundleID isEqualToString:BUNDLE_ID_INSTAGRAM]
        ? self.parentRoot.igContainersList
        : self.parentRoot.redditContainersList;
}

- (void)handleRefresh:(UIRefreshControl *)rc {
    triggerHaptic();
    __weak typeof(self) weakSelf = self;
    [self.parentRoot refreshAllAsyncWithCompletion:^{
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) return;
        [strongSelf reloadContainersReference];
        [strongSelf.tableView reloadData];
        [rc endRefreshing];
    }];
}

- (BOOL)isIGView {
    return [self.bundleID isEqualToString:BUNDLE_ID_INSTAGRAM];
}

- (BOOL)shouldShowCraneStatusRow {
    if (![self isIGView]) return NO;
    return (self.parentRoot.editsContainerCount > 0 || self.parentRoot.igActiveCraneName.length > 0);
}

- (NSArray<NSString *> *)currentUnpairedEdits {
    if (![self isIGView]) return @[];
    return [self.parentRoot unpairedEditsNames];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return ([self currentUnpairedEdits].count > 0) ? 3 : 2;
}

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (indexPath.section == 1 && self.containers.count > 0) return 56.0;
    return 46.0;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    if (section == 0) return @"ESTADO";
    if (section == 1) return [NSString stringWithFormat:@"CUENTAS (%lu)", (unsigned long)self.containers.count];
    return @"EDITS SIN EMPAREJAR";
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if (section == 1) {
        return [self isIGView]
            ? @"Edits clona el perfil de Instagram al tener el mismo nombre en Crane."
            : @"Toca una cuenta para auditar su proxy y ajustar su región.";
    }
    if (section == 2) {
        return @"Renombra estos contenedores en Crane igual que en Instagram para vincularlos.";
    }
    return nil;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if (section == 0) return [self shouldShowCraneStatusRow] ? 2 : 1;
    if (section == 1) return MAX(1, self.containers.count);
    return [self currentUnpairedEdits].count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    BOOL masterOn = [self.parentRoot.state[@"masterEnabled"] boolValue];
    BOOL appOn = [self.parentRoot.state[self.appStateKey] boolValue];
    BOOL isIG = [self isIGView];

    if (indexPath.section == 0) {
        if (indexPath.row == 0) {
            UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"AppMasterCell"];
            if (!cell) {
                cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"AppMasterCell"];
                cell.selectionStyle = UITableViewCellSelectionStyleNone;
            }
            cell.imageView.image = settingsBadgeIcon(@"power", (masterOn && appOn) ? [UIColor systemGreenColor] : [UIColor systemGrayColor]);
            cell.textLabel.font = [UIFont systemFontOfSize:16.0 weight:UIFontWeightRegular];
            cell.textLabel.numberOfLines = 1;
            cell.textLabel.text = isIG ? @"Proteger Instagram y Edits" : @"Proteger Reddit";

            UISwitch *sw = [cell.accessoryView isKindOfClass:[UISwitch class]] ? (UISwitch *)cell.accessoryView : [[UISwitch alloc] init];
            [sw removeTarget:nil action:NULL forControlEvents:UIControlEventAllEvents];
            sw.on = appOn;
            sw.enabled = masterOn;
            [sw addTarget:self action:@selector(toggleAppMaster:) forControlEvents:UIControlEventValueChanged];
            cell.accessoryView = sw;
            return cell;
        }

        UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"CraneSyncCell"];
        if (!cell) {
            cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:@"CraneSyncCell"];
        }
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        cell.textLabel.font = [UIFont systemFontOfSize:15.5 weight:UIFontWeightRegular];
        cell.textLabel.numberOfLines = 1;
        cell.detailTextLabel.font = [UIFont systemFontOfSize:14.0 weight:UIFontWeightMedium];
        cell.detailTextLabel.numberOfLines = 1;

        if (self.parentRoot.craneEditsDesync) {
            cell.imageView.image = settingsBadgeIcon(@"exclamationmark.triangle.fill", [UIColor systemRedColor]);
            cell.textLabel.text = @"Crane (IG y Edits)";
            cell.detailTextLabel.textColor = [UIColor systemRedColor];
            cell.detailTextLabel.text = @"Cruzados";
        } else if (self.parentRoot.editsContainerCount > 0) {
            NSString *aligned = self.parentRoot.igActiveCraneName.length > 0
                ? self.parentRoot.igActiveCraneName
                : (self.parentRoot.editsActiveCraneName.length > 0 ? self.parentRoot.editsActiveCraneName : @"Listo");
            cell.imageView.image = settingsBadgeIcon(@"link", [UIColor systemGreenColor]);
            cell.textLabel.text = @"Activo en Crane";
            cell.detailTextLabel.textColor = [UIColor systemGreenColor];
            cell.detailTextLabel.text = aligned;
        } else {
            cell.imageView.image = settingsBadgeIcon(@"checkmark.circle.fill", [UIColor systemBlueColor]);
            cell.textLabel.text = @"Activo en Crane";
            cell.detailTextLabel.textColor = [UIColor secondaryLabelColor];
            cell.detailTextLabel.text = self.parentRoot.igActiveCraneName;
        }
        return cell;
    }

    if (indexPath.section == 2) {
        UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"UnpairedEditsCell"];
        if (!cell) {
            cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:@"UnpairedEditsCell"];
        }
        NSArray<NSString *> *unpaired = [self currentUnpairedEdits];
        NSString *name = (indexPath.row < (NSInteger)unpaired.count) ? unpaired[indexPath.row] : @"Edits";
        cell.imageView.image = settingsBadgeIcon(@"exclamationmark.circle.fill", [UIColor systemOrangeColor]);
        cell.textLabel.font = [UIFont systemFontOfSize:15.5 weight:UIFontWeightRegular];
        cell.textLabel.text = name;
        cell.detailTextLabel.font = [UIFont systemFontOfSize:14.0 weight:UIFontWeightRegular];
        cell.detailTextLabel.textColor = [UIColor systemOrangeColor];
        cell.detailTextLabel.text = @"Sin par en IG";
        return cell;
    }

    if (self.containers.count == 0) {
        UITableViewCell *empty = [tableView dequeueReusableCellWithIdentifier:@"EmptyCell"];
        if (!empty) {
            empty = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"EmptyCell"];
            empty.selectionStyle = UITableViewCellSelectionStyleNone;
        }
        empty.textLabel.textColor = [UIColor secondaryLabelColor];
        empty.textLabel.text = @"Sin contenedores (desliza para actualizar)";
        return empty;
    }

    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"ContainerRowCell"];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"ContainerRowCell"];
    }
    cell.textLabel.numberOfLines = 1;
    cell.textLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    cell.detailTextLabel.numberOfLines = 1;
    cell.detailTextLabel.lineBreakMode = NSLineBreakByTruncatingTail;

    NSDictionary *prof = self.containers[indexPath.row];
    NSString *uuid = prof[@"containerUUID"] ?: @"Default";
    NSString *craneID = prof[@"craneIdentifier"] ?: uuid;
    NSString *mcmUUID = prof[@"mcmUUID"] ?: @"";
    NSString *cName = prof[@"containerName"] ?: @"Default";
    BOOL contOn = [prof[@"enabled"] boolValue];
    BOOL effectiveOn = (masterOn && appOn && contOn);

    NSDictionary *activeMap = self.parentRoot.state[@"activeInCrane"];
    NSString *activeID = [activeMap[self.bundleID] isKindOfClass:[NSString class]] ? activeMap[self.bundleID] : @"";
    BOOL isCurrentInCrane = (activeID.length > 0 &&
                             ([activeID caseInsensitiveCompare:uuid] == NSOrderedSame ||
                              [activeID caseInsensitiveCompare:craneID] == NSOrderedSame ||
                              (mcmUUID.length > 0 && [activeID caseInsensitiveCompare:mcmUUID] == NSOrderedSame) ||
                              [activeID caseInsensitiveCompare:cName] == NSOrderedSame));
    BOOL hasEditsMirror = isIG && [self.parentRoot hasMirroredEditsForContainerName:cName];

    cell.imageView.image = settingsBadgeIcon(isCurrentInCrane ? @"checkmark.circle.fill" : @"shippingbox.fill",
                                             effectiveOn ? [UIColor systemBlueColor] : [UIColor systemGrayColor]);
    cell.textLabel.font = [UIFont systemFontOfSize:15.5 weight:UIFontWeightSemibold];
    cell.textLabel.text = cName;

    NSString *cityTZ = shortTimezoneCityName(prof[@"timeZone"]);
    NSString *auditSt = prof[@"lastAuditStatus"] ?: @"PENDIENTE";
    NSString *appScope = isIG ? (hasEditsMirror ? @"IG + Edits" : @"Solo IG") : @"Reddit";

    if (effectiveOn) {
        NSDictionary *adv = evaluateRebootAdvisorForProfile(self.parentRoot.state, prof);
        BOOL rebootSug = [adv[@"status"] isEqualToString:@"SUGERIDO"];

        if ([auditSt isEqualToString:@"RIESGO"]) {
            cell.detailTextLabel.textColor = [UIColor systemRedColor];
        } else if (isAuditWarningStatus(auditSt) || rebootSug) {
            cell.detailTextLabel.textColor = [UIColor systemOrangeColor];
        } else if ([auditSt isEqualToString:@"LIMPIA"]) {
            cell.detailTextLabel.textColor = [UIColor systemGreenColor];
        } else {
            cell.detailTextLabel.textColor = [UIColor secondaryLabelColor];
        }
        NSString *auditLabel = rebootSug
            ? @"Reinicio sug."
            : ([auditSt isEqualToString:@"PENDIENTE"] ? @"Sin auditar" : [auditSt capitalizedString]);
        cell.detailTextLabel.text = [NSString stringWithFormat:@"%@ · %@ · %@", appScope, cityTZ, auditLabel];
    } else {
        cell.detailTextLabel.textColor = [UIColor secondaryLabelColor];
        cell.detailTextLabel.text = [NSString stringWithFormat:@"%@ · En pausa", appScope];
    }

    UISwitch *sw = [cell.accessoryView isKindOfClass:[UISwitch class]] ? (UISwitch *)cell.accessoryView : [[UISwitch alloc] init];
    [sw removeTarget:nil action:NULL forControlEvents:UIControlEventAllEvents];
    sw.on = contOn;
    sw.enabled = (masterOn && appOn);
    sw.tag = indexPath.row;
    [sw addTarget:self action:@selector(toggleContainerSwitch:) forControlEvents:UIControlEventValueChanged];
    cell.accessoryView = sw;
    return cell;
}

- (void)toggleAppMaster:(UISwitch *)sender {
    triggerHaptic();
    self.parentRoot.state[self.appStateKey] = @(sender.isOn);
    [self.parentRoot syncAllContainerLocalPlists];
    killBundleProcessesAsync(self.bundleID);
    [self.tableView reloadData];
}

- (void)toggleContainerSwitch:(UISwitch *)sender {
    triggerHaptic();
    if (sender.tag < 0 || sender.tag >= (NSInteger)self.containers.count) return;
    NSDictionary *target = self.containers[sender.tag];
    NSString *targetUUID = target[@"containerUUID"];
    [self.parentRoot setContainer:targetUUID enabled:sender.isOn inBundle:self.bundleID];
    [self reloadContainersReference];
    [self.tableView reloadData];
}

- (void)presentCraneAlignmentInfo {
    NSString *title = self.parentRoot.craneEditsDesync ? @"Contenedores cruzados" : @"Crane sincronizado";
    NSString *msg = nil;

    if (self.parentRoot.craneEditsDesync) {
        msg = [NSString stringWithFormat:
            @"Instagram está en: %@\nEdits está en: %@\n\nSelecciona el mismo nombre en ambas apps dentro de Crane antes de abrir Edits.",
            self.parentRoot.igActiveCraneName,
            self.parentRoot.editsActiveCraneName];
    } else if (self.parentRoot.editsContainerCount > 0) {
        NSUInteger paired = [self.parentRoot mirroredEditsPairedCount];
        NSString *active = self.parentRoot.igActiveCraneName.length > 0 ? self.parentRoot.igActiveCraneName : @"Listo";
        msg = [NSString stringWithFormat:
            @"Activo ahora: %@\nCuentas con Edits vinculado: %lu\n\nNo necesitas igualar IDs internos: solo usa el mismo nombre en Instagram y Edits dentro de Crane.",
            active, (unsigned long)paired];
    } else {
        msg = [NSString stringWithFormat:@"Contenedor activo en Crane: %@", self.parentRoot.igActiveCraneName];
    }

    UIAlertController *ac = [UIAlertController alertControllerWithTitle:title message:msg preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:ac animated:YES completion:nil];
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    triggerHaptic();

    if (indexPath.section == 0 && indexPath.row == 1) {
        [self presentCraneAlignmentInfo];
        return;
    }

    if (indexPath.section == 2) {
        NSArray<NSString *> *unpaired = [self currentUnpairedEdits];
        NSString *name = (indexPath.row < (NSInteger)unpaired.count) ? unpaired[indexPath.row] : @"Edits";
        NSString *msg = [NSString stringWithFormat:@"\"%@\" no coincide con ningún nombre en Instagram.\n\nRenómbralo en Crane igual que su cuenta de Instagram y desliza hacia abajo aquí para emparejarlo.", name];
        UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"Edits sin par" message:msg preferredStyle:UIAlertControllerStyleAlert];
        [ac addAction:[UIAlertAction actionWithTitle:@"Entendido" style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:ac animated:YES completion:nil];
        return;
    }

    if (indexPath.section != 1 || indexPath.row >= (NSInteger)self.containers.count) return;

    NSDictionary *prof = self.containers[indexPath.row];
    IGFarmContainerDetailController *detailVC = [[IGFarmContainerDetailController alloc] init];
    detailVC.bundleID = self.bundleID;
    detailVC.containerUUID = prof[@"containerUUID"];
    detailVC.profile = [prof mutableCopy];
    detailVC.parentRoot = self.parentRoot;
    [self.navigationController pushViewController:detailVC animated:YES];
}

@end

// ============================================================================
// 3. DETALLE DE CUENTA (VISOR DE DATOS INYECTADOS + ASESOR DE REINICIO)
// ============================================================================
@implementation IGFarmContainerDetailController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.tableView = [[UITableView alloc] initWithFrame:self.view.bounds style:UITableViewStyleInsetGrouped];
    self.tableView.delegate = self;
    self.tableView.dataSource = self;
    self.tableView.rowHeight = 46.0;
    self.tableView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [self.view addSubview:self.tableView];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    NSMutableDictionary *fresh = [self.parentRoot profileForUUID:self.containerUUID];
    if (fresh) self.profile = fresh;
    self.title = self.profile[@"containerName"] ?: @"Cuenta";
    [self.tableView reloadData];
}

- (BOOL)isModOn:(NSString *)key {
    if (![self.profile[@"enabled"] boolValue]) return NO;
    return (self.profile[key] == nil) ? YES : [self.profile[key] boolValue];
}

- (void)saveAndRestartApp {
    [self.parentRoot saveProfile:self.profile forUUID:self.containerUUID killBundle:self.bundleID];
    [self.tableView reloadData];
}

- (void)executeSimulatedRebootNow {
    self.profile[@"bootSessionUUID"] = [[NSUUID UUID] UUIDString];
    assignSpoofedBootTimeToProfile(self.profile, YES);
    self.profile[@"lastSimulatedRebootTs"] = @((long long)time(NULL));
    [self.profile removeObjectForKey:@"needsRebootReason"];
    [self.parentRoot recordSimulatedRebootForProfile:self.profile];
    [self saveAndRestartApp];

    NSDictionary *updatedGuard = [self.parentRoot rebootGuardStatusForUUID:self.containerUUID];
    NSUInteger cnt = [updatedGuard[@"distinctCount"] unsignedIntegerValue];
    NSString *msg = [NSString stringWithFormat:
        @"Encendido simulado: %@\n"
        @"Piso físico real: %@\n"
        @"Rotados hoy: %lu/%d",
        formatBootUptimeSummary(self.profile),
        formatPhysicalUptimeSummary(),
        (unsigned long)cnt,
        REBOOT_GUARD_MAX_CONTAINERS];
    UIAlertController *done = [UIAlertController alertControllerWithTitle:@"Reinicio simulado"
                                                                  message:msg
                                                           preferredStyle:UIAlertControllerStyleAlert];
    [done addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:done animated:YES completion:nil];
}

- (void)requestSimulatedRebootWithGuard {
    NSDictionary *adv = evaluateRebootAdvisorForProfile(self.parentRoot.state, self.profile);
    NSString *status = adv[@"status"] ?: @"OK";
    NSString *reason = adv[@"reason"] ?: @"";

    if ([status isEqualToString:@"ESPERAR"]) {
        NSDictionary *guard = [self.parentRoot rebootGuardStatusForUUID:self.containerUUID];
        NSUInteger distinctCount = [guard[@"distinctCount"] unsignedIntegerValue];
        NSArray<NSString *> *summaryLines = [guard[@"summaryLines"] isKindOfClass:[NSArray class]] ? guard[@"summaryLines"] : @[];
        NSString *listStr = summaryLines.count > 0 ? [summaryLines componentsJoinedByString:@"\n"] : @"• (Sin detalle)";
        NSString *msg = [NSString stringWithFormat:
            @"Ya rotaste %lu cuentas hoy:\n\n%@\n\nConviene esperar para evitar patrones repetitivos.",
            (unsigned long)distinctCount, listStr];

        UIAlertController *warn = [UIAlertController alertControllerWithTitle:@"Límite hoy (3/24h)"
                                                                      message:msg
                                                               preferredStyle:UIAlertControllerStyleAlert];
        [warn addAction:[UIAlertAction actionWithTitle:@"Cancelar" style:UIAlertActionStyleCancel handler:nil]];
        [warn addAction:[UIAlertAction actionWithTitle:@"Rotar igual" style:UIAlertActionStyleDestructive handler:^(UIAlertAction * _Nonnull action) {
            [self executeSimulatedRebootNow];
        }]];
        [self presentViewController:warn animated:YES completion:nil];
        return;
    }

    if ([status isEqualToString:@"RECIENTE"]) {
        UIAlertController *recent = [UIAlertController alertControllerWithTitle:@"Rotación reciente"
                                                                        message:reason
                                                                 preferredStyle:UIAlertControllerStyleAlert];
        [recent addAction:[UIAlertAction actionWithTitle:@"Cancelar" style:UIAlertActionStyleCancel handler:nil]];
        [recent addAction:[UIAlertAction actionWithTitle:@"Rotar igual" style:UIAlertActionStyleDestructive handler:^(UIAlertAction * _Nonnull action) {
            [self executeSimulatedRebootNow];
        }]];
        [self presentViewController:recent animated:YES completion:nil];
        return;
    }

    if ([status isEqualToString:@"SUGERIDO"]) {
        NSString *msg = [NSString stringWithFormat:@"%@\n\nSe generará un nuevo BootUUID respetando el piso físico (%@).", reason, formatPhysicalUptimeSummary()];
        UIAlertController *sug = [UIAlertController alertControllerWithTitle:@"Reinicio sugerido"
                                                                     message:msg
                                                              preferredStyle:UIAlertControllerStyleAlert];
        [sug addAction:[UIAlertAction actionWithTitle:@"Cancelar" style:UIAlertActionStyleCancel handler:nil]];
        [sug addAction:[UIAlertAction actionWithTitle:@"Rotar ahora" style:UIAlertActionStyleDefault handler:^(UIAlertAction * _Nonnull action) {
            [self executeSimulatedRebootNow];
        }]];
        [self presentViewController:sug animated:YES completion:nil];
        return;
    }

    NSString *okMsg = [NSString stringWithFormat:
        @"%@\n\n• Encendido simulado: %@\n• Piso físico real: %@\n\n¿Rotar arranque de todos modos?",
        reason, formatBootUptimeSummary(self.profile), formatPhysicalUptimeSummary()];
    UIAlertController *okAlert = [UIAlertController alertControllerWithTitle:@"No requiere reinicio"
                                                                     message:okMsg
                                                              preferredStyle:UIAlertControllerStyleAlert];
    [okAlert addAction:[UIAlertAction actionWithTitle:@"Cancelar" style:UIAlertActionStyleCancel handler:nil]];
    [okAlert addAction:[UIAlertAction actionWithTitle:@"Rotar igual" style:UIAlertActionStyleDestructive handler:^(UIAlertAction * _Nonnull action) {
        [self executeSimulatedRebootNow];
    }]];
    [self presentViewController:okAlert animated:YES completion:nil];
}

- (void)presentInjectedModuleDetailsAtIndex:(NSInteger)row {
    NSString *title = nil;
    NSString *msg = nil;
    NSString *copyText = nil;

    if (row == 0) {
        BOOL on = [self isModOn:@"spoofIDs"];
        title = @"Arranque y equipo";
        if (on) {
            NSString *bootUUID = self.profile[@"bootSessionUUID"] ?: @"-";
            NSString *simUp = formatBootUptimeSummary(self.profile);
            NSString *realUp = formatPhysicalUptimeSummary();
            msg = [NSString stringWithFormat:
                @"Estado: ACTIVO\n\n"
                @"• BootUUID:\n%@\n"
                @"• Encendido simulado: %@\n"
                @"• Piso físico real: %@\n"
                @"• Hostname: iPhone / iPhone.local\n"
                @"• IDFV: Nativo por Crane",
                bootUUID, simUp, realUp];
            copyText = [NSString stringWithFormat:@"BootUUID: %@\nSimulado: %@\nFísico: %@", bootUUID, simUp, realUp];
        } else {
            msg = [NSString stringWithFormat:@"Estado: EN PAUSA\n\nLa app recibe el uptime físico real (%@) y el hostname nativo del iPhone.", formatPhysicalUptimeSummary()];
        }
    } else if (row == 1) {
        BOOL on = [self isModOn:@"spoofLocation"];
        title = @"Hora e idioma";
        if (on) {
            NSString *tz = self.profile[@"timeZone"] ?: @"America/New_York";
            NSString *loc = self.profile[@"localeID"] ?: @"en_US";
            NSString *lang = [loc stringByReplacingOccurrencesOfString:@"_" withString:@"-"];
            NSString *city = self.profile[@"cityCountry"] ?: @"No anclado";
            NSString *isp = [self.profile[@"ispName"] length] > 0 ? self.profile[@"ispName"] : @"-";
            NSString *cType = [self.profile[@"connType"] length] > 0 ? self.profile[@"connType"] : @"ISP";
            msg = [NSString stringWithFormat:
                @"Estado: ACTIVO (C + CF + ObjC + Defaults)\n\n"
                @"• Zona IANA: %@\n"
                @"• Locale: %@\n"
                @"• Idioma: %@\n"
                @"• Anclaje: %@\n"
                @"• Red: %@ (%@)",
                tz, loc, lang, city, isp, cType];
            copyText = [NSString stringWithFormat:@"TZ: %@\nLocale: %@\nUbicación: %@", tz, loc, city];
        } else {
            msg = [NSString stringWithFormat:@"Estado: EN PAUSA\n\nLa app usa la zona horaria real del iPhone (%@).", [[NSTimeZone localTimeZone] name]];
        }
    } else if (row == 2) {
        BOOL on = [self isModOn:@"spoofHardware"];
        title = @"Batería y sensores";
        if (on) {
            int bat = (int)([self.profile[@"batteryLevel"] floatValue] * 100.0f);
            int vol = (int)([self.profile[@"audioVolume"] floatValue] * 100.0f);
            int bri = (int)([self.profile[@"brightness"] floatValue] * 100.0f);
            NSInteger pb = [self.profile[@"pasteboardCount"] integerValue];
            msg = [NSString stringWithFormat:
                @"Estado: ACTIVO (con variación horaria)\n\n"
                @"• Batería base: %d%% (Unplugged)\n"
                @"• Volumen base: %d%%\n"
                @"• Brillo base: %d%%\n"
                @"• Pasteboard base: %ld (+delta real)",
                bat, vol, bri, (long)pb];
            copyText = [NSString stringWithFormat:@"Batería: %d%% · Vol: %d%% · Brillo: %d%% · Pasteboard: %ld", bat, vol, bri, (long)pb];
        } else {
            msg = @"Estado: EN PAUSA\n\nLa app lee la batería, volumen, brillo y portapapeles reales del teléfono.";
        }
    } else {
        BOOL on = [self isModOn:@"spoofSecurity"];
        title = @"Entorno limpio";
        if (on) {
            msg =
                @"Estado: ACTIVO\n\n"
                @"• Filtra DYLD_INSERT_LIBRARIES\n"
                @"• Filtra _MSSafeMode y _SafeMode\n"
                @"• Filtra variables CRANE_* en NSProcessInfo\n"
                @"• Oculta .igshield_container.plist de NSFileManager";
        } else {
            msg = @"Estado: EN PAUSA\n\nNo se ocultan variables de entorno ni el archivo local del perfil.";
        }
    }

    UIAlertController *ac = [UIAlertController alertControllerWithTitle:title message:msg preferredStyle:UIAlertControllerStyleAlert];
    if (copyText.length > 0) {
        [ac addAction:[UIAlertAction actionWithTitle:@"Copiar" style:UIAlertActionStyleDefault handler:^(UIAlertAction * _Nonnull action) {
            [UIPasteboard generalPasteboard].string = copyText;
        }]];
    }
    [ac addAction:[UIAlertAction actionWithTitle:@"Cerrar" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:ac animated:YES completion:nil];
}

#pragma mark - UITableViewDataSource

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return 4;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    switch (section) {
        case 0: return @"ESTADO";
        case 1: return @"RED Y REGIÓN";
        case 2: return @"PROTECCIONES";
        case 3: return @"MANTENIMIENTO";
        default: return nil;
    }
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if (section == 2) return @"Toca el nombre de cualquier protección para ver los datos inyectados.";
    return nil;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    BOOL isIG = [self.bundleID isEqualToString:BUNDLE_ID_INSTAGRAM];
    switch (section) {
        case 0: return isIG ? 2 : 1;
        case 1: return 3;
        case 2: return 4;
        case 3: return 2;
        default: return 0;
    }
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    BOOL contOn = [self.profile[@"enabled"] boolValue];
    BOOL isIG = [self.bundleID isEqualToString:BUNDLE_ID_INSTAGRAM];

    if ((indexPath.section == 0 && indexPath.row == 0) || indexPath.section == 2) {
        UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"DetailSwitch"];
        if (!cell) {
            cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"DetailSwitch"];
        }
        cell.selectionStyle = (indexPath.section == 2) ? UITableViewCellSelectionStyleDefault : UITableViewCellSelectionStyleNone;
        cell.textLabel.font = [UIFont systemFontOfSize:16.0 weight:UIFontWeightRegular];
        cell.textLabel.numberOfLines = 1;

        UISwitch *sw = [cell.accessoryView isKindOfClass:[UISwitch class]] ? (UISwitch *)cell.accessoryView : [[UISwitch alloc] init];
        [sw removeTarget:nil action:NULL forControlEvents:UIControlEventAllEvents];
        [sw addTarget:self action:@selector(toggleDetailSwitch:) forControlEvents:UIControlEventValueChanged];
        cell.accessoryView = sw;

        if (indexPath.section == 0) {
            cell.imageView.image = settingsBadgeIcon(@"ghost.custom", contOn ? [UIColor colorWithRed:0.10 green:0.15 blue:0.34 alpha:1.0] : [UIColor systemGrayColor]);
            cell.textLabel.text = @"Proteger cuenta";
            sw.on = contOn;
            sw.enabled = YES;
            sw.tag = 100;
        } else {
            NSArray *icons = @[@"cpu", @"globe", @"battery.100", @"eye.slash.fill"];
            NSArray *colors = @[[UIColor systemPurpleColor], [UIColor systemTealColor], [UIColor systemGreenColor], [UIColor systemIndigoColor]];
            NSArray *titles = @[@"Arranque y equipo", @"Hora e idioma", @"Batería y sensores", @"Entorno limpio"];
            NSArray *keys = @[@"spoofIDs", @"spoofLocation", @"spoofHardware", @"spoofSecurity"];

            cell.imageView.image = settingsBadgeIcon(icons[indexPath.row], contOn ? colors[indexPath.row] : [UIColor systemGrayColor]);
            cell.textLabel.text = titles[indexPath.row];
            NSString *k = keys[indexPath.row];
            sw.on = (self.profile[k] == nil) ? YES : [self.profile[k] boolValue];
            sw.enabled = contOn;
            sw.tag = 200 + indexPath.row;
        }
        return cell;
    }

    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"DetailValue1"];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:@"DetailValue1"];
    }
    cell.accessoryView = nil;
    cell.textLabel.font = [UIFont systemFontOfSize:16.0 weight:UIFontWeightRegular];
    cell.textLabel.textColor = [UIColor labelColor];
    cell.textLabel.numberOfLines = 1;
    cell.detailTextLabel.font = [UIFont systemFontOfSize:14.5 weight:UIFontWeightRegular];
    cell.detailTextLabel.textColor = [UIColor secondaryLabelColor];
    cell.detailTextLabel.numberOfLines = 1;

    if (indexPath.section == 0 && indexPath.row == 1) {
        NSString *cName = self.profile[@"containerName"] ?: @"Default";
        BOOL hasEdits = isIG && [self.parentRoot hasMirroredEditsForContainerName:cName];
        cell.accessoryType = UITableViewCellAccessoryNone;
        cell.imageView.image = settingsBadgeIcon(@"link", hasEdits ? [UIColor systemPurpleColor] : [UIColor systemGrayColor]);
        cell.textLabel.text = @"Espejo Edits";
        cell.detailTextLabel.textColor = hasEdits ? [UIColor systemGreenColor] : [UIColor secondaryLabelColor];
        cell.detailTextLabel.text = hasEdits ? @"Vinculado" : @"Sin crear";
        return cell;
    }

    if (indexPath.section == 1) {
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        if (indexPath.row == 0) {
            cell.imageView.image = settingsBadgeIcon(@"checkmark.shield.fill", [UIColor systemBlueColor]);
            cell.textLabel.textColor = [UIColor systemBlueColor];
            cell.textLabel.text = @"Auditar proxy";
            NSString *st = self.profile[@"lastAuditStatus"] ?: @"PENDIENTE";
            NSInteger sc = [self.profile[@"lastAuditScore"] integerValue];
            if ([st isEqualToString:@"PENDIENTE"]) {
                cell.detailTextLabel.text = @"Pendiente";
            } else {
                cell.detailTextLabel.text = [NSString stringWithFormat:@"%ld/100", (long)sc];
                cell.detailTextLabel.textColor = [st isEqualToString:@"LIMPIA"]
                    ? [UIColor systemGreenColor]
                    : (isAuditWarningStatus(st) ? [UIColor systemOrangeColor] : [UIColor systemRedColor]);
            }
        } else if (indexPath.row == 1) {
            cell.imageView.image = settingsBadgeIcon(@"clock.fill", [UIColor systemTealColor]);
            cell.textLabel.text = @"Región manual";
            cell.detailTextLabel.text = shortTimezoneCityName(self.profile[@"timeZone"]);
        } else {
            NSArray *hist = [self.profile[@"ipHistory"] isKindOfClass:[NSArray class]] ? self.profile[@"ipHistory"] : @[];
            cell.imageView.image = settingsBadgeIcon(@"list.bullet.rectangle.portrait.fill", [UIColor systemIndigoColor]);
            cell.textLabel.text = @"Historial de IPs";
            cell.detailTextLabel.text = hist.count > 0
                ? (self.profile[@"lastSyncedIP"] ?: [NSString stringWithFormat:@"%lu", (unsigned long)hist.count])
                : @"Vacío";
        }
        return cell;
    }

    // Sección 3: Mantenimiento
    cell.accessoryType = UITableViewCellAccessoryNone;
    if (indexPath.row == 0) {
        int bat = (int)([self.profile[@"batteryLevel"] floatValue] * 100.0f);
        int vol = (int)([self.profile[@"audioVolume"] floatValue] * 100.0f);
        cell.imageView.image = settingsBadgeIcon(@"bolt.batteryblock.fill", [UIColor systemBlueColor]);
        cell.textLabel.textColor = [UIColor systemBlueColor];
        cell.textLabel.text = @"Renovar sensores";
        cell.detailTextLabel.text = [NSString stringWithFormat:@"%d%% · Vol %d%%", bat, vol];
    } else {
        NSDictionary *adv = evaluateRebootAdvisorForProfile(self.parentRoot.state, self.profile);
        NSString *st = adv[@"status"] ?: @"OK";
        BOOL isWarn = [st isEqualToString:@"ESPERAR"];
        BOOL isSug = [st isEqualToString:@"SUGERIDO"];
        cell.imageView.image = settingsBadgeIcon(@"arrow.clockwise.circle.fill",
                                                 isWarn ? [UIColor systemRedColor] : (isSug ? [UIColor systemOrangeColor] : [UIColor systemTealColor]));
        cell.textLabel.textColor = isWarn ? [UIColor systemRedColor] : (isSug ? [UIColor systemOrangeColor] : [UIColor labelColor]);
        cell.textLabel.text = @"Simular reinicio";
        cell.detailTextLabel.textColor = isWarn ? [UIColor systemRedColor] : (isSug ? [UIColor systemOrangeColor] : [UIColor secondaryLabelColor]);
        cell.detailTextLabel.text = adv[@"shortLabel"] ?: @"OK";
    }
    return cell;
}

- (void)toggleDetailSwitch:(UISwitch *)sender {
    triggerHaptic();
    if (sender.tag == 100) {
        [self.parentRoot setContainer:self.containerUUID enabled:sender.isOn inBundle:self.bundleID];
        self.profile[@"enabled"] = @(sender.isOn);
        [self.tableView reloadData];
        return;
    }

    if (sender.tag >= 200) {
        NSArray *keys = @[@"spoofIDs", @"spoofLocation", @"spoofHardware", @"spoofSecurity"];
        NSInteger idx = sender.tag - 200;
        if (idx >= 0 && idx < (NSInteger)keys.count) {
            self.profile[keys[idx]] = @(sender.isOn);
            [self saveAndRestartApp];
        }
    }
}

- (void)applyManualRegionTZ:(NSString *)tz locale:(NSString *)localeID country:(NSString *)cc label:(NSString *)label {
    self.profile[@"locationAnchored"] = @YES;
    self.profile[@"timeZone"] = tz;
    self.profile[@"localeID"] = localeID;
    self.profile[@"anchoredCountry"] = cc ?: @"";
    self.profile[@"cityCountry"] = label ?: @"Manual";
    [self saveAndRestartApp];
}

- (void)presentManualRegionPicker {
    NSArray<NSArray<NSString *> *> *presets = @[
        @[@"EE. UU. Este (New York)", @"America/New_York", @"en_US", @"US"],
        @[@"EE. UU. Centro (Chicago)", @"America/Chicago", @"en_US", @"US"],
        @[@"EE. UU. Pacífico (Los Angeles)", @"America/Los_Angeles", @"en_US", @"US"],
        @[@"Reino Unido (London)", @"Europe/London", @"en_GB", @"GB"],
        @[@"España (Madrid)", @"Europe/Madrid", @"es_ES", @"ES"],
        @[@"México (CDMX)", @"America/Mexico_City", @"es_MX", @"MX"],
        @[@"Alemania (Berlin)", @"Europe/Berlin", @"de_DE", @"DE"],
        @[@"Francia (Paris)", @"Europe/Paris", @"fr_FR", @"FR"],
        @[@"Brasil (Sao Paulo)", @"America/Sao_Paulo", @"pt_BR", @"BR"]
    ];

    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"Región manual"
                                                                   message:nil
                                                            preferredStyle:UIAlertControllerStyleActionSheet];

    for (NSArray<NSString *> *preset in presets) {
        [sheet addAction:[UIAlertAction actionWithTitle:preset[0] style:UIAlertActionStyleDefault handler:^(UIAlertAction * _Nonnull action) {
            [self applyManualRegionTZ:preset[1] locale:preset[2] country:preset[3] label:preset[0]];
        }]];
    }

    [sheet addAction:[UIAlertAction actionWithTitle:@"Personalizada..." style:UIAlertActionStyleDefault handler:^(UIAlertAction * _Nonnull action) {
        UIAlertController *prompt = [UIAlertController alertControllerWithTitle:@"Región personalizada"
                                                                        message:@"Zona IANA e idioma (ej. America/New_York · en_US)"
                                                                 preferredStyle:UIAlertControllerStyleAlert];
        [prompt addTextFieldWithConfigurationHandler:^(UITextField *tf) {
            tf.placeholder = @"America/New_York";
            tf.text = self.profile[@"timeZone"] ?: @"America/New_York";
            tf.autocorrectionType = UITextAutocorrectionTypeNo;
        }];
        [prompt addTextFieldWithConfigurationHandler:^(UITextField *tf) {
            tf.placeholder = @"en_US";
            tf.text = self.profile[@"localeID"] ?: @"en_US";
            tf.autocorrectionType = UITextAutocorrectionTypeNo;
        }];
        [prompt addAction:[UIAlertAction actionWithTitle:@"Cancelar" style:UIAlertActionStyleCancel handler:nil]];
        [prompt addAction:[UIAlertAction actionWithTitle:@"Aplicar" style:UIAlertActionStyleDefault handler:^(UIAlertAction * _Nonnull a) {
            NSString *tzIn = [prompt.textFields[0].text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
            NSString *locIn = [prompt.textFields[1].text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
            if (tzIn.length > 0 && [NSTimeZone timeZoneWithName:tzIn]) {
                NSString *cleanLoc = locIn.length > 0 ? locIn : @"en_US";
                NSArray *parts = [cleanLoc componentsSeparatedByString:@"_"];
                NSString *cc = (parts.count == 2) ? [parts[1] uppercaseString] : @"";
                [self applyManualRegionTZ:tzIn locale:cleanLoc country:cc label:@"Personalizada"];
            } else {
                UIAlertController *err = [UIAlertController alertControllerWithTitle:@"Zona inválida"
                                                                             message:@"Usa un formato IANA válido como America/New_York."
                                                                      preferredStyle:UIAlertControllerStyleAlert];
                [err addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
                [self presentViewController:err animated:YES completion:nil];
            }
        }]];
        [self presentViewController:prompt animated:YES completion:nil];
    }]];

    [sheet addAction:[UIAlertAction actionWithTitle:@"Cancelar" style:UIAlertActionStyleCancel handler:nil]];
    if (sheet.popoverPresentationController) {
        sheet.popoverPresentationController.sourceView = self.view;
        sheet.popoverPresentationController.sourceRect = CGRectMake(self.view.bounds.size.width / 2.0, self.view.bounds.size.height / 2.0, 1, 1);
    }
    [self presentViewController:sheet animated:YES completion:nil];
}

- (void)commitAuditGeo:(NSDictionary *)parsed audit:(NSDictionary *)audit {
    NSString *ip = parsed[@"ip"] ?: @"";
    NSString *isp = parsed[@"isp"] ?: @"ISP";
    NSString *connType = parsed[@"connType"] ?: @"ISP";
    NSString *cc = [parsed[@"cc"] ?: @"US" uppercaseString];
    NSString *city = parsed[@"city"] ?: @"";
    NSString *region = parsed[@"region"] ?: @"";
    NSString *tz = parsed[@"tz"] ?: @"America/New_York";
    NSString *localeID = localeForCountryCode(cc);

    self.profile[@"locationAnchored"] = @YES;
    self.profile[@"anchoredCountry"] = cc;
    self.profile[@"lastSyncedIP"] = ip;
    self.profile[@"lastAuditStatus"] = audit[@"status"] ?: @"LIMPIA";
    self.profile[@"lastAuditScore"] = audit[@"score"] ?: @(100);
    self.profile[@"ispName"] = isp;
    self.profile[@"connType"] = connType;
    self.profile[@"lastAuditSource"] = parsed[@"source"] ?: @"HTTPS";
    self.profile[@"cityCountry"] = [NSString stringWithFormat:@"%@, %@ (%@)", city, region, cc];
    self.profile[@"timeZone"] = tz;
    self.profile[@"localeID"] = localeID;
    if ([audit[@"countryChanged"] boolValue]) {
        NSString *prevCC = audit[@"prevCountry"] ?: @"?";
        self.profile[@"needsRebootReason"] = [NSString stringWithFormat:@"Cambio de país (%@ → %@). Conviene rotar arranque.", prevCC, cc];
    }
    appendLocalIPHistory(self.profile, parsed, audit);

    [self saveAndRestartApp];
}

- (void)runLocalProxyAuditAndSync {
    NSString *tIf = nil;
    NSString *tIP = nil;
    if (!detectLiveProxyTunnel(&tIf, &tIP)) {
        UIAlertController *blocked = [UIAlertController alertControllerWithTitle:@"Proxy inactivo"
                                                                         message:@"Enciende Shadowrocket antes de auditar esta cuenta."
                                                                  preferredStyle:UIAlertControllerStyleAlert];
        [blocked addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:blocked animated:YES completion:nil];
        return;
    }

    NSString *ipapiKey = [self.parentRoot.state[@"ipapiKey"] isKindOfClass:[NSString class]] ? self.parentRoot.state[@"ipapiKey"] : @"";
    NSArray *httpsEndpoints = @[
        @"https://api.ipapi.is/",
        @"https://ipwho.is/",
        @"https://ipapi.co/json/",
        @"https://ipinfo.io/json",
        @"https://freeipapi.com/api/json"
    ];

    __weak typeof(self) weakSelf = self;
    fetchLiveGeoFromHTTPS(httpsEndpoints, 0, ipapiKey, ^(NSDictionary *parsed, NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (!strongSelf) return;

            if (!parsed || error) {
                UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"Sin respuesta"
                                                                            message:@"Revisa que tu proxy en Shadowrocket tenga salida a internet."
                                                                     preferredStyle:UIAlertControllerStyleAlert];
                [ac addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
                [strongSelf presentViewController:ac animated:YES completion:nil];
                return;
            }

            NSDictionary *audit = runLocalIPAudit(strongSelf.parentRoot.state, strongSelf.containerUUID, strongSelf.profile, parsed);
            NSInteger score = [audit[@"score"] integerValue];
            NSString *status = audit[@"status"] ?: @"LIMPIA";
            NSArray<NSString *> *warnings = audit[@"warnings"] ?: @[];

            NSString *ip = parsed[@"ip"];
            NSString *isp = parsed[@"isp"];
            NSString *connType = parsed[@"connType"] ?: @"ISP";
            NSString *source = parsed[@"source"] ?: @"HTTPS";
            NSString *cc = parsed[@"cc"];
            NSString *city = parsed[@"city"];
            NSString *tz = parsed[@"tz"];
            NSString *localeID = localeForCountryCode(cc);

            NSMutableString *report = [NSMutableString stringWithFormat:
                @"IP: %@ (%@)\n"
                @"Red: %@ · %@\n"
                @"Región: %@, %@ · %@ (%@)\n"
                @"Fuente: %@",
                ip, tIf, connType, isp, city, cc, shortTimezoneCityName(tz), localeID, source];

            if (warnings.count > 0) {
                [report appendFormat:@"\n\nAlertas:\n• %@", [warnings componentsJoinedByString:@"\n• "]];
            }
            if (![strongSelf.profile[@"enabled"] boolValue]) {
                [report appendString:@"\n\nEnciende \"Proteger cuenta\" cuando estés listo."];
            }

            if (score < 85) {
                UIAlertController *warnAlert = [UIAlertController alertControllerWithTitle:[NSString stringWithFormat:@"%@ (%ld/100)", status, (long)score]
                                                                                   message:report
                                                                            preferredStyle:UIAlertControllerStyleAlert];
                [warnAlert addAction:[UIAlertAction actionWithTitle:@"Cancelar" style:UIAlertActionStyleCancel handler:nil]];
                [warnAlert addAction:[UIAlertAction actionWithTitle:@"Guardar igual" style:UIAlertActionStyleDestructive handler:^(UIAlertAction * _Nonnull action) {
                    [strongSelf commitAuditGeo:parsed audit:audit];
                }]];
                [strongSelf presentViewController:warnAlert animated:YES completion:nil];
            } else {
                [strongSelf commitAuditGeo:parsed audit:audit];
                UIAlertController *okAlert = [UIAlertController alertControllerWithTitle:[NSString stringWithFormat:@"IP limpia (%ld/100)", (long)score]
                                                                                 message:report
                                                                          preferredStyle:UIAlertControllerStyleAlert];
                [okAlert addAction:[UIAlertAction actionWithTitle:@"Listo" style:UIAlertActionStyleDefault handler:nil]];
                [strongSelf presentViewController:okAlert animated:YES completion:nil];
            }
        });
    });
}

- (void)presentLocalIPHistory {
    NSArray *hist = [self.profile[@"ipHistory"] isKindOfClass:[NSArray class]] ? self.profile[@"ipHistory"] : @[];
    if (hist.count == 0) {
        UIAlertController *empty = [UIAlertController alertControllerWithTitle:@"Historial de IPs"
                                                                       message:@"Usa \"Auditar proxy\" para registrar la IP de esta cuenta."
                                                                preferredStyle:UIAlertControllerStyleAlert];
        [empty addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:empty animated:YES completion:nil];
        return;
    }

    NSMutableArray<NSString *> *lines = [NSMutableArray array];
    for (NSDictionary *h in hist) {
        if (![h isKindOfClass:[NSDictionary class]]) continue;
        NSString *ct = [h[@"connType"] isKindOfClass:[NSString class]] && [h[@"connType"] length] > 0 ? h[@"connType"] : @"ISP";
        [lines addObject:[NSString stringWithFormat:@"[%@] %@ (%@ · %@) · %@",
                          h[@"date"] ?: @"-",
                          h[@"ip"] ?: @"-",
                          h[@"cc"] ?: @"-",
                          ct,
                          h[@"status"] ?: @"-"]];
    }
    NSString *fullLog = [lines componentsJoinedByString:@"\n"];

    UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"Historial de IPs"
                                                                message:fullLog
                                                         preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:@"Copiar" style:UIAlertActionStyleDefault handler:^(UIAlertAction * _Nonnull action) {
        [UIPasteboard generalPasteboard].string = fullLog;
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:@"Borrar historial" style:UIAlertActionStyleDestructive handler:^(UIAlertAction * _Nonnull action) {
        self.profile[@"ipHistory"] = @[];
        [self.parentRoot saveProfile:self.profile forUUID:self.containerUUID killBundle:nil];
        [self.tableView reloadData];
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:@"Cerrar" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:ac animated:YES completion:nil];
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    triggerHaptic();

    if (indexPath.section == 0 && indexPath.row == 1) {
        NSString *cName = self.profile[@"containerName"] ?: @"Default";
        BOOL hasEdits = [self.parentRoot hasMirroredEditsForContainerName:cName];
        NSString *msg = hasEdits
            ? [NSString stringWithFormat:@"Edits \"%@\" clona automáticamente este perfil (región, sensores y arranque).", cName]
            : [NSString stringWithFormat:@"Crea un contenedor llamado \"%@\" en Edits dentro de Crane y desliza hacia abajo para vincularlo.", cName];
        UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"Espejo Edits" message:msg preferredStyle:UIAlertControllerStyleAlert];
        [ac addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:ac animated:YES completion:nil];
        return;
    }

    if (indexPath.section == 1) {
        if (indexPath.row == 0) [self runLocalProxyAuditAndSync];
        else if (indexPath.row == 1) [self presentManualRegionPicker];
        else [self presentLocalIPHistory];
        return;
    }

    if (indexPath.section == 2) {
        [self presentInjectedModuleDetailsAtIndex:indexPath.row];
        return;
    }

    if (indexPath.section == 3) {
        if (indexPath.row == 0) {
            uint64_t seed = randomSeedPrefs64(self.containerUUID);
            self.profile[@"batteryLevel"] = @(0.26f + ((seed % 66) / 100.0f));
            self.profile[@"audioVolume"] = @(0.15f + (((seed >> 6) % 75) / 100.0f));
            self.profile[@"brightness"] = @(0.22f + (((seed >> 4) % 68) / 100.0f));
            self.profile[@"pasteboardCount"] = @(4 + (seed % 95));
            [self saveAndRestartApp];
        } else {
            [self requestSimulatedRebootWithGuard];
        }
    }
}

@end

// ============================================================================
// 4. DIAGNOSTICO (COLISIONES, ASESOR 24H, TOAST Y API ipapi.is)
// ============================================================================
@implementation IGFarmDiagnosticsController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Diagnóstico";

    self.tableView = [[UITableView alloc] initWithFrame:self.view.bounds style:UITableViewStyleInsetGrouped];
    self.tableView.delegate = self;
    self.tableView.dataSource = self;
    self.tableView.rowHeight = 46.0;
    self.tableView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [self.view addSubview:self.tableView];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self.tableView reloadData];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return 2;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    return (section == 0) ? @"VERIFICACIÓN" : @"PRUEBAS Y RED";
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if (section == 1) {
        return @"Apaga el Toast de prueba tras verificar. La API key de ipapi.is es opcional (1.000 auditorías/día gratis).";
    }
    return nil;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return (section == 0) ? 2 : 3;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (indexPath.section == 1 && indexPath.row == 0) {
        UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"DiagSwitch"];
        if (!cell) {
            cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"DiagSwitch"];
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
        }
        BOOL toastOn = [self.parentRoot.state[@"showDebugBadge"] boolValue];
        cell.imageView.image = settingsBadgeIcon(@"text.bubble.fill", toastOn ? [UIColor systemTealColor] : [UIColor systemGrayColor]);
        cell.textLabel.font = [UIFont systemFontOfSize:16.0 weight:UIFontWeightRegular];
        cell.textLabel.text = @"Toast de prueba";

        UISwitch *sw = [cell.accessoryView isKindOfClass:[UISwitch class]] ? (UISwitch *)cell.accessoryView : [[UISwitch alloc] init];
        [sw removeTarget:nil action:NULL forControlEvents:UIControlEventAllEvents];
        sw.on = toastOn;
        [sw addTarget:self action:@selector(toggleToastSwitch:) forControlEvents:UIControlEventValueChanged];
        cell.accessoryView = sw;
        return cell;
    }

    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"DiagValue1"];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:@"DiagValue1"];
    }
    cell.accessoryView = nil;
    cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    cell.textLabel.font = [UIFont systemFontOfSize:16.0 weight:UIFontWeightRegular];
    cell.detailTextLabel.font = [UIFont systemFontOfSize:14.5 weight:UIFontWeightRegular];

    if (indexPath.section == 0) {
        if (indexPath.row == 0) {
            NSArray<NSString *> *conflicts = scanAllContainerIPCollisions(self.parentRoot.state);
            cell.imageView.image = settingsBadgeIcon(conflicts.count > 0 ? @"exclamationmark.triangle.fill" : @"checkmark.shield.fill",
                                                     conflicts.count > 0 ? [UIColor systemRedColor] : [UIColor systemGreenColor]);
            cell.textLabel.text = @"Colisiones de IP";
            cell.detailTextLabel.textColor = conflicts.count > 0 ? [UIColor systemRedColor] : [UIColor systemGreenColor];
            cell.detailTextLabel.text = conflicts.count > 0
                ? [NSString stringWithFormat:@"%lu alerta(s)", (unsigned long)conflicts.count]
                : @"Ninguna";
        } else {
            NSDictionary *guard = [self.parentRoot rebootGuardStatusForUUID:nil];
            NSUInteger cnt = [guard[@"distinctCount"] unsignedIntegerValue];
            NSUInteger sug = [self.parentRoot containersNeedingRebootCount];
            BOOL atLimit = (cnt >= REBOOT_GUARD_MAX_CONTAINERS);
            cell.imageView.image = settingsBadgeIcon(@"clock.arrow.circlepath",
                                                     (atLimit || sug > 0) ? [UIColor systemOrangeColor] : [UIColor systemTealColor]);
            cell.textLabel.text = @"Reinicios (24h)";
            cell.detailTextLabel.textColor = (atLimit || sug > 0) ? [UIColor systemOrangeColor] : [UIColor secondaryLabelColor];
            cell.detailTextLabel.text = (sug > 0)
                ? [NSString stringWithFormat:@"%lu sug. · %lu/%d", (unsigned long)sug, (unsigned long)cnt, REBOOT_GUARD_MAX_CONTAINERS]
                : [NSString stringWithFormat:@"%lu/%d · %@", (unsigned long)cnt, REBOOT_GUARD_MAX_CONTAINERS, formatPhysicalUptimeSummary()];
        }
    } else if (indexPath.row == 1) {
        NSString *key = [self.parentRoot.state[@"ipapiKey"] isKindOfClass:[NSString class]] ? self.parentRoot.state[@"ipapiKey"] : @"";
        cell.imageView.image = settingsBadgeIcon(@"key.fill", key.length > 0 ? [UIColor systemGreenColor] : [UIColor systemIndigoColor]);
        cell.textLabel.text = @"API ipapi.is";
        cell.detailTextLabel.textColor = key.length > 0 ? [UIColor systemGreenColor] : [UIColor secondaryLabelColor];
        cell.detailTextLabel.text = key.length > 0 ? @"Activa" : @"Sin clave";
    } else {
        cell.imageView.image = settingsBadgeIcon(@"shield.lefthalf.filled", [UIColor systemBlueColor]);
        cell.textLabel.text = @"Acerca de";
        cell.detailTextLabel.textColor = [UIColor secondaryLabelColor];
        cell.detailTextLabel.text = @"v2.5.3";
    }
    return cell;
}

- (void)toggleToastSwitch:(UISwitch *)sender {
    triggerHaptic();
    [self.parentRoot setShowDebugBadgeEnabled:sender.isOn];
    [self.tableView reloadData];
}

- (void)presentIpapiKeyPrompt {
    NSString *currentKey = [self.parentRoot.state[@"ipapiKey"] isKindOfClass:[NSString class]] ? self.parentRoot.state[@"ipapiKey"] : @"";
    UIAlertController *prompt = [UIAlertController alertControllerWithTitle:@"API ipapi.is"
                                                                    message:@"Opcional. Pega tu clave gratuita de ipapi.is para asegurar 1.000 auditorías completas al día."
                                                             preferredStyle:UIAlertControllerStyleAlert];
    [prompt addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.placeholder = @"Pega tu API key (o deja vacío)";
        tf.text = currentKey;
        tf.autocorrectionType = UITextAutocorrectionTypeNo;
        tf.autocapitalizationType = UITextAutocapitalizationTypeNone;
    }];
    [prompt addAction:[UIAlertAction actionWithTitle:@"Cancelar" style:UIAlertActionStyleCancel handler:nil]];
    [prompt addAction:[UIAlertAction actionWithTitle:@"Guardar" style:UIAlertActionStyleDefault handler:^(UIAlertAction * _Nonnull action) {
        [self.parentRoot setIpapiKey:prompt.textFields.firstObject.text ?: @""];
        [self.tableView reloadData];
    }]];
    [self presentViewController:prompt animated:YES completion:nil];
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    triggerHaptic();

    if (indexPath.section == 0) {
        if (indexPath.row == 0) {
            NSArray<NSString *> *conflicts = scanAllContainerIPCollisions(self.parentRoot.state);
            NSString *title = conflicts.count > 0 ? @"Colisiones de IP" : @"Sin colisiones";
            NSString *msg = conflicts.count > 0
                ? [NSString stringWithFormat:@"Cuentas con la misma IP:\n\n%@", [conflicts componentsJoinedByString:@"\n"]]
                : @"Ninguna cuenta comparte IP exacta con otra.";
            UIAlertController *ac = [UIAlertController alertControllerWithTitle:title message:msg preferredStyle:UIAlertControllerStyleAlert];
            [ac addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
            [self presentViewController:ac animated:YES completion:nil];
        } else {
            [self.parentRoot presentRebootGuardReportFrom:self];
        }
        return;
    }

    if (indexPath.section == 1) {
        if (indexPath.row == 1) {
            [self presentIpapiKeyPrompt];
        } else if (indexPath.row == 2) {
            NSString *msg =
                @"• Crane: Aísla datos, Keychain e IDFV.\n"
                @"• Choicy: Whitelist (Crane + IGFarmShield).\n"
                @"• Shadowrocket: Proxy SOCKS5h y DNS remoto.\n"
                @"• IGFarmShield v2.5.3: Coherencia pasiva, auditoría ipapi.is, asesor inteligente de reinicio, visor de datos inyectados y limpieza segura.";
            UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"IGFarmShield v2.5.3" message:msg preferredStyle:UIAlertControllerStyleAlert];
            [ac addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
            [self presentViewController:ac animated:YES completion:nil];
        }
    }
}

@end
