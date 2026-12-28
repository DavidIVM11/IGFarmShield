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

// ============================================================================
// UTILIDADES VISUALES Y DE SISTEMA
// ============================================================================
static NSString *safeJSONString(id val, NSString *fallback) {
    if ([val isKindOfClass:[NSString class]] && [(NSString *)val length] > 0) {
        return (NSString *)val;
    }
    return fallback ?: @"";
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
// PISO FISICO REAL DEL KERNEL Y GUARDIAN DE REINICIOS (24H)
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
    if (days > 0) {
        return [NSString stringWithFormat:@"%lldd %lldh %lldm", days, hours, mins];
    }
    if (hours > 0) {
        return [NSString stringWithFormat:@"%lldh %lldm", hours, mins];
    }
    return [NSString stringWithFormat:@"%lldm", mins];
}

static NSString *formatPhysicalUptimeSummary(void) {
    long long realBoot = readRealKernelBootSecPrefs();
    time_t nowEpoch = time(NULL);
    if (realBoot <= 0 || realBoot >= (long long)nowEpoch) {
        return @"Desconocido";
    }
    return formatDurationShort((long long)nowEpoch - realBoot);
}

// Ancla siempre el arranque simulado POR DETRAS del arranque fisico real del iPhone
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
    if (bootSec <= 0 || bootSec >= (long long)nowEpoch) {
        return @"Se sincroniza al abrir la app";
    }
    long long diff = (long long)nowEpoch - bootSec;

    NSDate *bootDate = [NSDate dateWithTimeIntervalSince1970:(NSTimeInterval)bootSec];
    NSDateFormatter *fmt = [[NSDateFormatter alloc] init];
    fmt.dateFormat = @"yyyy-MM-dd HH:mm";
    NSString *dateStr = [fmt stringFromDate:bootDate];

    return [NSString stringWithFormat:@"%@ (%@)", formatDurationShort(diff), dateStr];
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
        NSString *name = [ev[@"name"] isKindOfClass:[NSString class]] ? ev[@"name"] : u;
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

static void recordRebootGuardEvent(NSMutableDictionary *stateDict, NSString *uuid, NSString *name, NSString *bundleID) {
    if (!stateDict || uuid.length == 0) return;
    NSMutableArray<NSDictionary *> *events = prunedRebootGuardEvents24h(stateDict);
    NSDictionary *entry = @{
        @"uuid": uuid,
        @"name": (name.length > 0 ? name : uuid),
        @"bundleID": (bundleID.length > 0 ? bundleID : BUNDLE_ID_INSTAGRAM),
        @"ts": @((long long)time(NULL))
    };
    [events insertObject:entry atIndex:0];
    while (events.count > 40) {
        [events removeLastObject];
    }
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

// Cierre limpio de procesos sin dejar procesos zombie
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

// Replica exactamente el perfil de Instagram al contenedor espejo de Edits con el mismo nombre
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
// MOTOR DE AUDITORIA LOCAL (100% EN DISPOSITIVO, SIN VPS)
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
    NSString *newSub = subnet24FromIPv4(newIP);

    NSInteger score = 100;
    NSMutableArray<NSString *> *warnings = [NSMutableArray array];
    NSMutableSet<NSString *> *exactMatches = [NSMutableSet set];
    NSMutableSet<NSString *> *subnetMatches = [NSMutableSet set];

    NSDictionary *byUUID = [stateDict[@"containersByUUID"] isKindOfClass:[NSDictionary class]] ? stateDict[@"containersByUUID"] : @{};
    for (NSString *otherKey in byUUID) {
        if ([otherKey isEqualToString:currentUUID]) continue;
        NSDictionary *other = byUUID[otherKey];
        if (![other isKindOfClass:[NSDictionary class]]) continue;
        NSString *otherName = other[@"containerName"] ?: otherKey;
        NSString *otherBundle = [other[@"bundleID"] isEqualToString:BUNDLE_ID_INSTAGRAM] ? @"IG" : @"Reddit";
        NSString *tag = [NSString stringWithFormat:@"%@ (%@)", otherName, otherBundle];

        NSMutableArray<NSString *> *otherIPs = [NSMutableArray array];
        NSString *lastIP = other[@"lastSyncedIP"];
        if ([lastIP isKindOfClass:[NSString class]] && [lastIP containsString:@"."]) {
            [otherIPs addObject:lastIP];
        }
        NSArray *hist = [other[@"ipHistory"] isKindOfClass:[NSArray class]] ? other[@"ipHistory"] : @[];
        for (NSDictionary *h in hist) {
            if ([h isKindOfClass:[NSDictionary class]] && [h[@"ip"] isKindOfClass:[NSString class]]) {
                [otherIPs addObject:h[@"ip"]];
            }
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
        NSString *joined = [[exactMatches allObjects] componentsJoinedByString:@", "];
        [warnings addObject:[NSString stringWithFormat:@"IP EXACTA REPETIDA con: %@", joined]];
    } else if (subnetMatches.count > 0) {
        score -= 20;
        NSString *joined = [[subnetMatches allObjects] componentsJoinedByString:@", "];
        [warnings addObject:[NSString stringWithFormat:@"Misma subred %@.x usada en: %@", newSub, joined]];
    }

    if (isSuspiciousDatacenterISP(newISP)) {
        score -= 35;
        [warnings addObject:[NSString stringWithFormat:@"ISP parece Datacenter/Hosting: %@", newISP]];
    }

    NSString *prevCC = [currentProf[@"anchoredCountry"] isKindOfClass:[NSString class]] ? currentProf[@"anchoredCountry"] : @"";
    if ([currentProf[@"locationAnchored"] boolValue] && prevCC.length > 0 && ![prevCC isEqualToString:newCC]) {
        score -= 25;
        [warnings addObject:[NSString stringWithFormat:@"Cambio de país detectado (%@ -> %@)", prevCC, newCC]];
    }

    if (score < 0) score = 0;
    NSString *status = (score >= 80) ? @"LIMPIA" : ((score >= 50) ? @"ADVERTENCIA" : @"RIESGO");

    return @{
        @"score": @(score),
        @"status": status,
        @"warnings": warnings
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

    while (hist.count > MAX_IP_HISTORY_ITEMS) {
        [hist removeLastObject];
    }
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
                           p[@"containerName"] ?: k,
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
// DETECCION DE CONTENEDORES DE CRANE (IG, EDITS Y REDDIT)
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
                if ([val isKindOfClass:[NSString class]] && [val length] > 0) return val;
                if ([val isKindOfClass:[NSDictionary class]]) {
                    for (NSString *nk in @[@"name", @"displayName", @"label", @"title", @"containerName"]) {
                        if ([val[nk] isKindOfClass:[NSString class]] && [val[nk] length] > 0) return val[nk];
                    }
                }
            }
            if ([val isKindOfClass:[NSString class]] && [val caseInsensitiveCompare:targetID] == NSOrderedSame) {
                for (NSString *nk in @[@"name", @"displayName", @"label", @"title", @"containerName"]) {
                    if ([dict[nk] isKindOfClass:[NSString class]] && [dict[nk] length] > 0 && ![dict[nk] isEqualToString:targetID]) {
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

static NSString *resolveReadableNameForCraneActiveID(NSString *activeID, NSArray *containersList, NSDictionary *craneMap) {
    if (![activeID isKindOfClass:[NSString class]] || activeID.length == 0) return @"";
    if ([activeID caseInsensitiveCompare:@"default"] == NSOrderedSame) return @"Default";

    for (NSDictionary *p in containersList) {
        if (![p isKindOfClass:[NSDictionary class]]) continue;
        NSString *u = p[@"containerUUID"] ?: (p[@"uuid"] ?: @"");
        NSString *cid = p[@"craneIdentifier"] ?: (p[@"craneID"] ?: @"");
        NSString *name = p[@"containerName"] ?: (p[@"name"] ?: @"");
        if ([activeID caseInsensitiveCompare:u] == NSOrderedSame ||
            [activeID caseInsensitiveCompare:cid] == NSOrderedSame ||
            [activeID caseInsensitiveCompare:name] == NSOrderedSame) {
            return name.length > 0 ? name : activeID;
        }
    }

    NSDictionary *entry = [craneMap isKindOfClass:[NSDictionary class]] ? craneMap[[activeID lowercaseString]] : nil;
    if ([entry isKindOfClass:[NSDictionary class]] && [entry[@"name"] isKindOfClass:[NSString class]] && [entry[@"name"] length] > 0) {
        return entry[@"name"];
    }
    return activeID;
}

static NSMutableDictionary *buildOrMergeProfile(NSMutableDictionary *stateDict,
                                                NSMutableDictionary *byUUID,
                                                NSString *bundleID,
                                                NSString *uuid,
                                                NSString *craneID,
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
                if (![existingKey isEqualToString:uuid]) {
                    [byUUID removeObjectForKey:existingKey];
                }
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
            for (NSString *lk in @[@"locationAnchored", @"anchoredCountry", @"lastSyncedIP", @"lastAuditStatus", @"lastAuditScore", @"ispName", @"cityCountry", @"timeZone", @"localeID", @"ipHistory"]) {
                if (disk[lk] != nil) profile[lk] = disk[lk];
            }
        }
    }

    NSString *cleanName = (dName && dName.length > 0) ? dName : @"Default";
    BOOL isNew = (!profile || !profile[@"bootSessionUUID"]);

    if (isNew) {
        uint64_t seed = randomSeedPrefs64(uuid);
        NSString *newBootUUID = [[NSUUID UUID] UUIDString];
        // Fail-Closed: los contenedores nuevos arrancan en pausa hasta auditar y encender
        BOOL wasEnabled = (profile && profile[@"enabled"] != nil) ? [profile[@"enabled"] boolValue] : NO;

        profile = [@{
            @"schemaVersion": @(CURRENT_SCHEMA_VERSION),
            @"containerUUID": uuid,
            @"craneIdentifier": craneID,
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
        profile[@"containerName"] = cleanName;
        profile[@"bundleID"] = bundleID;
        if (preservedPath.length > 0) profile[@"path"] = preservedPath;
        if (![profile[@"ipHistory"] isKindOfClass:[NSArray class]]) profile[@"ipHistory"] = @[];
    }

    // Validar que el boottime respete siempre el Piso Fisico Real del iPhone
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
// CONSULTA HTTPS DE IP PARA AUDITORIA LOCAL (SOLO HTTPS)
// ============================================================================
static void fetchLiveGeoFromHTTPS(NSArray<NSString *> *urls, NSUInteger index, void (^completion)(NSDictionary *parsed, NSError *error)) {
    if (index >= urls.count) {
        if (completion) completion(nil, [NSError errorWithDomain:@"IGFarmShield" code:-1 userInfo:nil]);
        return;
    }

    NSURL *url = [NSURL URLWithString:urls[index]];
    NSURLSessionConfiguration *cfg = [NSURLSessionConfiguration ephemeralSessionConfiguration];
    cfg.requestCachePolicy = NSURLRequestReloadIgnoringLocalCacheData;
    cfg.URLCache = nil;
    cfg.HTTPCookieStorage = nil;
    cfg.timeoutIntervalForRequest = 10.0;
    NSURLSession *session = [NSURLSession sessionWithConfiguration:cfg];

    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:url];
    [req setValue:@"Mozilla/5.0 (iPhone; CPU iPhone OS 16_6 like Mac OS X)" forHTTPHeaderField:@"User-Agent"];

    [[session dataTaskWithRequest:req completionHandler:^(NSData *data, NSURLResponse *resp, NSError *err) {
        if (!data || err) {
            fetchLiveGeoFromHTTPS(urls, index + 1, completion);
            return;
        }
        NSDictionary *json = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
        if (![json isKindOfClass:[NSDictionary class]]) {
            fetchLiveGeoFromHTTPS(urls, index + 1, completion);
            return;
        }

        NSString *ip = nil, *isp = nil, *cc = nil, *city = nil, *region = nil, *tz = nil;

        if ([json[@"ip"] isKindOfClass:[NSString class]] && [json[@"success"] respondsToSelector:@selector(boolValue)] && [json[@"success"] boolValue]) {
            ip = safeJSONString(json[@"ip"], @"");
            NSDictionary *conn = [json[@"connection"] isKindOfClass:[NSDictionary class]] ? json[@"connection"] : @{};
            NSDictionary *tzD = [json[@"timezone"] isKindOfClass:[NSDictionary class]] ? json[@"timezone"] : @{};
            isp = safeJSONString(conn[@"isp"], safeJSONString(conn[@"org"], @"ISP"));
            cc = safeJSONString(json[@"country_code"], @"US");
            city = safeJSONString(json[@"city"], @"");
            region = safeJSONString(json[@"region"], @"");
            tz = safeJSONString(tzD[@"id"], @"");
        } else if ([json[@"ip"] isKindOfClass:[NSString class]] && [json[@"country_code"] isKindOfClass:[NSString class]] && !json[@"error"]) {
            ip = safeJSONString(json[@"ip"], @"");
            isp = safeJSONString(json[@"org"], @"ISP");
            cc = safeJSONString(json[@"country_code"], @"US");
            city = safeJSONString(json[@"city"], @"");
            region = safeJSONString(json[@"region"], @"");
            tz = safeJSONString(json[@"timezone"], @"");
        } else if ([json[@"ip"] isKindOfClass:[NSString class]] && [json[@"country"] isKindOfClass:[NSString class]] && [json[@"timezone"] isKindOfClass:[NSString class]]) {
            ip = safeJSONString(json[@"ip"], @"");
            isp = safeJSONString(json[@"org"], @"ISP");
            cc = safeJSONString(json[@"country"], @"US");
            city = safeJSONString(json[@"city"], @"");
            region = safeJSONString(json[@"region"], @"");
            tz = safeJSONString(json[@"timezone"], @"");
        } else if ([json[@"ipAddress"] isKindOfClass:[NSString class]] && [json[@"countryCode"] isKindOfClass:[NSString class]]) {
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
                    @"tz": tz
                }, nil);
            }
        } else {
            fetchLiveGeoFromHTTPS(urls, index + 1, completion);
        }
    }] resume];
    [session finishTasksAndInvalidate];
}

// ============================================================================
// DECLARACION DE CONTROLADORES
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
- (void)refreshAllAsyncWithCompletion:(void (^)(void))completion;
- (void)syncAllContainerLocalPlists;
- (BOOL)hasMirroredEditsForContainerName:(NSString *)cName;
- (NSMutableDictionary *)profileForUUID:(NSString *)uuid;
- (void)saveProfile:(NSMutableDictionary *)profile forUUID:(NSString *)uuid killBundle:(NSString *)bundleID;
- (void)setContainer:(NSString *)targetUUID enabled:(BOOL)enabled inBundle:(NSString *)bundleID;
- (NSDictionary *)rebootGuardStatusForUUID:(NSString *)uuid;
- (void)recordSimulatedRebootForProfile:(NSDictionary *)profile;
- (void)clearRebootGuardLog;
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

// ===================== FIN PARTE 1 DE 2 =====================
// ===================== INICIO PARTE 2 DE 2 =====================

// ============================================================================
// 1. CONTROLADOR PRINCIPAL (RAIZ EN AJUSTES)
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

    self.tableView = [[UITableView alloc] initWithFrame:self.view.bounds style:UITableViewStyleInsetGrouped];
    self.tableView.delegate = self;
    self.tableView.dataSource = self;
    self.tableView.rowHeight = UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight = 60.0;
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
    NSString *name = [profile[@"containerName"] isKindOfClass:[NSString class]] ? profile[@"containerName"] : uuid;
    NSString *bID = [profile[@"bundleID"] isKindOfClass:[NSString class]] ? profile[@"bundleID"] : BUNDLE_ID_INSTAGRAM;
    recordRebootGuardEvent(self.state, uuid, name, bID);
    writeGlobalStateSafely(self.state);
}

- (void)clearRebootGuardLog {
    self.state[@"rebootGuardLog"] = @[];
    writeGlobalStateSafely(self.state);
    [self.tableView reloadData];
}

- (UIView *)buildHeaderBannerView {
    CGFloat width = self.tableView.bounds.size.width > 0 ? self.tableView.bounds.size.width : [UIScreen mainScreen].bounds.size.width;
    UIView *header = [[UIView alloc] initWithFrame:CGRectMake(0, 0, width, 108)];
    header.backgroundColor = [UIColor clearColor];

    UIView *card = [[UIView alloc] initWithFrame:CGRectMake(16, 12, width - 32, 86)];
    card.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    card.backgroundColor = [UIColor secondarySystemGroupedBackgroundColor];
    card.layer.cornerRadius = 14.0;
    card.clipsToBounds = YES;

    BOOL masterOn = [self.state[@"masterEnabled"] boolValue];
    NSUInteger activeCount = [self totalActiveContainersCount];
    BOOL shielded = (masterOn && activeCount > 0);

    UIColor *logoColor = self.craneEditsDesync
        ? [UIColor systemRedColor]
        : ((shielded && !self.tunnelActive)
            ? [UIColor systemOrangeColor]
            : (shielded ? [UIColor colorWithRed:0.10 green:0.15 blue:0.34 alpha:1.0] : [UIColor systemGrayColor]));

    UIImageView *ghostView = [[UIImageView alloc] initWithFrame:CGRectMake(16, 18, 50, 50)];
    ghostView.image = renderGhostLogoIcon(CGSizeMake(50, 50), logoColor);
    ghostView.layer.cornerRadius = 12.0;
    ghostView.clipsToBounds = YES;
    [card addSubview:ghostView];

    UILabel *titleLbl = [[UILabel alloc] initWithFrame:CGRectMake(78, 15, card.bounds.size.width - 92, 22)];
    titleLbl.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    titleLbl.font = [UIFont systemFontOfSize:18 weight:UIFontWeightBold];
    titleLbl.text = @"IGFarmShield";
    [card addSubview:titleLbl];

    UILabel *subLbl = [[UILabel alloc] initWithFrame:CGRectMake(78, 37, card.bounds.size.width - 92, 16)];
    subLbl.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    subLbl.font = [UIFont systemFontOfSize:12.5 weight:UIFontWeightRegular];
    subLbl.textColor = [UIColor secondaryLabelColor];
    subLbl.text = @"v2.5.1 • Blindaje Pasivo + Piso Físico";
    [card addSubview:subLbl];

    UILabel *pill = [[UILabel alloc] initWithFrame:CGRectMake(78, 57, card.bounds.size.width - 92, 18)];
    pill.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    pill.font = [UIFont systemFontOfSize:11.5 weight:UIFontWeightSemibold];
    if (self.isScanning) {
        pill.textColor = [UIColor secondaryLabelColor];
        pill.text = @"Sincronizando contenedores con Crane...";
    } else if (self.craneEditsDesync) {
        pill.textColor = [UIColor systemRedColor];
        pill.text = [NSString stringWithFormat:@"▲ Desincronía Crane: IG (%@) ≠ Edits (%@)", self.igActiveCraneName, self.editsActiveCraneName];
    } else if (shielded && self.tunnelActive) {
        pill.textColor = [UIColor systemGreenColor];
        pill.text = [NSString stringWithFormat:@"● %lu cuenta(s) activas • Túnel %@", (unsigned long)activeCount, [self.tunnelInterfaceName uppercaseString]];
    } else if (shielded && !self.tunnelActive) {
        pill.textColor = [UIColor systemOrangeColor];
        pill.text = [NSString stringWithFormat:@"▲ %lu cuenta(s) activas • Sin túnel Shadowrocket", (unsigned long)activeCount];
    } else {
        pill.textColor = [UIColor secondaryLabelColor];
        pill.text = self.tunnelActive
            ? [NSString stringWithFormat:@"○ En pausa • Túnel %@ listo", [self.tunnelInterfaceName uppercaseString]]
            : @"○ En pausa • Sin túnel activo";
    }
    [card addSubview:pill];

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
                if (!detectedName && [savedName isKindOfClass:[NSString class]] && savedName.length > 0 && [savedName caseInsensitiveCompare:@"Default"] != NSOrderedSame) {
                    detectedName = savedName;
                }
            }

            NSDictionary *cEntry = nil;
            if (craneID.length > 0) cEntry = craneMap[[craneID lowercaseString]];
            if (!cEntry && mcmUUID.length > 0) cEntry = craneMap[[mcmUUID lowercaseString]];
            if (!cEntry) cEntry = craneMap[[folderUUID lowercaseString]];
            if (!cEntry && detectedName.length > 0) cEntry = craneMap[[detectedName lowercaseString]];

            if ([cEntry isKindOfClass:[NSDictionary class]]) {
                if ([cEntry[@"name"] length] > 0) detectedName = cEntry[@"name"];
                if ([cEntry[@"id"] length] > 0) craneID = cEntry[@"id"];
            }

            if (!detectedName) {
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
            if (!detectedName || detectedName.length == 0) {
                detectedName = ([craneID caseInsensitiveCompare:@"default"] == NSOrderedSame) ? @"Default" : craneID;
            }

            if ([seenKeys containsObject:[folderUUID lowercaseString]] || [seenKeys containsObject:[craneID lowercaseString]]) {
                continue;
            }

            [seenKeys addObject:[folderUUID lowercaseString]];
            [seenKeys addObject:[craneID lowercaseString]];
            if (mcmUUID.length > 0) [seenKeys addObject:[mcmUUID lowercaseString]];
            [seenKeys addObject:[detectedName lowercaseString]];

            if (isEdits) {
                NSDictionary *eMeta = @{
                    @"uuid": folderUUID,
                    @"craneID": craneID,
                    @"name": detectedName,
                    @"path": fullPath
                };
                editsByName[[detectedName lowercaseString]] = eMeta;
                [editsList addObject:eMeta];
            } else {
                NSMutableArray *targetList = isIG ? igList : rdList;
                NSMutableDictionary *prof = buildOrMergeProfile(workingState, workingByUUID, bundleID, folderUUID, craneID, detectedName, fullPath);
                [targetList addObject:prof];
            }
        }

        // Contenedores registrados en Crane sin carpeta fisica aun (IG y Reddit)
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
                if (cName.length == 0) continue;
                if ([seenKeys containsObject:[cID lowercaseString]] || [seenKeys containsObject:[cName lowercaseString]]) continue;

                NSMutableDictionary *prof = buildOrMergeProfile(workingState, workingByUUID, bID, cID, cID, cName, @"");
                [seenKeys addObject:[cID lowercaseString]];
                [seenKeys addObject:[cName lowercaseString]];
                [targetList addObject:prof];
            }
        }

        // Contenedores registrados en Crane para Edits sin carpeta fisica aun
        if (editsHasCrane) {
            for (NSString *cKey in editsCraneMap) {
                NSDictionary *cEntry = editsCraneMap[cKey];
                NSString *cID = [cEntry isKindOfClass:[NSDictionary class]] ? (cEntry[@"id"] ?: cKey) : cKey;
                NSString *cName = [cEntry isKindOfClass:[NSDictionary class]] ? (cEntry[@"name"] ?: cID) : [cEntry description];
                if (cName.length == 0) continue;
                if ([seenEdits containsObject:[cID lowercaseString]] || [seenEdits containsObject:[cName lowercaseString]]) continue;

                NSDictionary *eMeta = @{
                    @"uuid": cID,
                    @"craneID": cID,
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

        // Propagar en espejo el perfil de cada contenedor de Instagram hacia su homonimo de Edits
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

        NSString *igActiveName = resolveReadableNameForCraneActiveID(igActiveID, igList, igCraneMap);
        NSString *editsActiveName = resolveReadableNameForCraneActiveID(editsActiveID, editsList, editsCraneMap);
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
            NSString *name = [p[@"containerName"] isKindOfClass:[NSString class]] ? p[@"containerName"] : @"";
            if ([p[@"enabled"] boolValue] && preferredID.length > 0 &&
                ((u.length > 0 && [u caseInsensitiveCompare:preferredID] == NSOrderedSame) ||
                 (cid.length > 0 && [cid caseInsensitiveCompare:preferredID] == NSOrderedSame) ||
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

#pragma mark - UITableViewDataSource

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return 4;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    if (section == 0) return @"CONTROL GENERAL";
    if (section == 1) return @"CONTENEDORES DE CRANE";
    if (section == 2) return @"AUDITORÍA LOCAL Y SEGURIDAD";
    return @"HIGIENE RÁPIDA";
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if (section == 2) {
        return @"Los contenedores nuevos arrancan en pausa (Fail-Closed) hasta auditar su proxy y activarlos. El Piso Físico evita contradicciones con CACurrentMediaTime().";
    }
    if (section == 3) {
        return @"Limpia el portapapeles y cierra los procesos antes de cambiar de cuenta o rotar el proxy. No modifica cachés internas ni cierra sesiones.";
    }
    return nil;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if (section == 0) return 3;
    if (section == 1) return 2;
    if (section == 2) return 5;
    return 1;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    BOOL masterOn = [self.state[@"masterEnabled"] boolValue];

    if (indexPath.section == 0) {
        UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"RootSwitchCell"];
        if (!cell) {
            cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"RootSwitchCell"];
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
            cell.textLabel.numberOfLines = 0;
            cell.detailTextLabel.numberOfLines = 0;
        }
        UISwitch *sw = [cell.accessoryView isKindOfClass:[UISwitch class]] ? (UISwitch *)cell.accessoryView : [[UISwitch alloc] init];
        [sw removeTarget:nil action:NULL forControlEvents:UIControlEventAllEvents];
        [sw addTarget:self action:@selector(toggleRootSwitch:) forControlEvents:UIControlEventValueChanged];
        cell.accessoryView = sw;
        cell.textLabel.font = [UIFont systemFontOfSize:15.5 weight:UIFontWeightSemibold];
        cell.detailTextLabel.textColor = [UIColor secondaryLabelColor];

        if (indexPath.row == 0) {
            cell.imageView.image = settingsBadgeIcon(@"ghost.custom", masterOn ? [UIColor colorWithRed:0.10 green:0.15 blue:0.34 alpha:1.0] : [UIColor systemGrayColor]);
            cell.textLabel.text = @"Protección General";
            cell.detailTextLabel.text = masterOn ? @"Activa la coherencia pasiva en los contenedores encendidos." : @"En pausa. Las apps usan los valores nativos del sistema.";
            sw.on = masterOn;
            sw.tag = 10;
        } else if (indexPath.row == 1) {
            BOOL excl = [self.state[@"exclusiveMode"] boolValue];
            cell.imageView.image = settingsBadgeIcon(@"lock.fill", excl ? [UIColor systemIndigoColor] : [UIColor systemGrayColor]);
            cell.textLabel.text = @"Modo Exclusivo";
            cell.detailTextLabel.text = excl ? @"Mantiene un solo contenedor activo por aplicación." : @"Permite proteger varios contenedores a la vez.";
            sw.on = excl;
            sw.tag = 11;
        } else {
            BOOL debugToast = [self.state[@"showDebugBadge"] boolValue];
            cell.imageView.image = settingsBadgeIcon(@"text.bubble.fill", debugToast ? [UIColor systemTealColor] : [UIColor systemGrayColor]);
            cell.textLabel.text = @"Toast de Diagnóstico";
            cell.detailTextLabel.text = debugToast ? @"Muestra un aviso temporal de 2.4s al abrir la app (solo pruebas)." : @"Apagado (recomendado en producción: cero ventanas extra).";
            sw.on = debugToast;
            sw.tag = 12;
        }
        return cell;
    }

    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"RootNavCell"];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"RootNavCell"];
        cell.textLabel.numberOfLines = 0;
        cell.detailTextLabel.numberOfLines = 0;
    }
    cell.accessoryView = nil;
    cell.selectionStyle = UITableViewCellSelectionStyleDefault;
    cell.textLabel.textColor = [UIColor labelColor];
    cell.textLabel.font = [UIFont systemFontOfSize:15.5 weight:UIFontWeightSemibold];

    if (indexPath.section == 1) {
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        BOOL isIG = (indexPath.row == 0);
        BOOL appOn = [self.state[isIG ? @"enableIG" : @"enableReddit"] boolValue];
        NSArray *list = isIG ? self.igContainersList : self.redditContainersList;

        cell.imageView.image = settingsBadgeIcon(isIG ? @"camera.fill" : @"bubble.left.and.bubble.right.fill",
                                                 isIG ? [UIColor systemPinkColor] : [UIColor systemOrangeColor]);
        cell.textLabel.text = isIG
            ? [NSString stringWithFormat:@"Instagram + Edits (%lu)", (unsigned long)list.count]
            : [NSString stringWithFormat:@"Reddit (%lu)", (unsigned long)list.count];

        NSUInteger onCount = 0;
        NSString *lastActiveName = @"Default";
        for (NSDictionary *p in list) {
            if ([p[@"enabled"] boolValue]) {
                onCount++;
                lastActiveName = p[@"containerName"] ?: @"Default";
            }
        }

        if (list.count == 0) {
            cell.detailTextLabel.textColor = [UIColor secondaryLabelColor];
            cell.detailTextLabel.text = @"Sin contenedores detectados (desliza hacia abajo para refrescar)";
        } else if (!masterOn || !appOn || onCount == 0) {
            cell.detailTextLabel.textColor = [UIColor secondaryLabelColor];
            cell.detailTextLabel.text = @"En pausa";
        } else {
            cell.detailTextLabel.textColor = [UIColor systemGreenColor];
            NSString *baseStatus = (onCount == 1)
                ? [NSString stringWithFormat:@"Protegido: %@", lastActiveName]
                : [NSString stringWithFormat:@"%lu contenedores protegidos", (unsigned long)onCount];
            if (isIG && self.editsContainerCount > 0) {
                cell.detailTextLabel.text = [NSString stringWithFormat:@"%@ • %lu espejo(s) Edits", baseStatus, (unsigned long)[self mirroredEditsPairedCount]];
            } else {
                cell.detailTextLabel.text = baseStatus;
            }
        }
        return cell;
    }

    if (indexPath.section == 2) {
        if (indexPath.row == 0) {
            cell.accessoryType = UITableViewCellAccessoryNone;
            cell.imageView.image = settingsBadgeIcon(@"network", self.tunnelActive ? [UIColor systemGreenColor] : [UIColor systemOrangeColor]);
            cell.textLabel.text = @"Túnel Proxy (Shadowrocket)";
            cell.detailTextLabel.textColor = self.tunnelActive ? [UIColor systemGreenColor] : [UIColor systemOrangeColor];
            cell.detailTextLabel.text = self.tunnelActive
                ? [NSString stringWithFormat:@"Conectado (%@ • %@) — Toca para revalidar", self.tunnelInterfaceName, self.tunnelLocalIP]
                : @"No detectado — Enciende Shadowrocket antes de operar o auditar IP";
        } else if (indexPath.row == 1) {
            NSUInteger paired = [self mirroredEditsPairedCount];
            cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
            cell.imageView.image = settingsBadgeIcon(self.craneEditsDesync ? @"exclamationmark.triangle.fill" : @"link",
                                                     self.craneEditsDesync ? [UIColor systemRedColor] : (paired > 0 ? [UIColor systemPurpleColor] : [UIColor systemGrayColor]));
            cell.textLabel.text = @"Espejo Edits ↔ Instagram";
            if (self.craneEditsDesync) {
                cell.detailTextLabel.textColor = [UIColor systemRedColor];
                cell.detailTextLabel.text = [NSString stringWithFormat:@"Desincronía en Crane: IG=%@ vs Edits=%@", self.igActiveCraneName, self.editsActiveCraneName];
            } else if (self.editsContainerCount == 0) {
                cell.detailTextLabel.textColor = [UIColor secondaryLabelColor];
                cell.detailTextLabel.text = @"Sin contenedores de Edits detectados en Crane";
            } else {
                cell.detailTextLabel.textColor = [UIColor systemGreenColor];
                cell.detailTextLabel.text = [NSString stringWithFormat:@"%lu/%lu contenedor(es) emparejados por nombre", (unsigned long)paired, (unsigned long)self.editsContainerCount];
            }
        } else if (indexPath.row == 2) {
            NSArray<NSString *> *conflicts = scanAllContainerIPCollisions(self.state);
            cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
            cell.imageView.image = settingsBadgeIcon(conflicts.count > 0 ? @"exclamationmark.triangle.fill" : @"checkmark.shield.fill",
                                                     conflicts.count > 0 ? [UIColor systemRedColor] : [UIColor systemGreenColor]);
            cell.textLabel.text = @"Auditoría de Colisiones (Local)";
            cell.detailTextLabel.textColor = conflicts.count > 0 ? [UIColor systemRedColor] : [UIColor secondaryLabelColor];
            cell.detailTextLabel.text = conflicts.count > 0
                ? [NSString stringWithFormat:@"%lu IP(s) repetidas entre contenedores — Toca para ver", (unsigned long)conflicts.count]
                : @"Sin IPs repetidas entre contenedores auditados";
        } else if (indexPath.row == 3) {
            NSDictionary *guard = [self rebootGuardStatusForUUID:nil];
            NSUInteger cnt = [guard[@"distinctCount"] unsignedIntegerValue];
            BOOL atLimit = (cnt >= REBOOT_GUARD_MAX_CONTAINERS);
            cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
            cell.imageView.image = settingsBadgeIcon(@"clock.arrow.circlepath",
                                                     atLimit ? [UIColor systemOrangeColor] : [UIColor systemTealColor]);
            cell.textLabel.text = @"Guardián de Reinicios (24h)";
            cell.detailTextLabel.textColor = atLimit ? [UIColor systemOrangeColor] : [UIColor secondaryLabelColor];
            cell.detailTextLabel.text = [NSString stringWithFormat:@"%lu/%d contenedores hoy • Uptime físico: %@",
                                         (unsigned long)cnt, REBOOT_GUARD_MAX_CONTAINERS, formatPhysicalUptimeSummary()];
        } else {
            cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
            cell.imageView.image = settingsBadgeIcon(@"shield.lefthalf.filled", [UIColor systemBlueColor]);
            cell.textLabel.text = @"Arquitectura de Blindaje";
            cell.detailTextLabel.textColor = [UIColor secondaryLabelColor];
            cell.detailTextLabel.text = @"Qué cubre IGFarmShield y qué delegan Choicy, Crane y Shadowrocket";
        }
        return cell;
    }

    // Sección 3: Higiene rápida segura
    cell.accessoryType = UITableViewCellAccessoryNone;
    cell.imageView.image = settingsBadgeIcon(@"doc.on.clipboard.fill", [UIColor systemRedColor]);
    cell.textLabel.textColor = [UIColor systemRedColor];
    cell.textLabel.text = @"Vaciar Portapapeles y Cerrar Apps";
    cell.detailTextLabel.textColor = [UIColor secondaryLabelColor];
    cell.detailTextLabel.text = @"Borra el portapapeles y cierra Instagram, Edits y Reddit sin tocar sesiones";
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

            UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"Modo Exclusivo Activado"
                                                                        message:[NSString stringWithFormat:@"Contenedor activo actual:\n• %@", kept]
                                                                 preferredStyle:UIAlertControllerStyleAlert];
            [ac addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
            [self presentViewController:ac animated:YES completion:nil];
        } else {
            [self syncAllContainerLocalPlists];
            [self.tableView reloadData];
        }
    } else if (sender.tag == 12) {
        self.state[@"showDebugBadge"] = @(isOn);
        [self syncAllContainerLocalPlists];
        killAllManagedAppsAsync(nil);
        [self.tableView reloadData];
    }
}

- (void)presentEditsMirrorReport {
    NSMutableArray<NSString *> *pairedLines = [NSMutableArray array];
    NSMutableArray<NSString *> *unpairedEdits = [NSMutableArray array];
    NSMutableSet<NSString *> *igNamesLower = [NSMutableSet set];

    for (NSDictionary *ig in self.igContainersList) {
        NSString *n = ig[@"containerName"] ?: @"Default";
        [igNamesLower addObject:[n lowercaseString]];
        if ([self hasMirroredEditsForContainerName:n]) {
            [pairedLines addObject:[NSString stringWithFormat:@"• %@ ↔ Edits (%@)", n, ig[@"timeZone"] ?: @"America/New_York"]];
        }
    }

    for (NSString *k in self.editsContainersByName) {
        if (![igNamesLower containsObject:k]) {
            NSDictionary *eMeta = self.editsContainersByName[k];
            [unpairedEdits addObject:[NSString stringWithFormat:@"• %@", eMeta[@"name"] ?: k]];
        }
    }

    NSMutableString *msg = [NSMutableString string];
    if (self.craneEditsDesync) {
        [msg appendFormat:@"⚠️ ALERTA DE DESINCRONÍA EN CRANE:\nInstagram activo: %@\nEdits activo: %@\nIguala ambos en Crane antes de abrir Edits.\n\n",
         self.igActiveCraneName, self.editsActiveCraneName];
    } else if (self.igActiveCraneName.length > 0 && self.editsActiveCraneName.length > 0) {
        [msg appendFormat:@"Crane alineado en: %@\n\n", self.igActiveCraneName];
    }

    if (pairedLines.count > 0) {
        [msg appendFormat:@"Vinculados en espejo (%lu):\n%@", (unsigned long)pairedLines.count, [pairedLines componentsJoinedByString:@"\n"]];
    } else {
        [msg appendString:@"Aún no hay contenedores emparejados.\nCrea en Crane un contenedor de Edits con el mismo nombre exacto que en Instagram."];
    }

    if (unpairedEdits.count > 0) {
        [msg appendFormat:@"\n\nContenedores de Edits sin par en Instagram:\n%@", [unpairedEdits componentsJoinedByString:@"\n"]];
    }

    UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"Espejo Edits ↔ Instagram" message:msg preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:@"Entendido" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:ac animated:YES completion:nil];
}

- (void)presentRebootGuardReport {
    NSDictionary *guard = [self rebootGuardStatusForUUID:nil];
    NSUInteger cnt = [guard[@"distinctCount"] unsignedIntegerValue];
    NSArray<NSString *> *lines = [guard[@"summaryLines"] isKindOfClass:[NSArray class]] ? guard[@"summaryLines"] : @[];

    NSMutableString *msg = [NSMutableString stringWithFormat:
        @"• Uptime físico real del iPhone: %@\n"
        @"• Piso Físico Real: ACTIVO (el arranque simulado nunca es más reciente que el arranque real)\n"
        @"• Reinicios simulados en 24h: %lu/%d contenedores\n\n",
        formatPhysicalUptimeSummary(), (unsigned long)cnt, REBOOT_GUARD_MAX_CONTAINERS];

    if (lines.count > 0) {
        [msg appendFormat:@"Contenedores rotados en las últimas 24h:\n%@", [lines componentsJoinedByString:@"\n"]];
    } else {
        [msg appendString:@"No hay reinicios simulados registrados en las últimas 24 horas."];
    }

    UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"Guardián de Reinicios (24h)"
                                                                message:msg
                                                         preferredStyle:UIAlertControllerStyleAlert];
    if (lines.count > 0) {
        [ac addAction:[UIAlertAction actionWithTitle:@"Reiniciar Contador" style:UIAlertActionStyleDestructive handler:^(UIAlertAction * _Nonnull action) {
            [self clearRebootGuardLog];
        }]];
    }
    [ac addAction:[UIAlertAction actionWithTitle:@"Entendido" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:ac animated:YES completion:nil];
}

- (void)performSafeClipboardAndAppClose {
    NSUInteger itemsCount = [UIPasteboard generalPasteboard].items.count;
    [UIPasteboard generalPasteboard].items = @[];

    __weak typeof(self) weakSelf = self;
    killAllManagedAppsAsync(^{
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) return;
        NSString *msg = [NSString stringWithFormat:
            @"• Portapapeles vaciado (%lu ítem(s) eliminados).\n"
            @"• Procesos cerrados: Instagram, Edits y Reddit.\n"
            @"• Tus sesiones y datos de Crane permanecen intactos.",
            (unsigned long)itemsCount];
        UIAlertController *done = [UIAlertController alertControllerWithTitle:@"Limpieza Segura Completada" message:msg preferredStyle:UIAlertControllerStyleAlert];
        [done addAction:[UIAlertAction actionWithTitle:@"Listo" style:UIAlertActionStyleDefault handler:nil]];
        [strongSelf presentViewController:done animated:YES completion:nil];
    });
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    triggerHaptic();

    if (indexPath.section == 1) {
        IGFarmAppContainersController *appVC = [[IGFarmAppContainersController alloc] init];
        appVC.parentRoot = self;
        if (indexPath.row == 0) {
            appVC.bundleID = BUNDLE_ID_INSTAGRAM;
            appVC.appTitle = @"Instagram + Edits";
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
            [self presentEditsMirrorReport];
        } else if (indexPath.row == 2) {
            NSArray<NSString *> *conflicts = scanAllContainerIPCollisions(self.state);
            NSString *title = conflicts.count > 0 ? @"Colisiones de IP Detectadas" : @"Sin Colisiones de IP";
            NSString *msg = conflicts.count > 0
                ? [NSString stringWithFormat:@"Estas cuentas comparten exactamente la misma IP última auditada:\n\n%@\n\nRota tu proxy en Shadowrocket antes de operar.", [conflicts componentsJoinedByString:@"\n"]]
                : @"Ningún contenedor auditado comparte IP exacta con otro. La auditoría también revisa subredes /24, ISP datacenter y saltos de país al sincronizar cada cuenta.";
            UIAlertController *ac = [UIAlertController alertControllerWithTitle:title message:msg preferredStyle:UIAlertControllerStyleAlert];
            [ac addAction:[UIAlertAction actionWithTitle:@"Entendido" style:UIAlertActionStyleDefault handler:nil]];
            [self presentViewController:ac animated:YES completion:nil];
        } else if (indexPath.row == 3) {
            [self presentRebootGuardReport];
        } else if (indexPath.row == 4) {
            NSString *msg =
                @"Cada capa cumple un rol sin pisarse:\n\n"
                @"1. Crane: Aísla datos, Keychain e IDFV por contenedor en Instagram, Edits y Reddit.\n\n"
                @"2. Choicy: Bloquea tweaks innecesarios (Allow: únicamente Crane e IGFarmShield).\n\n"
                @"3. Shadowrocket: Gestiona el túnel VPN/Proxy y el enrutamiento real de red.\n\n"
                @"4. IGFarmShield v2.5.1: Coherencia C/CF/ObjC + NSUserDefaults en idioma/zona horaria, Piso Físico Real en boottime/uptime, Guardián de Reinicios (3/24h), pasteboard dinámico por delta, arranque Fail-Closed y espejo Instagram ↔ Edits.";
            UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"Arquitectura de Blindaje" message:msg preferredStyle:UIAlertControllerStyleAlert];
            [ac addAction:[UIAlertAction actionWithTitle:@"Entendido" style:UIAlertActionStyleDefault handler:nil]];
            [self presentViewController:ac animated:YES completion:nil];
        }
        return;
    }

    if (indexPath.section == 3) {
        UIAlertController *confirm = [UIAlertController alertControllerWithTitle:@"Vaciar Portapapeles y Cerrar Apps"
                                                                         message:@"Se vaciará el portapapeles del sistema y se cerrarán Instagram, Edits y Reddit para cambiar de contenedor sin residuos."
                                                                  preferredStyle:UIAlertControllerStyleAlert];
        [confirm addAction:[UIAlertAction actionWithTitle:@"Cancelar" style:UIAlertActionStyleCancel handler:nil]];
        [confirm addAction:[UIAlertAction actionWithTitle:@"Ejecutar" style:UIAlertActionStyleDestructive handler:^(UIAlertAction * _Nonnull action) {
            [self performSafeClipboardAndAppClose];
        }]];
        [self presentViewController:confirm animated:YES completion:nil];
    }
}

@end

// ============================================================================
// 2. LISTA DE CONTENEDORES POR APLICACION
// ============================================================================
@implementation IGFarmAppContainersController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = self.appTitle;

    self.tableView = [[UITableView alloc] initWithFrame:self.view.bounds style:UITableViewStyleInsetGrouped];
    self.tableView.delegate = self;
    self.tableView.dataSource = self;
    self.tableView.rowHeight = UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight = 64.0;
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

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return 2;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    if (section == 0) return @"CONTROL DE LA APLICACIÓN";
    return [NSString stringWithFormat:@"CONTENEDORES DETECTADOS (%lu)", (unsigned long)self.containers.count];
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if (section == 1) {
        return [self.bundleID isEqualToString:BUNDLE_ID_INSTAGRAM]
            ? @"Los contenedores nuevos arrancan en pausa (Fail-Closed). Audita el proxy y enciéndelos aquí; los cambios se replican en espejo a su homónimo de Edits."
            : @"Los contenedores nuevos arrancan en pausa (Fail-Closed). Para crear o borrar contenedores físicamente hazlo desde Crane y desliza hacia abajo para actualizar.";
    }
    return nil;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if (section == 0) return 1;
    return MAX(1, self.containers.count);
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    BOOL masterOn = [self.parentRoot.state[@"masterEnabled"] boolValue];
    BOOL appOn = [self.parentRoot.state[self.appStateKey] boolValue];
    BOOL isIG = [self.bundleID isEqualToString:BUNDLE_ID_INSTAGRAM];

    if (indexPath.section == 0) {
        UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"AppMasterCell"];
        if (!cell) {
            cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"AppMasterCell"];
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
            cell.textLabel.numberOfLines = 0;
            cell.detailTextLabel.numberOfLines = 0;
        }
        cell.imageView.image = settingsBadgeIcon(@"power", (masterOn && appOn) ? [UIColor systemGreenColor] : [UIColor systemGrayColor]);
        cell.textLabel.font = [UIFont systemFontOfSize:15.5 weight:UIFontWeightSemibold];
        cell.textLabel.text = [NSString stringWithFormat:@"Proteger %@", self.appTitle];
        cell.detailTextLabel.textColor = [UIColor secondaryLabelColor];
        cell.detailTextLabel.text = !masterOn
            ? @"Enciende primero la Protección General."
            : (appOn ? @"Activo en las cuentas habilitadas abajo." : @"En pausa para esta aplicación.");

        UISwitch *sw = [cell.accessoryView isKindOfClass:[UISwitch class]] ? (UISwitch *)cell.accessoryView : [[UISwitch alloc] init];
        [sw removeTarget:nil action:NULL forControlEvents:UIControlEventAllEvents];
        sw.on = appOn;
        sw.enabled = masterOn;
        [sw addTarget:self action:@selector(toggleAppMaster:) forControlEvents:UIControlEventValueChanged];
        cell.accessoryView = sw;
        return cell;
    }

    if (self.containers.count == 0) {
        UITableViewCell *empty = [tableView dequeueReusableCellWithIdentifier:@"EmptyCell"];
        if (!empty) {
            empty = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"EmptyCell"];
            empty.selectionStyle = UITableViewCellSelectionStyleNone;
            empty.textLabel.numberOfLines = 0;
            empty.detailTextLabel.numberOfLines = 0;
        }
        empty.textLabel.text = @"Sin contenedores detectados";
        empty.detailTextLabel.textColor = [UIColor secondaryLabelColor];
        empty.detailTextLabel.text = @"Crea contenedores en Crane y desliza hacia abajo para sincronizar.";
        return empty;
    }

    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"ContainerRowCell"];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"ContainerRowCell"];
        cell.textLabel.numberOfLines = 0;
        cell.detailTextLabel.numberOfLines = 0;
    }

    NSDictionary *prof = self.containers[indexPath.row];
    NSString *uuid = prof[@"containerUUID"] ?: @"Default";
    NSString *craneID = prof[@"craneIdentifier"] ?: uuid;
    NSString *cName = prof[@"containerName"] ?: @"Default";
    BOOL contOn = [prof[@"enabled"] boolValue];
    BOOL effectiveOn = (masterOn && appOn && contOn);

    NSDictionary *activeMap = self.parentRoot.state[@"activeInCrane"];
    NSString *activeID = [activeMap[self.bundleID] isKindOfClass:[NSString class]] ? activeMap[self.bundleID] : @"";
    BOOL isCurrentInCrane = (activeID.length > 0 &&
                             ([activeID caseInsensitiveCompare:uuid] == NSOrderedSame ||
                              [activeID caseInsensitiveCompare:craneID] == NSOrderedSame ||
                              [activeID caseInsensitiveCompare:cName] == NSOrderedSame));
    BOOL hasEditsMirror = isIG && [self.parentRoot hasMirroredEditsForContainerName:cName];

    cell.imageView.image = settingsBadgeIcon(isCurrentInCrane ? @"checkmark.circle.fill" : @"shippingbox.fill",
                                             effectiveOn ? [UIColor systemBlueColor] : [UIColor systemGrayColor]);
    cell.textLabel.font = [UIFont systemFontOfSize:15.5 weight:UIFontWeightSemibold];

    NSMutableString *titleStr = [NSMutableString stringWithString:cName];
    if (isCurrentInCrane) [titleStr appendString:@" • Activo"];
    if (hasEditsMirror) [titleStr appendString:@" • Edits"];
    cell.textLabel.text = titleStr;

    NSString *tz = prof[@"timeZone"] ?: @"America/New_York";
    NSString *loc = prof[@"localeID"] ?: @"en_US";
    NSString *lastIP = prof[@"lastSyncedIP"] ?: @"Sin auditar";
    NSString *auditSt = prof[@"lastAuditStatus"] ?: @"PENDIENTE";

    if (effectiveOn) {
        if ([auditSt isEqualToString:@"RIESGO"]) {
            cell.detailTextLabel.textColor = [UIColor systemRedColor];
        } else if ([auditSt isEqualToString:@"ADVERTENCIA"]) {
            cell.detailTextLabel.textColor = [UIColor systemOrangeColor];
        } else {
            cell.detailTextLabel.textColor = [UIColor systemGreenColor];
        }
        cell.detailTextLabel.text = [NSString stringWithFormat:@"● %@ • %@ (%@)\nIP: %@", auditSt, tz, loc, lastIP];
    } else {
        cell.detailTextLabel.textColor = [UIColor secondaryLabelColor];
        cell.detailTextLabel.text = [NSString stringWithFormat:@"○ En pausa • %@ (%@)", tz, loc];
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

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.section != 1 || indexPath.row >= (NSInteger)self.containers.count) return;

    triggerHaptic();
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
// 3. DETALLE Y PERFIL DEL CONTENEDOR (AUDITORIA LOCAL + GUARDIAN 24H)
// ============================================================================
@implementation IGFarmContainerDetailController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.tableView = [[UITableView alloc] initWithFrame:self.view.bounds style:UITableViewStyleInsetGrouped];
    self.tableView.delegate = self;
    self.tableView.dataSource = self;
    self.tableView.rowHeight = UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight = 60.0;
    self.tableView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [self.view addSubview:self.tableView];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    NSMutableDictionary *fresh = [self.parentRoot profileForUUID:self.containerUUID];
    if (fresh) self.profile = fresh;
    self.title = self.profile[@"containerName"] ?: @"Contenedor";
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
    [self.parentRoot recordSimulatedRebootForProfile:self.profile];
    [self saveAndRestartApp];

    NSDictionary *updatedGuard = [self.parentRoot rebootGuardStatusForUUID:self.containerUUID];
    NSUInteger cnt = [updatedGuard[@"distinctCount"] unsignedIntegerValue];
    NSString *msg = [NSString stringWithFormat:
        @"• Nuevo BootUUID aplicado.\n"
        @"• Encendido simulado: %@\n"
        @"• Piso físico real: %@\n"
        @"• Guardián 24h: %lu/%d contenedores rotados.",
        formatBootUptimeSummary(self.profile),
        formatPhysicalUptimeSummary(),
        (unsigned long)cnt,
        REBOOT_GUARD_MAX_CONTAINERS];
    UIAlertController *done = [UIAlertController alertControllerWithTitle:@"Reinicio Simulado (Piso Seguro)"
                                                                  message:msg
                                                           preferredStyle:UIAlertControllerStyleAlert];
    [done addAction:[UIAlertAction actionWithTitle:@"Listo" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:done animated:YES completion:nil];
}

- (void)requestSimulatedRebootWithGuard {
    NSDictionary *guard = [self.parentRoot rebootGuardStatusForUUID:self.containerUUID];
    BOOL wouldExceed = [guard[@"wouldExceedLimit"] boolValue];
    NSUInteger distinctCount = [guard[@"distinctCount"] unsignedIntegerValue];
    NSArray<NSString *> *summaryLines = [guard[@"summaryLines"] isKindOfClass:[NSArray class]] ? guard[@"summaryLines"] : @[];

    if (wouldExceed) {
        NSString *listStr = summaryLines.count > 0 ? [summaryLines componentsJoinedByString:@"\n"] : @"• (Sin detalle)";
        NSString *msg = [NSString stringWithFormat:
            @"Ya rotaste el arranque en %lu contenedores distintos en las últimas 24h:\n\n%@\n\n"
            @"Uptime físico real del iPhone: %@.\n"
            @"Rotar demasiadas cuentas seguidas puede generar un patrón anómalo. "
            @"El Piso Físico Real evita contradicciones de reloj, pero conviene espaciar esta acción.",
            (unsigned long)distinctCount, listStr, formatPhysicalUptimeSummary()];

        UIAlertController *warn = [UIAlertController alertControllerWithTitle:@"Límite Preventivo (3/24h)"
                                                                      message:msg
                                                               preferredStyle:UIAlertControllerStyleAlert];
        [warn addAction:[UIAlertAction actionWithTitle:@"Cancelar (Recomendado)" style:UIAlertActionStyleCancel handler:nil]];
        [warn addAction:[UIAlertAction actionWithTitle:@"Rotar de Todos Modos" style:UIAlertActionStyleDestructive handler:^(UIAlertAction * _Nonnull action) {
            [self executeSimulatedRebootNow];
        }]];
        [self presentViewController:warn animated:YES completion:nil];
        return;
    }

    [self executeSimulatedRebootNow];
}

#pragma mark - UITableViewDataSource

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return 4;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    switch (section) {
        case 0: return @"1. CONTROL Y AUDITORÍA LOCAL";
        case 1: return @"2. MÓDULOS DE COHERENCIA PASIVA";
        case 2: return @"3. PERFIL ACTIVO (TOCA PARA COPIAR)";
        case 3: return @"4. ACCIONES DEL CONTENEDOR";
        default: return nil;
    }
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    switch (section) {
        case 0: return 4;
        case 1: return 4;
        case 2: return 4;
        case 3: return 2;
        default: return 0;
    }
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    BOOL contOn = [self.profile[@"enabled"] boolValue];
    BOOL isIG = [self.bundleID isEqualToString:BUNDLE_ID_INSTAGRAM];

    if (indexPath.section == 0 && indexPath.row == 0) {
        UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"DetailMainSwitch"];
        if (!cell) {
            cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"DetailMainSwitch"];
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
            cell.textLabel.numberOfLines = 0;
            cell.detailTextLabel.numberOfLines = 0;
        }
        cell.imageView.image = settingsBadgeIcon(@"ghost.custom", contOn ? [UIColor colorWithRed:0.10 green:0.15 blue:0.34 alpha:1.0] : [UIColor systemGrayColor]);
        cell.textLabel.font = [UIFont systemFontOfSize:15.5 weight:UIFontWeightSemibold];
        cell.textLabel.text = @"Proteger esta Cuenta";
        cell.detailTextLabel.textColor = contOn ? [UIColor systemGreenColor] : [UIColor secondaryLabelColor];
        cell.detailTextLabel.text = contOn ? @"Activo • Aplicando perfil pasivo al contenedor." : @"En pausa (Fail-Closed) • Audita el proxy antes de activar.";

        UISwitch *sw = [cell.accessoryView isKindOfClass:[UISwitch class]] ? (UISwitch *)cell.accessoryView : [[UISwitch alloc] init];
        [sw removeTarget:nil action:NULL forControlEvents:UIControlEventAllEvents];
        sw.on = contOn;
        sw.tag = 100;
        [sw addTarget:self action:@selector(toggleDetailSwitch:) forControlEvents:UIControlEventValueChanged];
        cell.accessoryView = sw;
        return cell;
    }

    if (indexPath.section == 0) {
        UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"DetailActionRow"];
        if (!cell) {
            cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"DetailActionRow"];
            cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
            cell.textLabel.numberOfLines = 0;
            cell.detailTextLabel.numberOfLines = 0;
        }
        cell.textLabel.font = [UIFont systemFontOfSize:15.0 weight:UIFontWeightSemibold];
        cell.detailTextLabel.textColor = [UIColor secondaryLabelColor];

        if (indexPath.row == 1) {
            cell.imageView.image = settingsBadgeIcon(@"checkmark.shield.fill", [UIColor systemBlueColor]);
            cell.textLabel.textColor = [UIColor systemBlueColor];
            cell.textLabel.text = @"Auditar Proxy y Sincronizar Región";
            NSString *st = self.profile[@"lastAuditStatus"] ?: @"PENDIENTE";
            NSInteger sc = [self.profile[@"lastAuditScore"] integerValue];
            cell.detailTextLabel.text = [st isEqualToString:@"PENDIENTE"]
                ? @"Verifica colisiones, datacenter y fija hora/idioma (requiere Shadowrocket)"
                : [NSString stringWithFormat:@"Último: %@ (%ld/100) • IP: %@", st, (long)sc, self.profile[@"lastSyncedIP"] ?: @"-"];
        } else if (indexPath.row == 2) {
            cell.imageView.image = settingsBadgeIcon(@"clock.fill", [UIColor systemTealColor]);
            cell.textLabel.textColor = [UIColor labelColor];
            cell.textLabel.text = @"Elegir Zona Horaria e Idioma Manual";
            cell.detailTextLabel.text = [NSString stringWithFormat:@"Actual: %@ (%@)", self.profile[@"timeZone"] ?: @"America/New_York", self.profile[@"localeID"] ?: @"en_US"];
        } else {
            NSArray *hist = [self.profile[@"ipHistory"] isKindOfClass:[NSArray class]] ? self.profile[@"ipHistory"] : @[];
            cell.imageView.image = settingsBadgeIcon(@"list.bullet.rectangle.portrait.fill", [UIColor systemIndigoColor]);
            cell.textLabel.textColor = [UIColor labelColor];
            cell.textLabel.text = [NSString stringWithFormat:@"Historial Local de IPs (%lu)", (unsigned long)hist.count];
            cell.detailTextLabel.text = hist.count > 0
                ? @"Revisa las últimas IPs auditadas en este contenedor o limpia el registro"
                : @"Aún no hay auditorías guardadas para esta cuenta";
        }
        return cell;
    }

    if (indexPath.section == 1) {
        UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"DetailModSwitch"];
        if (!cell) {
            cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"DetailModSwitch"];
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
            cell.textLabel.numberOfLines = 0;
            cell.detailTextLabel.numberOfLines = 0;
        }

        NSArray *icons = @[@"cpu", @"globe", @"battery.100", @"eye.slash.fill"];
        NSArray *colors = @[[UIColor systemPurpleColor], [UIColor systemTealColor], [UIColor systemGreenColor], [UIColor systemIndigoColor]];
        NSArray *titles = @[
            @"Arranque y Hostname (Piso Físico)",
            @"Zona Horaria e Idioma (C + CF + ObjC)",
            @"Batería y Sensores Orgánicos",
            @"Higiene de Entorno"
        ];
        NSArray *subtitles = @[
            @"Alinea BootSessionUUID, boottime, uptime y hostname respetando el arranque físico real.",
            @"Sincroniza TZ POSIX, CFTimeZone/NSTimeZone, CFLocale/NSLocale y NSUserDefaults.",
            @"Aísla batería (monitoring flag), volumen, brillo y pasteboardCount dinámico por delta.",
            @"Limpia variables DYLD/CRANE de NSProcessInfo y oculta el archivo local del tweak."
        ];
        NSArray *keys = @[@"spoofIDs", @"spoofLocation", @"spoofHardware", @"spoofSecurity"];

        cell.imageView.image = settingsBadgeIcon(icons[indexPath.row], colors[indexPath.row]);
        cell.textLabel.font = [UIFont systemFontOfSize:14.5 weight:UIFontWeightSemibold];
        cell.textLabel.text = titles[indexPath.row];
        cell.detailTextLabel.font = [UIFont systemFontOfSize:12.0];
        cell.detailTextLabel.textColor = [UIColor secondaryLabelColor];
        cell.detailTextLabel.text = subtitles[indexPath.row];

        UISwitch *sw = [cell.accessoryView isKindOfClass:[UISwitch class]] ? (UISwitch *)cell.accessoryView : [[UISwitch alloc] init];
        [sw removeTarget:nil action:NULL forControlEvents:UIControlEventAllEvents];
        NSString *k = keys[indexPath.row];
        sw.on = (self.profile[k] == nil) ? YES : [self.profile[k] boolValue];
        sw.enabled = contOn;
        sw.tag = 200 + indexPath.row;
        [sw addTarget:self action:@selector(toggleDetailSwitch:) forControlEvents:UIControlEventValueChanged];
        cell.accessoryView = sw;
        return cell;
    }

    if (indexPath.section == 2) {
        UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"DetailInfoCell"];
        if (!cell) {
            cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"DetailInfoCell"];
            cell.textLabel.numberOfLines = 0;
            cell.detailTextLabel.numberOfLines = 0;
            cell.textLabel.font = [UIFont systemFontOfSize:13.5 weight:UIFontWeightSemibold];
            cell.detailTextLabel.font = [UIFont monospacedSystemFontOfSize:11.5 weight:UIFontWeightRegular];
        }

        if (indexPath.row == 0) {
            NSString *cName = self.profile[@"containerName"] ?: @"Default";
            BOOL hasEdits = isIG && [self.parentRoot hasMirroredEditsForContainerName:cName];
            cell.textLabel.text = @"Contenedor Crane";
            cell.detailTextLabel.textColor = [UIColor secondaryLabelColor];
            if (isIG) {
                cell.detailTextLabel.text = [NSString stringWithFormat:@"Nombre: %@\nID:     %@\nIDFV:   Gestionado nativamente por Crane\nEdits:  %@",
                                             cName,
                                             self.profile[@"craneIdentifier"] ?: self.containerUUID,
                                             hasEdits ? @"Vinculado en espejo (mismo perfil)" : @"Sin contenedor homónimo en Crane"];
            } else {
                cell.detailTextLabel.text = [NSString stringWithFormat:@"Nombre: %@\nID:     %@\nIDFV:   Gestionado nativamente por Crane",
                                             cName,
                                             self.profile[@"craneIdentifier"] ?: self.containerUUID];
            }
        } else if (indexPath.row == 1) {
            BOOL on = [self isModOn:@"spoofIDs"];
            cell.textLabel.text = @"Arranque y Hostname";
            cell.detailTextLabel.textColor = on ? [UIColor systemGreenColor] : [UIColor secondaryLabelColor];
            cell.detailTextLabel.text = on
                ? [NSString stringWithFormat:@"BootUUID:  %@\nEncendido: %@\nFísico:    %@ (piso seguro)\nHostname:  iPhone / iPhone.local",
                   self.profile[@"bootSessionUUID"], formatBootUptimeSummary(self.profile), formatPhysicalUptimeSummary()]
                : [NSString stringWithFormat:@"En pausa (uptime real: %@)", formatPhysicalUptimeSummary()];
        } else if (indexPath.row == 2) {
            BOOL on = [self isModOn:@"spoofLocation"];
            cell.textLabel.text = @"Región y Última Auditoría";
            cell.detailTextLabel.textColor = on ? [UIColor systemGreenColor] : [UIColor secondaryLabelColor];
            cell.detailTextLabel.text = on
                ? [NSString stringWithFormat:@"Zona Horaria: %@\nIdioma:       %@\nUbicación:    %@\nÚltima IP:    %@ (%@)",
                   self.profile[@"timeZone"] ?: @"America/New_York",
                   self.profile[@"localeID"] ?: @"en_US",
                   self.profile[@"cityCountry"] ?: @"No anclado",
                   self.profile[@"lastSyncedIP"] ?: @"Sin auditar",
                   self.profile[@"ispName"] ?: @"-"]
                : [NSString stringWithFormat:@"En pausa (hora real: %@)", [[NSTimeZone localTimeZone] name]];
        } else {
            BOOL on = [self isModOn:@"spoofHardware"];
            int bat = (int)([self.profile[@"batteryLevel"] floatValue] * 100.0f);
            int vol = (int)([self.profile[@"audioVolume"] floatValue] * 100.0f);
            int bri = (int)([self.profile[@"brightness"] floatValue] * 100.0f);
            NSInteger pb = [self.profile[@"pasteboardCount"] integerValue];
            cell.textLabel.text = @"Sensores Base";
            cell.detailTextLabel.textColor = on ? [UIColor systemGreenColor] : [UIColor secondaryLabelColor];
            cell.detailTextLabel.text = on
                ? [NSString stringWithFormat:@"Batería: %d%% • Volumen: %d%%\nBrillo:  %d%% • Pasteboard base: %ld (+delta)", bat, vol, bri, (long)pb]
                : @"En pausa (sensores reales del equipo)";
        }
        return cell;
    }

    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"DetailQuickAction"];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"DetailQuickAction"];
        cell.textLabel.numberOfLines = 0;
        cell.detailTextLabel.numberOfLines = 0;
    }
    cell.textLabel.font = [UIFont systemFontOfSize:15.0 weight:UIFontWeightSemibold];
    cell.detailTextLabel.textColor = [UIColor secondaryLabelColor];

    if (indexPath.row == 0) {
        cell.imageView.image = settingsBadgeIcon(@"bolt.batteryblock.fill", [UIColor systemBlueColor]);
        cell.textLabel.textColor = [UIColor systemBlueColor];
        cell.textLabel.text = @"Variar Batería y Sensores";
        cell.detailTextLabel.text = @"Genera nuevos valores base sin tocar BootUUID ni región.";
    } else {
        NSDictionary *guard = [self.parentRoot rebootGuardStatusForUUID:self.containerUUID];
        NSUInteger cnt = [guard[@"distinctCount"] unsignedIntegerValue];
        BOOL warnLimit = [guard[@"wouldExceedLimit"] boolValue];
        cell.imageView.image = settingsBadgeIcon(@"arrow.clockwise.circle.fill", warnLimit ? [UIColor systemRedColor] : [UIColor systemOrangeColor]);
        cell.textLabel.textColor = warnLimit ? [UIColor systemRedColor] : [UIColor systemOrangeColor];
        cell.textLabel.text = @"Simular Reinicio del Teléfono";
        cell.detailTextLabel.text = warnLimit
            ? [NSString stringWithFormat:@"Límite preventivo alcanzado (%lu/%d en 24h) — Pedirá confirmación", (unsigned long)cnt, REBOOT_GUARD_MAX_CONTAINERS]
            : [NSString stringWithFormat:@"Rota BootUUID respetando piso físico • Guardián 24h: %lu/%d", (unsigned long)cnt, REBOOT_GUARD_MAX_CONTAINERS];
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

    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"Zona Horaria e Idioma"
                                                                   message:@"Selecciona un perfil regional para este contenedor."
                                                            preferredStyle:UIAlertControllerStyleActionSheet];

    for (NSArray<NSString *> *preset in presets) {
        [sheet addAction:[UIAlertAction actionWithTitle:preset[0] style:UIAlertActionStyleDefault handler:^(UIAlertAction * _Nonnull action) {
            [self applyManualRegionTZ:preset[1] locale:preset[2] country:preset[3] label:[NSString stringWithFormat:@"Manual (%@)", preset[0]]];
        }]];
    }

    [sheet addAction:[UIAlertAction actionWithTitle:@"Escribir manualmente..." style:UIAlertActionStyleDefault handler:^(UIAlertAction * _Nonnull action) {
        UIAlertController *prompt = [UIAlertController alertControllerWithTitle:@"Región Personalizada"
                                                                        message:@"Ejemplo: America/New_York y en_US"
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
                [self applyManualRegionTZ:tzIn locale:cleanLoc country:cc label:@"Manual personalizado"];
            } else {
                UIAlertController *err = [UIAlertController alertControllerWithTitle:@"Zona Horaria Inválida"
                                                                             message:@"Usa un identificador IANA válido, por ejemplo America/New_York o Europe/Madrid."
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
    self.profile[@"cityCountry"] = [NSString stringWithFormat:@"%@, %@ (%@)", city, region, cc];
    self.profile[@"timeZone"] = tz;
    self.profile[@"localeID"] = localeID;
    appendLocalIPHistory(self.profile, parsed, audit);

    [self saveAndRestartApp];
}

- (void)runLocalProxyAuditAndSync {
    NSString *tIf = nil;
    NSString *tIP = nil;
    if (!detectLiveProxyTunnel(&tIf, &tIP)) {
        UIAlertController *blocked = [UIAlertController alertControllerWithTitle:@"Túnel Proxy No Detectado"
                                                                         message:@"Enciende Shadowrocket antes de auditar para evitar exponer o anclar tu IP residencial real."
                                                                  preferredStyle:UIAlertControllerStyleAlert];
        [blocked addAction:[UIAlertAction actionWithTitle:@"Entendido" style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:blocked animated:YES completion:nil];
        return;
    }

    NSArray *httpsEndpoints = @[
        @"https://ipwho.is/",
        @"https://ipinfo.io/json",
        @"https://ipapi.co/json/",
        @"https://freeipapi.com/api/json"
    ];

    __weak typeof(self) weakSelf = self;
    fetchLiveGeoFromHTTPS(httpsEndpoints, 0, ^(NSDictionary *parsed, NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (!strongSelf) return;

            if (!parsed || error) {
                UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"Error de Conexión"
                                                                            message:@"No se pudo consultar la IP a través del túnel. Verifica que tu proxy en Shadowrocket tenga salida a internet."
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
            NSString *cc = parsed[@"cc"];
            NSString *city = parsed[@"city"];
            NSString *region = parsed[@"region"];
            NSString *tz = parsed[@"tz"];
            NSString *localeID = localeForCountryCode(cc);

            NSMutableString *report = [NSMutableString stringWithFormat:
                @"• Estado: %@ (%ld/100)\n"
                @"• Túnel: %@\n"
                @"• IP: %@\n"
                @"• ISP: %@\n"
                @"• Ubicación: %@, %@ (%@)\n"
                @"• Región: %@ (%@)",
                status, (long)score, tIf, ip, isp, city, region, cc, tz, localeID];

            if (warnings.count > 0) {
                [report appendFormat:@"\n\nAlertas detectadas:\n• %@", [warnings componentsJoinedByString:@"\n• "]];
            }
            if (![strongSelf.profile[@"enabled"] boolValue]) {
                [report appendString:@"\n\nNota: esta cuenta sigue en pausa (Fail-Closed). Activa \"Proteger esta Cuenta\" cuando estés listo."];
            }

            if (score < 80) {
                UIAlertController *warnAlert = [UIAlertController alertControllerWithTitle:[NSString stringWithFormat:@"Auditoría Local: %@", status]
                                                                                   message:report
                                                                            preferredStyle:UIAlertControllerStyleAlert];
                [warnAlert addAction:[UIAlertAction actionWithTitle:@"Cancelar (Rotar Proxy)" style:UIAlertActionStyleCancel handler:nil]];
                [warnAlert addAction:[UIAlertAction actionWithTitle:@"Guardar de Todos Modos" style:UIAlertActionStyleDestructive handler:^(UIAlertAction * _Nonnull action) {
                    [strongSelf commitAuditGeo:parsed audit:audit];
                }]];
                [strongSelf presentViewController:warnAlert animated:YES completion:nil];
            } else {
                [strongSelf commitAuditGeo:parsed audit:audit];
                UIAlertController *okAlert = [UIAlertController alertControllerWithTitle:@"Auditoría Local: LIMPIA"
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
        UIAlertController *empty = [UIAlertController alertControllerWithTitle:@"Historial Local Vacío"
                                                                       message:@"Usa \"Auditar Proxy y Sincronizar Región\" para registrar las IPs de esta cuenta."
                                                                preferredStyle:UIAlertControllerStyleAlert];
        [empty addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:empty animated:YES completion:nil];
        return;
    }

    NSMutableArray<NSString *> *lines = [NSMutableArray array];
    for (NSDictionary *h in hist) {
        if (![h isKindOfClass:[NSDictionary class]]) continue;
        [lines addObject:[NSString stringWithFormat:@"[%@] %@ (%@) • %@ (%@)",
                          h[@"date"] ?: @"-",
                          h[@"ip"] ?: @"-",
                          h[@"cc"] ?: @"-",
                          h[@"status"] ?: @"-",
                          h[@"isp"] ?: @"-"]];
    }
    NSString *fullLog = [lines componentsJoinedByString:@"\n"];

    UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"Historial Local de IPs"
                                                                message:fullLog
                                                         preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:@"Copiar Todo" style:UIAlertActionStyleDefault handler:^(UIAlertAction * _Nonnull action) {
        [UIPasteboard generalPasteboard].string = fullLog;
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:@"Limpiar Historial" style:UIAlertActionStyleDestructive handler:^(UIAlertAction * _Nonnull action) {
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

    if (indexPath.section == 0) {
        if (indexPath.row == 1) [self runLocalProxyAuditAndSync];
        else if (indexPath.row == 2) [self presentManualRegionPicker];
        else if (indexPath.row == 3) [self presentLocalIPHistory];
        return;
    }

    if (indexPath.section == 2) {
        UITableViewCell *cell = [tableView cellForRowAtIndexPath:indexPath];
        if (cell.detailTextLabel.text.length > 0) {
            [UIPasteboard generalPasteboard].string = cell.detailTextLabel.text;
            UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"Copiado"
                                                                        message:cell.detailTextLabel.text
                                                                 preferredStyle:UIAlertControllerStyleAlert];
            [ac addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
            [self presentViewController:ac animated:YES completion:nil];
        }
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
