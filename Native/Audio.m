#import "Desktop.h"
#import "tinyasr.h"
#import <Accelerate/Accelerate.h>
#import <mach/mach_time.h>

static tinyasr_models *load(void) {
    NSString *dir = NSBundle.mainBundle.resourcePath;
    char error[512] = {0};
    tinyasr_models *m =
        tinyasr_load_file([dir stringByAppendingPathComponent:@"english.tzf"].fileSystemRepresentation,
                          [dir stringByAppendingPathComponent:@"silero_vad.onnx"].fileSystemRepresentation,
                          error, sizeof error);
    if (!m)
        return NULL;
    if (!tinyasr_set_para_file(m,
                               [dir stringByAppendingPathComponent:@"tinypar.tpar"].fileSystemRepresentation,
                               error, sizeof error)) {
        tinyasr_free(m);
        return NULL;
    }
    tinyasr_set_threads(m, 4);
    return m;
}

// Per-stream buffers are confined to the decoder queue, including final flush.
@interface Stream : NSObject
@property NSMutableData *pcm;
@property NSString *text;
- (instancetype)initWithModel:(tinyasr_models *)model format:(AVAudioFormat *)format;
- (BOOL)push:(AVAudioPCMBuffer *)input;
- (NSString *)finish;
@end
@implementation Stream {
    tinyasr_session *_session;
    AVAudioConverter *_converter;
    AVAudioPCMBuffer *_output;
    core_Transcript _state;
    NSMutableData *_bytes;
}
- (instancetype)initWithModel:(tinyasr_models *)model format:(AVAudioFormat *)format {
    if (!(self = [super init]) || !model)
        return nil;
    char error[512] = {0};
    _session = tinyasr_session_new(model, "en", NULL, 4, 0, error, sizeof error);
    if (!_session)
        return nil;
    AVAudioFormat *target = [[AVAudioFormat alloc] initStandardFormatWithSampleRate:16000 channels:1];
    _converter = [[AVAudioConverter alloc] initFromFormat:format toFormat:target];
    _output = [[AVAudioPCMBuffer alloc] initWithPCMFormat:target frameCapacity:2048];
    _bytes = [NSMutableData dataWithLength:512];
    _text = @"";
    return _converter && _output ? self : nil;
}
- (void)dealloc {
    if (_session)
        tinyasr_session_free(_session);
}
- (BOOL)accept:(const char *)json {
    if (!json)
        return NO;
    if (!strcmp(json, "[]"))
        return YES;
    size_t n = strlen(json), needed = _state.committed + n;
    if (needed > _bytes.length)
        _bytes.length = MAX(needed, 2 * _bytes.length);
    if (!bf_apply(&_state, (const uint8_t *)json, n, _bytes.mutableBytes, _bytes.length))
        return NO;
    _text = [[NSString alloc] initWithBytes:_bytes.bytes length:_state.visible encoding:NSUTF8StringEncoding];
    return _text != nil;
}
- (BOOL)push:(AVAudioPCMBuffer *)input {
    __block BOOL available = input != nil;
    for (;;) {
        NSError *error = nil;
        AVAudioConverterOutputStatus status =
            [_converter convertToBuffer:_output
                                  error:&error
                     withInputFromBlock:^AVAudioBuffer *(AVAudioPacketCount count,
                                                         AVAudioConverterInputStatus *state) {
                         if (available) {
                             available = NO;
                             *state = AVAudioConverterInputStatus_HaveData;
                             return input;
                         }
                         *state = input ? AVAudioConverterInputStatus_NoDataNow
                                        : AVAudioConverterInputStatus_EndOfStream;
                         return nil;
                     }];
        if (error || status == AVAudioConverterOutputStatus_Error)
            return NO;
        int n = _output.frameLength;
        if (!n)
            return YES;
        float *p = _output.floatChannelData[0];
        if (_pcm) {
            int16_t raw[2048];
            for (int i = 0; i < n; i++)
                raw[i] = fmaxf(-1, fminf(1, p[i])) * 32767;
            [_pcm appendBytes:raw length:n * sizeof(int16_t)];
        }
        if (![self accept:tinyasr_session_push(_session, p, n)])
            return NO;
        if (status != AVAudioConverterOutputStatus_HaveData)
            return YES;
    }
}
- (NSString *)finish {
    if (![self push:nil] || ![self accept:tinyasr_session_finish(_session)])
        return nil;
    return [[[NSString alloc] initWithBytes:_bytes.bytes
                                     length:_state.committed
                                   encoding:NSUTF8StringEncoding]
        stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
}
@end

NSString *decodePCM(NSData *data) {
    if (!data.length || data.length % 2)
        return nil;
    tinyasr_models *m = load();
    if (!m)
        return nil;
    AVAudioFormat *format = [[AVAudioFormat alloc] initStandardFormatWithSampleRate:16000 channels:1];
    Stream *s = [[Stream alloc] initWithModel:m format:format];
    AVAudioPCMBuffer *buf = [[AVAudioPCMBuffer alloc] initWithPCMFormat:format frameCapacity:2048];
    const int16_t *pcm = data.bytes;
    for (NSUInteger i = 0; i < data.length / 2 && s; i += 2048) {
        buf.frameLength = MIN(2048, data.length / 2 - i);
        for (int j = 0; j < buf.frameLength; j++)
            buf.floatChannelData[0][j] = pcm[i + j] / 32767.f;
        if (![s push:buf])
            s = nil;
    }
    NSString *text = [s finish];
    s = nil;
    tinyasr_free(m);
    return text;
}

int transcribe(NSString *path) {
    AVAudioFile *file = [[AVAudioFile alloc] initForReading:[NSURL fileURLWithPath:path] error:nil];
    if (!file)
        return 1;
    tinyasr_models *m = load();
    if (!m)
        return 1;
    Stream *s = [[Stream alloc] initWithModel:m format:file.processingFormat];
    AVAudioPCMBuffer *buf = [[AVAudioPCMBuffer alloc] initWithPCMFormat:file.processingFormat
                                                          frameCapacity:2048];
    NSString *previous = @"";
    while (s && file.framePosition < file.length) {
        if (![file readIntoBuffer:buf error:nil] || !buf.frameLength || ![s push:buf]) {
            s = nil;
            break;
        }
        if (![previous isEqual:s.text]) {
            printf("%.2f s  %s\n", file.framePosition / file.processingFormat.sampleRate, s.text.UTF8String);
            previous = s.text;
        }
    }
    NSString *text = [s finish];
    s = nil;
    tinyasr_free(m);
    if (!text)
        return 1;
    printf("Final: %s\n", text.UTF8String);
    return 0;
}

// A tap can arrive after Fn with samples that were still buffered at Fn.
// Host time is the start of the first frame, in the same clock as mach_absolute_time.
AVAudioFrameCount framesBeforeStop(AVAudioFrameCount frames, double rate, AVAudioTime *time, uint64_t stop) {
    if (!stop)
        return frames;
    if (!time.hostTimeValid || time.hostTime >= stop)
        return 0;
    double seconds = [AVAudioTime secondsForHostTime:stop - time.hostTime];
    return (AVAudioFrameCount)MIN(frames, floor(seconds * rate));
}

@implementation Audio {
    uint64_t _stopTime; // Decoder queue only
    void (^_pendingFinish)(NSData *, NSString *); // Main thread only
    AVAudioEngine *_engine;
    dispatch_queue_t _queue;
    tinyasr_models *_model;
    Stream *_stream;
    NSMutableData *_take; // Retain the take across a stop followed immediately by Esc.
    int64_t _active;
    BOOL _tapped;
    int64_t _recordingTicket;
    id _observer;
}
- (instancetype)init {
    if ((self = [super init])) {
        _engine = [AVAudioEngine new];
        _queue = dispatch_queue_create(
            "bloodflow.decoder",
            dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INITIATED, 0));
    }
    return self;
}
- (void)warm {
    dispatch_async(_queue, ^{
        if (!self->_model)
            self->_model = load();
    });
}
- (void)dealloc {
    _stream = nil;
    if (_model)
        tinyasr_free(_model);
}
- (BOOL)start:(int64_t)ticket {
    AVAudioInputNode *node = _engine.inputNode;
    AVAudioFormat *format = [node outputFormatForBus:0];
    if (!format.channelCount || !format.sampleRate || format.isInterleaved ||
        format.commonFormat != AVAudioPCMFormatFloat32)
        return NO;
    _recordingTicket = ticket;
    _take = [NSMutableData data];
    __block BOOL ready = NO;
    dispatch_sync(_queue, ^{
        if (!self->_model)
            self->_model = load();
        self->_stream = [[Stream alloc] initWithModel:self->_model format:format];
        self->_stream.pcm = self->_take;
        self->_stopTime = 0;
        self->_active = ticket;
        ready = self->_stream != nil;
    });
    if (!ready)
        return NO;
    __weak Audio *weak = self;
    [node installTapOnBus:0
               bufferSize:1024
                   format:format
                    block:^(AVAudioPCMBuffer *input, AVAudioTime *time) {
                        Audio *a = weak;
                        if (!a || !input.frameLength)
                            return;
                        AVAudioPCMBuffer *copy =
                            [[AVAudioPCMBuffer alloc] initWithPCMFormat:format
                                                          frameCapacity:input.frameLength];
                        if (!copy)
                            return;
                        copy.frameLength = input.frameLength;
                        for (int c = 0; c < format.channelCount; c++)
                            memcpy(copy.floatChannelData[c], input.floatChannelData[c],
                                   input.frameLength * sizeof(float));
                        dispatch_async(a->_queue, ^{
                            @autoreleasepool {
                                if (a->_active != ticket || !a->_stream)
                                    return;
                                if (a->_stopTime) {
                                    AVAudioFrameCount keep = framesBeforeStop(copy.frameLength, format.sampleRate,
                                                                            time, a->_stopTime);
                                    if (keep < copy.frameLength)
                                        mainAsync([a finishBufferedTake:ticket]);
                                    if (!keep)
                                        return;
                                    copy.frameLength = keep;
                                }
                                float rms = 0;
                                vDSP_rmsqv(copy.floatChannelData[0], 1, &rms, copy.frameLength);
                                double level = fmin(1, fmax(0, (20 * log10(fmax(rms, .00001)) + 60) / 50));
                                if (![a->_stream push:copy]) {
                                    a->_active = 0;
                                    mainAsync(post(Input(Error), ticket, @"Recognition failed", 0));
                                    return;
                                }
                                NSString *text = a->_stream.text;
                                mainAsync(post(Input(Preview), ticket, text, level));
                            }
                        });
                    }];
    _tapped = YES;
    if (![_engine startAndReturnError:nil])
        return NO;
    _observer = [NSNotificationCenter.defaultCenter
        addObserverForName:AVAudioEngineConfigurationChangeNotification
                    object:_engine
                     queue:NSOperationQueue.mainQueue
                usingBlock:^(NSNotification *n) {
                    post(Input(Error), ticket, @"Audio device changed", 0);
                }];
    return YES;
}
- (void)finishBufferedTake:(int64_t)ticket {
    if (!_pendingFinish || ticket != _recordingTicket)
        return;
    void (^reply)(NSData *, NSString *) = _pendingFinish;
    _pendingFinish = nil;
    [self drain:reply finish:YES];
}
- (void)stop:(void (^)(NSData *, NSString *))completion finish:(BOOL)finish {
    _pendingFinish = nil;
    if (finish && _tapped && completion) {
        uint64_t stop = mach_absolute_time();
        int64_t ticket = _recordingTicket;
        _pendingFinish = [completion copy];
        dispatch_async(_queue, ^{ self->_stopTime = stop; });
        // Don't hang on a disconnected device. A normal tap ends the wait earlier.
        after(.16, [self finishBufferedTake:ticket]);
        return;
    }
    [self drain:completion finish:finish];
}
- (void)drain:(void (^)(NSData *, NSString *))completion finish:(BOOL)finish {
    if (_observer)
        [NSNotificationCenter.defaultCenter removeObserver:_observer];
    _observer = nil;
    if (_tapped) {
        [_engine.inputNode removeTapOnBus:0];
        [_engine stop];
        _tapped = NO;
    }
    NSMutableData *take = _take;
    if (!finish)
        _take = nil;
    dispatch_async(_queue, ^{
        @autoreleasepool {
            Stream *s = self->_stream;
            self->_stream = nil;
            BOOL valid = self->_active != 0;
            self->_active = 0;
            if (!completion)
                return;
            if (!finish)
                [s push:nil];
            NSString *text = finish && valid ? [s finish] : nil;
            mainAsync(if (self->_take == take) self->_take = nil; completion(take, text));
        }
    });
}
@end
