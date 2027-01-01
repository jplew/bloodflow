#import "Desktop.h"
#import <fcntl.h>
#import <sys/file.h>
#import <unistd.h>

static NSString *const dictionaryKey = @"personalDictionary";

NSString *dictionarySource(void) {
    [prefs synchronize];
    return [prefs stringForKey:dictionaryKey] ?: @"";
}

void reloadDictionary(void) {
    setDictionary(dictionarySource());
}

// Serialize read-modify-write across Settings and concurrent CLI processes.
// The lock holds no words. The existing preferences key remains authoritative.
static NSString *updateRules(NSString *(^edit)(NSString *, NSString **)) {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSURL *root = [fm URLsForDirectory:NSApplicationSupportDirectory inDomains:NSUserDomainMask].firstObject;
    NSURL *dir = [root URLByAppendingPathComponent:@"Bloodflow"];
    NSError *failure = nil;
    if (![fm createDirectoryAtURL:dir withIntermediateDirectories:YES
                       attributes:@{NSFilePosixPermissions:@0700} error:&failure])
        return failure.localizedDescription;
    NSURL *file = [dir URLByAppendingPathComponent:@"dictionary.lock"];
    int fd = open(file.fileSystemRepresentation, O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW, 0600);
    if (fd < 0)
        return @"Cannot open the dictionary lock.";
    @try {
        if (flock(fd, LOCK_EX))
            return @"Cannot lock the dictionary.";
        NSString *current = dictionarySource();
        NSString *error = nil;
        NSString *next = edit(current, &error);
        if (!next)
            return error;
        error = setDictionary(next);
        if (error || [next isEqual:current])
            return error;
        [prefs setObject:next forKey:dictionaryKey];
        return [prefs synchronize] ? nil : @"Could not confirm the dictionary was saved.";
    } @finally {
        close(fd);
    }
}

NSString *saveDictionary(NSString *source, NSString *expected) {
    return updateRules(^NSString *(NSString *current, NSString **error) {
        if (![current isEqual:expected] && ![source isEqual:current]) {
            *error = @"The dictionary changed elsewhere. Copy your edits, then cancel and reopen to merge them.";
            return nil;
        }
        return source;
    });
}

static NSString *trim(NSString *s) {
    return [s stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
}

static NSString *changeTerm(NSArray<NSString *> *values, BOOL remove) {
    NSCharacterSet *invalid = [NSCharacterSet characterSetWithCharactersInString:@",="];
    for (NSString *word in values)
        if (!trim(word).length || [word rangeOfCharacterFromSet:invalid].location != NSNotFound ||
            [word rangeOfCharacterFromSet:NSCharacterSet.newlineCharacterSet].location != NSNotFound)
            return @"Supply each spelling as one nonempty argument without commas, equals signs or newlines.";

    NSString *term = trim(values.firstObject);
    return updateRules(^NSString *(NSString *current, NSString **error) {
        *error = setDictionary(current);
        if (*error)
            return nil;
        NSMutableArray *lines = [NSMutableArray array];
        NSMutableArray *aliases = [NSMutableArray array];
        NSMutableSet *seen = [NSMutableSet setWithObject:term.lowercaseString];
        NSUInteger index = NSNotFound;
        for (NSString *line in [current componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet]) {
            if (!trim(line).length)
                continue;
            NSArray *parts = [line componentsSeparatedByString:@"="];
            if (![trim(parts.firstObject) isEqual:term]) {
                [lines addObject:line];
                continue;
            }
            if (index == NSNotFound)
                index = lines.count;
            if (parts.count == 2)
                [aliases addObjectsFromArray:[parts[1] componentsSeparatedByString:@","]];
        }
        if (remove) {
            if (index == NSNotFound) {
                *error = @"No matching entry. Use the exact preferred spelling.";
                return nil;
            }
        } else {
            [aliases addObjectsFromArray:[values subarrayWithRange:NSMakeRange(1, values.count - 1)]];
            NSMutableArray *unique = [NSMutableArray array];
            for (NSString *alias in aliases) {
                NSString *word = trim(alias);
                if (![seen containsObject:word.lowercaseString]) {
                    [seen addObject:word.lowercaseString];
                    [unique addObject:word];
                }
            }
            NSString *rule = unique.count ? [NSString stringWithFormat:@"%@ = %@", term,
                                             [unique componentsJoinedByString:@", "]] : term;
            [lines insertObject:rule atIndex:index == NSNotFound ? lines.count : index];
        }
        return [lines componentsJoinedByString:@"\n"];
    });
}

static const char *usage =
    "bloodflow learn TERM [ALIAS ...]             Add a spelling or merge new aliases\n"
    "bloodflow dictionary list                    Print the local rules\n"
    "bloodflow dictionary test \"TEXT\"             Preview spelling changes without Vedu\n"
    "bloodflow dictionary remove TERM             Remove a preferred spelling and its aliases\n"
    "\nExample: bloodflow learn Bloodflow \"blood flow\" \"blood flo\"\n"
    "Quote multiword arguments. Changes apply to the next dictation.\n";

int dictionaryCLI(NSArray<NSString *> *args) {
    // Do not let aliases beginning with '-' shadow stored preferences.
    [prefs removeVolatileDomainForName:NSArgumentDomain];
    if ([args.firstObject isEqual:@"dictionary"])
        args = [args subarrayWithRange:NSMakeRange(1, args.count - 1)];
    NSString *command = args.firstObject;
    if (!command || [command isEqual:@"--help"] || [command isEqual:@"help"]) {
        fputs(usage, stdout);
        return 0;
    }
    NSString *error;
    BOOL remove = [command isEqual:@"remove"];
    if ((remove && args.count == 2) ||
        (([command isEqual:@"learn"] || [command isEqual:@"add"]) && args.count >= 2)) {
        error = changeTerm([args subarrayWithRange:NSMakeRange(1, args.count - 1)], remove);
        if (!error)
            printf("%s %s\n", remove ? "Removed" : "Saved", trim(args[1]).UTF8String);
    } else if ([command isEqual:@"list"] && args.count == 1) {
        NSString *source = dictionarySource();
        if (source.length)
            puts(source.UTF8String);
        return 0;
    } else if ([command isEqual:@"test"] && args.count == 2) {
        error = setDictionary(dictionarySource());
        if (!error)
            puts(applyDictionary(args[1]).UTF8String);
    } else {
        fputs(usage, stderr);
        return 2;
    }
    if (error)
        fprintf(stderr, "bloodflow: %s\n", error.UTF8String);
    return error ? 1 : 0;
}
