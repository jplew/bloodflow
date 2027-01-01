#import "Desktop.h"

// Debug files live outside SQLite so purging large audio files returns space
// to the filesystem. Only touch the UUID.wav and UUID.json files we own.
static const NSUInteger byteLimit = 100000000;
static const NSTimeInterval lifetime = 7 * 24 * 3600;

@implementation DebugArchive {
    NSURL *_folder;
    dispatch_queue_t _queue;
    NSTimer *_timer;
}
- (instancetype)initAt:(NSURL *)folder {
    if (!(self = [super init]))
        return nil;
    _folder = [folder URLByAppendingPathComponent:@"DebugRecordings" isDirectory:YES];
    _queue = dispatch_queue_create("bloodflow.debug-recordings", DISPATCH_QUEUE_SERIAL);
    __weak DebugArchive *weak = self;
    _timer = [NSTimer scheduledTimerWithTimeInterval:3600 repeats:YES block:^(NSTimer *timer) {
        [weak prune];
    }];
    [self prune];
    return self;
}
- (void)dealloc {
    [_timer invalidate];
}
- (NSURL *)file:(NSString *)uid ext:(NSString *)ext {
    return [_folder URLByAppendingPathComponent:[uid stringByAppendingPathExtension:ext]];
}
- (NSURL *)recording:(NSString *)uid {
    if (![[NSUUID alloc] initWithUUIDString:uid])
        return nil;
    NSURL *url = [self file:uid ext:@"wav"];
    return [NSFileManager.defaultManager fileExistsAtPath:url.path] ? url : nil;
}
- (BOOL)deletePair:(NSString *)uid {
    NSFileManager *fm = NSFileManager.defaultManager;
    BOOL ok = YES;
    for (NSString *ext in @[@"wav", @"json"]) {
        NSURL *url = [self file:uid ext:ext];
        if ([fm fileExistsAtPath:url.path] && ![fm removeItemAtURL:url error:NULL])
            ok = NO;
    }
    return ok;
}
// Confined to _queue. Count metadata too, drop incomplete pairs after a crash,
// and reserve room before writing any new take.
- (BOOL)trimTo:(NSUInteger)limit {
    NSFileManager *fm = NSFileManager.defaultManager;
    if (![fm fileExistsAtPath:_folder.path])
        return YES;
    NSArray *files = [fm contentsOfDirectoryAtPath:_folder.path error:NULL];
    if (!files)
        return NO;
    NSMutableSet *ids = [NSMutableSet set];
    for (NSString *name in files) {
        NSString *uid = name.stringByDeletingPathExtension;
        if (([name.pathExtension isEqual:@"wav"] || [name.pathExtension isEqual:@"json"]) &&
            [[NSUUID alloc] initWithUUIDString:uid])
            [ids addObject:uid];
    }
    NSMutableDictionary *dates = [NSMutableDictionary dictionary];
    NSMutableDictionary *sizes = [NSMutableDictionary dictionary];
    NSUInteger total = 0;
    for (NSString *uid in ids) {
        NSDictionary *wav = [fm attributesOfItemAtPath:[self file:uid ext:@"wav"].path error:NULL];
        NSDictionary *json = [fm attributesOfItemAtPath:[self file:uid ext:@"json"].path error:NULL];
        if (!wav.fileSize || !json.fileSize || -wav.fileModificationDate.timeIntervalSinceNow >= lifetime) {
            if (![self deletePair:uid])
                return NO;
            continue;
        }
        dates[uid] = wav.fileModificationDate;
        sizes[uid] = @(wav.fileSize + json.fileSize);
        total += [sizes[uid] unsignedIntegerValue];
    }
    for (NSString *uid in [dates keysSortedByValueUsingSelector:@selector(compare:)]) {
        if (total <= limit)
            break;
        if (![self deletePair:uid])
            return NO;
        total -= [sizes[uid] unsignedIntegerValue];
    }
    return YES;
}
- (void)notify:(BOOL)ok {
    mainAsync({
        if (history.debugArchive == self) {
            if (!ok)
                history.warning = @"Debug recording unavailable. Check storage and permissions.";
            reloadWindows();
        }
    });
}
- (void)prune {
    dispatch_async(_queue, ^{ [self notify:[self trimTo:byteLimit]]; });
}
- (void)remove:(NSString *)uid {
    if (uid && ![[NSUUID alloc] initWithUUIDString:uid])
        return;
    dispatch_async(_queue, ^{ [self notify:uid ? [self deletePair:uid] : [self trimTo:0]]; });
}
- (void)flush {
    dispatch_sync(_queue, ^{});
}
- (void)save:(NSString *)uid pcm:(NSData *)pcm trace:(NSDictionary *)trace {
    if (!pcm.length || pcm.length % 2 || ![[NSUUID alloc] initWithUUIDString:uid])
        return;
    dispatch_async(_queue, ^{
        @autoreleasepool {
            NSData *json = [NSJSONSerialization dataWithJSONObject:trace options:NSJSONWritingPrettyPrinted
                                                             error:NULL];
            NSUInteger size = 44 + pcm.length + json.length;
            NSFileManager *fm = NSFileManager.defaultManager;
            if (!json || size > byteLimit ||
                ![fm createDirectoryAtURL:self->_folder withIntermediateDirectories:YES
                                attributes:@{NSFilePosixPermissions:@0700} error:NULL] ||
                ![self->_folder setResourceValue:@YES forKey:NSURLIsExcludedFromBackupKey error:NULL] ||
                ![self trimTo:byteLimit - size]) {
                [self notify:NO];
                return;
            }
            // Little-endian PCM WAV, mono 16 kHz signed 16-bit, identical to recovery PCM.
            uint32_t n = (uint32_t)pcm.length;
            uint8_t header[44] = "RIFF\0\0\0\0WAVEfmt \x10\0\0\0\1\0\1\0"
                                 "\x80\x3e\0\0\0\x7d\0\0\2\0\x10\0data\0\0\0\0";
            uint32_t riff = 36 + n;
            memcpy(header + 4, &riff, sizeof(riff));
            memcpy(header + 40, &n, sizeof(n));
            NSURL *wav = [self file:uid ext:@"wav"];
            BOOL ok = [fm createFileAtPath:wav.path contents:[NSData dataWithBytes:header length:44]
                                attributes:@{NSFilePosixPermissions:@0600}];
            NSFileHandle *file = ok ? [NSFileHandle fileHandleForWritingToURL:wav error:NULL] : nil;
            ok = [file seekToEndReturningOffset:NULL error:NULL] && [file writeData:pcm error:NULL];
            ok = [file closeAndReturnError:NULL] && ok &&
                 [json writeToURL:[self file:uid ext:@"json"] options:NSDataWritingAtomic error:NULL];
            if (!ok)
                [self deletePair:uid];
            [self notify:ok];
        }
    });
}
@end
