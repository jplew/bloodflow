#import <AppKit/AppKit.h>
#import <AVFoundation/AVFoundation.h>
#import <QuartzCore/QuartzCore.h>
#import <ApplicationServices/ApplicationServices.h>
#import "core.h"

#ifdef BF_CHECKS
extern NSUserDefaults *testDefaults;
#define prefs testDefaults
#else
#define prefs NSUserDefaults.standardUserDefaults
#endif
#define Input(name) core_Input_##name
#define mainAsync(...)                                                                                       \
    dispatch_async(dispatch_get_main_queue(), ^{                                                             \
        __VA_ARGS__;                                                                                         \
    })
#define after(seconds, ...)                                                                                  \
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)((seconds) * NSEC_PER_SEC)),                    \
                   dispatch_get_main_queue(), ^{                                                             \
                       __VA_ARGS__;                                                                          \
                   })
static inline NSColor *redInk(void) {
    return [NSColor colorWithSRGBRed:1 green:.34 blue:.38 alpha:1];
}

void post(core_Input kind, int64_t ticket, id data, double level);
void requestInput(core_Input kind);
void reloadWindows(void);
void showHistory(void);
void showSettings(void);
void setupWindows(void);
void recover(NSString *uid);
BOOL shortcutAvailable(void);
NSArray<NSString *> *shortcutIDs(void);
NSString *shortcutTitle(NSString *key);
BOOL copyText(NSString *text);
@interface Target : NSObject
+ (instancetype)focused;
- (BOOL)secure;
- (BOOL)paste:(NSPasteboard *)board version:(NSInteger)version;
@end

@interface HUD : NSObject
@property NSPanel *panel;
@property NSTextField *label;
@property BOOL undoPending;
@property NSView *surface;
- (void)show:(NSString *)text recording:(BOOL)recording;
- (void)sample:(double)level;
- (void)refresh;
- (void)finishing;
- (void)hide;
- (void)notice:(NSString *)text undo:(BOOL)undo;
@end

@interface Audio : NSObject
- (void)warm;
- (BOOL)start:(int64_t)ticket;
- (void)stop:(void (^)(NSData *pcm, NSString *final))completion finish:(BOOL)finish;
@end
NSString *decodePCM(NSData *pcm);
int transcribe(NSString *path);

@interface Entry : NSObject
@property NSString *uid, *text, *error;
@property NSDate *date;
@property BOOL draft, canceled, busy;
@end
@interface History : NSObject
@property NSMutableArray<Entry *> *entries;
@property Entry *active;
@property NSString *warning;
- (instancetype)initAt:(NSURL *)folder;
- (void)begin;
- (void)checkpoint:(NSString *)text;
- (Entry *)detach;
- (BOOL)finish:(NSString *)final;
- (BOOL)save:(Entry *)entry pcm:(NSData *)audio;
- (NSData *)audio:(NSString *)uid;
- (void)remove:(NSString *)uid;
- (void)recover:(Entry *)entry;
- (NSString *)last;
@end
extern History *history;
extern HUD *hud;
extern core_Phase phase;
core_Keys mac_keys(void);
