#import "Desktop.h"

// One preferred spelling per line, optionally followed by "= alias, alias".
// Compile literal matches once. Longest first and one pass prevent cascades.
static NSRegularExpression *pattern;
static NSDictionary<NSString *, NSString *> *spellings;
static NSString *compiledSource;

NSString *setDictionary(NSString *source) {
    if ([source isEqual:compiledSource])
        return nil;
    NSMutableDictionary *map = [NSMutableDictionary dictionary];
    NSCharacterSet *space = NSCharacterSet.whitespaceAndNewlineCharacterSet;
    for (NSString *line in [source componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet]) {
        if (![line stringByTrimmingCharactersInSet:space].length)
            continue;
        NSArray *parts = [line componentsSeparatedByString:@"="];
        NSString *term = [parts.firstObject stringByTrimmingCharactersInSet:space];
        if (parts.count > 2 || !term.length || [term containsString:@","])
            return @"Use one spelling per line, followed by = and any aliases.";
        NSArray *aliases = parts.count == 2 ? [parts[1] componentsSeparatedByString:@","] : @[];
        for (NSString *alias in [aliases arrayByAddingObject:term]) {
            NSString *key = [alias stringByTrimmingCharactersInSet:space].lowercaseString;
            if (!key.length)
                return @"Remove empty aliases or a trailing comma.";
            if (map[key] && ![term isEqual:map[key]])
                return [NSString stringWithFormat:@"“%@” has two different spellings.", key];
            map[key] = term;
        }
    }
    NSArray *keys = [map.allKeys sortedArrayUsingComparator:^NSComparisonResult(NSString *a, NSString *b) {
        return [@(b.length) compare:@(a.length)];
    }];
    NSMutableArray *escaped = [NSMutableArray array];
    for (NSString *key in keys)
        [escaped addObject:[NSRegularExpression escapedPatternForString:key]];
    NSString *regex = [NSString stringWithFormat:@"(?<![\\p{L}\\p{M}\\p{N}_])(?:%@)(?![\\p{L}\\p{M}\\p{N}_])",
                                                 [escaped componentsJoinedByString:@"|"]];
    NSRegularExpression *compiled = [NSRegularExpression regularExpressionWithPattern:regex
                                      options:NSRegularExpressionCaseInsensitive error:NULL];
    if (keys.count && !compiled)
        return @"Could not load this dictionary.";
    spellings = [map copy];
    pattern = keys.count ? compiled : nil;
    compiledSource = [source copy];
    return nil;
}

NSString *applyDictionary(NSString *text) {
    if (!pattern || !text.length)
        return text;
    NSMutableString *result = nil;
    NSArray *matches = [pattern matchesInString:text options:0 range:NSMakeRange(0, text.length)];
    for (NSTextCheckingResult *match in matches.reverseObjectEnumerator) {
        NSString *heard = [text substringWithRange:match.range];
        NSString *term = spellings[heard.lowercaseString];
        if (term && ![term isEqual:heard]) {
            if (!result)
                result = [text mutableCopy];
            [result replaceCharactersInRange:match.range withString:term];
        }
    }
    return result ?: text;
}

// Prefer the corrected raw text if the model lost a known name altogether.
NSString *finishSpelling(NSString *input, NSString *cleaned) {
    if (!cleaned.length)
        return input;
    NSString *result = applyDictionary(cleaned);
    for (NSTextCheckingResult *match in [pattern matchesInString:input options:0 range:NSMakeRange(0, input.length)]) {
        if (![result containsString:[input substringWithRange:match.range]])
            return input;
    }
    return result;
}
