#import "Desktop.h"
#import <fcntl.h>
#import <unistd.h>
#import <errno.h>

// One warm MLX worker. Only the main thread changes worker or request state.
// A reply belongs to both a particular process and a particular request.
static NSTask *worker;
static BOOL ready, pendingPreview;
static NSString *status;
static int64_t sequence;
static void (^pending)(NSString *);

NSString *cleanupStatus(void) {
    return status ?: @"Off";
}
static void updateStatus(NSString *value) {
    status = value;
    reloadWindows();
}
static void complete(NSString *text) {
    void (^reply)(NSString *) = pending;
    pending = nil;
    if (reply)
        reply(text);
}
static void stopWorker(NSString *reason) {
    NSTask *old = worker;
    worker = nil;
    ready = NO;
    if (old.running)
        [old terminate];
    complete(nil);
    updateStatus(reason);
}
void cancelCleanup(void) {
    if (pending) {
        pending = nil;
        stopWorker(@"Waiting for next recording");
    }
}
void shutdownCleanup(void) {
    pending = nil;
    stopWorker(@"Off");
}

static void receive(NSTask *source, NSData *data) {
    if (source != worker)
        return;
    NSDictionary *message = [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL];
    if (![message isKindOfClass:NSDictionary.class]) {
        stopWorker(@"Unavailable · using original");
        return;
    }
    if (!ready && [message[@"ready"] isEqual:@YES]) {
        ready = YES;
        updateStatus(@"Ready · on device");
    } else if (pending && [message[@"id"] isEqual:@(sequence)]) {
        id text = message[@"text"];
        complete([text isKindOfClass:NSString.class] && [text length] ? text : nil);
    }
}

// Read one JSON line at a time off the main thread, including split pipe reads.
static void readWorker(NSTask *source, NSFileHandle *handle) {
    NSMutableData *line = [NSMutableData data];
    for (;;) {
        @autoreleasepool {
            uint8_t bytes[8192];
            ssize_t n = read(handle.fileDescriptor, bytes, sizeof(bytes));
            if (n < 0 && errno == EINTR)
                continue;
            if (n <= 0)
                break;
            for (NSUInteger i = 0, start = 0; i < (NSUInteger)n; i++) {
                BOOL end = bytes[i] == '\n';
                if (!end && i + 1 != (NSUInteger)n)
                    continue;
                NSUInteger length = (end ? i : i + 1) - start;
                [line appendBytes:bytes + start length:length];
                if (line.length > 262144)
                    return;
                if (end) {
                    NSData *frame = [line copy];
                    mainAsync(receive(source, frame));
                    line.length = 0;
                }
                start = i + 1;
            }
        }
    }
}

void configureCleanup(void) {
    if (![prefs boolForKey:@"veduEnabled"]) {
        if (worker || status)
            stopWorker(@"Off");
        return;
    }
    if (worker)
        return;
    NSURL *root = [[NSFileManager.defaultManager URLsForDirectory:NSApplicationSupportDirectory
                                                       inDomains:NSUserDomainMask].firstObject
        URLByAppendingPathComponent:@"Bloodflow/Vedu"];
    NSURL *python = [root URLByAppendingPathComponent:@"runtime/bin/python"];
    NSURL *model = [root URLByAppendingPathComponent:@"vedu-scribe-0.8b"];
    NSString *script = [NSBundle.mainBundle pathForResource:@"vedu" ofType:@"py"];
    if (!script || ![NSFileManager.defaultManager isExecutableFileAtPath:python.path] ||
        ![NSFileManager.defaultManager fileExistsAtPath:[model.path stringByAppendingPathComponent:@"model.safetensors"]]) {
        updateStatus(@"Run scripts/install-vedu.sh");
        return;
    }
    NSTask *task = [NSTask new];
    task.executableURL = python;
    task.arguments = @[ @"-I", @"-u", script, model.path ];
    task.currentDirectoryURL = root;
    NSPipe *input = [NSPipe pipe], *output = [NSPipe pipe];
    task.standardInput = input;
    task.standardOutput = output;
    task.standardError = NSFileHandle.fileHandleWithNullDevice;
    fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1);
    if (![task launchAndReturnError:NULL]) {
        updateStatus(@"Unavailable · using original");
        return;
    }
    worker = task;
    updateStatus(@"Loading · using original");
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        readWorker(task, output.fileHandleForReading);
        mainAsync(if (worker == task) stopWorker(@"Unavailable · using original"));
    });
    after(45, if (worker == task && !ready) stopWorker(@"Startup timed out"));
}

static void submit(NSString *text, NSTimeInterval seconds, BOOL preview, void (^reply)(NSString *)) {
    // The worker reads in order. Give the final pass its own ID and deadline
    // even if a short preview is still running. Its stale reply is ignored.
    if (!preview && pendingPreview)
        pending = nil;
    if (!ready || pending || ![prefs boolForKey:@"veduEnabled"] || text.length > 12000) {
        reply(nil);
        return;
    }
    int64_t request = ++sequence;
    NSTask *task = worker;
    NSDictionary *message = @{@"id": @(request), @"text": text};
    NSMutableData *data = [[NSJSONSerialization dataWithJSONObject:message options:0 error:NULL] mutableCopy];
    [data appendBytes:"\n" length:1];
    pendingPreview = preview;
    pending = [reply copy];
    NSFileHandle *writer = [task.standardInput fileHandleForWriting];
    static dispatch_queue_t writes;
    if (!writes)
        writes = dispatch_queue_create("bloodflow.vedu.write", DISPATCH_QUEUE_SERIAL);
    dispatch_async(writes, ^{
        if (![writer writeData:data error:NULL])
            mainAsync(if (worker == task) stopWorker(@"Unavailable · using original"));
    });
    after(seconds, if (worker == task && pending && request == sequence)
        stopWorker(@"Timed out · using original"));
}

void cleanTranscript(NSString *text, NSTimeInterval seconds, void (^reply)(NSString *)) {
    submit(text, seconds, NO, reply);
}
BOOL cleanPreview(NSString *text, void (^reply)(NSString *)) {
    if (!ready || pending || ![prefs boolForKey:@"veduEnabled"])
        return NO;
    submit(text, 2, YES, reply);
    return YES;
}
