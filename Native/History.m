#import "Desktop.h"
#import <sqlite3.h>
@implementation Entry
@end

@implementation History {
    sqlite3 *_db;
    NSMutableDictionary<NSString *, NSData *> *_unsaved;
    dispatch_queue_t _recovery;
}
- (instancetype)initAt:(NSURL *)folder {
    if (!(self = [super init]))
        return nil;
    _entries = [NSMutableArray array];
    _debugArchive = [[DebugArchive alloc] initAt:folder];
    _unsaved = [NSMutableDictionary dictionary];
    _recovery = dispatch_queue_create("bloodflow.recover", DISPATCH_QUEUE_SERIAL);
    NSURL *file = [folder URLByAppendingPathComponent:@"History.sqlite"];
    if (![NSFileManager.defaultManager createDirectoryAtURL:folder
                                withIntermediateDirectories:YES
                                                 attributes:@{NSFilePosixPermissions : @0700}
                                                      error:nil] ||
        sqlite3_open(file.fileSystemRepresentation, &_db) != SQLITE_OK ||
        sqlite3_exec(_db,
                     "PRAGMA foreign_keys=ON; PRAGMA secure_delete=ON;"
                     "CREATE TABLE IF NOT EXISTS dictations(id TEXT PRIMARY KEY, started REAL NOT NULL, "
                     "transcript TEXT NOT NULL, draft INTEGER NOT NULL);"
                     "CREATE TABLE IF NOT EXISTS originals(id TEXT PRIMARY KEY REFERENCES "
                     "dictations(id) ON DELETE CASCADE, transcript TEXT NOT NULL);"
                     "CREATE TABLE IF NOT EXISTS canceled_audio(id TEXT PRIMARY KEY REFERENCES "
                     "dictations(id) ON DELETE CASCADE, pcm BLOB NOT NULL);",
                     NULL, NULL, NULL) != SQLITE_OK) {
        _warning = @"History unavailable. New dictations are in memory only.";
        sqlite3_close(_db);
        _db = NULL;
        return self;
    }
    if (sqlite3_table_column_metadata(_db, NULL, "originals", "dictionary_only", NULL, NULL,
                                      NULL, NULL, NULL) != SQLITE_OK &&
        sqlite3_exec(_db, "ALTER TABLE originals ADD COLUMN dictionary_only INTEGER NOT NULL DEFAULT 0",
                     NULL, NULL, NULL) != SQLITE_OK) {
        _warning = @"Dictionary history unavailable.";
    }
    sqlite3_stmt *q = NULL;
    int result = sqlite3_prepare_v2(_db,
                                    "SELECT d.id,started,d.transcript,draft,d.id IN (SELECT id FROM "
                                    "canceled_audio),o.transcript,o.dictionary_only FROM dictations d LEFT JOIN "
                                    "originals o ON o.id=d.id ORDER BY started DESC",
                                    -1, &q, NULL);
    if (result == SQLITE_OK) {
        while ((result = sqlite3_step(q)) == SQLITE_ROW) {
            Entry *e = [Entry new];
            e.uid = @((const char *)sqlite3_column_text(q, 0));
            e.date = [NSDate dateWithTimeIntervalSince1970:sqlite3_column_double(q, 1)];
            e.text = @((const char *)sqlite3_column_text(q, 2));
            e.draft = sqlite3_column_int(q, 3);
            e.canceled = sqlite3_column_int(q, 4);
            if (sqlite3_column_type(q, 5) == SQLITE_TEXT)
                e.original = @((const char *)sqlite3_column_text(q, 5));
            e.dictionaryOnly = sqlite3_column_int(q, 6);
            [_entries addObject:e];
        }
    }
    if (result != SQLITE_DONE)
        _warning = @"Some entries could not be loaded.";
    sqlite3_finalize(q);
    return self;
}
- (void)dealloc {
    sqlite3_close(_db);
}
- (NSString *)last {
    for (Entry *e in _entries)
        if (!e.draft && !e.canceled)
            return e.text;
    return nil;
}
// Replacing the draft deletes its old PCM by cascade. Commit both writes
// together, including during recovery, so failure leaves a retryable row.
- (BOOL)write:(Entry *)e pcm:(NSData *)pcm {
    sqlite3_stmt *q = NULL;
    BOOL ok = _db && sqlite3_exec(_db, "BEGIN IMMEDIATE", NULL, NULL, NULL) == SQLITE_OK &&
              sqlite3_prepare_v2(
                  _db, "INSERT OR REPLACE INTO dictations(id,started,transcript,draft) VALUES (?,?,?,?)", -1,
                  &q, NULL) == SQLITE_OK &&
              !sqlite3_bind_text(q, 1, e.uid.UTF8String, -1, SQLITE_TRANSIENT) &&
              !sqlite3_bind_double(q, 2, e.date.timeIntervalSince1970) &&
              !sqlite3_bind_text(q, 3, e.text.UTF8String, -1, SQLITE_TRANSIENT) &&
              !sqlite3_bind_int(q, 4, e.draft) && sqlite3_step(q) == SQLITE_DONE;
    sqlite3_finalize(q);
    q = NULL;
    if (ok && e.original && !e.draft) {
        ok = !sqlite3_prepare_v2(_db, "INSERT INTO originals(id,transcript,dictionary_only) VALUES(?,?,?)", -1, &q, NULL) &&
             !sqlite3_bind_text(q, 1, e.uid.UTF8String, -1, SQLITE_TRANSIENT) &&
             !sqlite3_bind_text(q, 2, e.original.UTF8String, -1, SQLITE_TRANSIENT) &&
             !sqlite3_bind_int(q, 3, e.dictionaryOnly) &&
             sqlite3_step(q) == SQLITE_DONE;
        sqlite3_finalize(q);
        q = NULL;
    }
    if (ok && pcm.length) {
        ok = !sqlite3_prepare_v2(_db, "INSERT INTO canceled_audio(id,pcm) VALUES(?,?)", -1, &q, NULL) &&
             !sqlite3_bind_text(q, 1, e.uid.UTF8String, -1, SQLITE_TRANSIENT) &&
             !sqlite3_bind_blob64(q, 2, pcm.bytes, pcm.length, SQLITE_TRANSIENT) &&
             sqlite3_step(q) == SQLITE_DONE;
        sqlite3_finalize(q);
    }
    if (ok && !sqlite3_exec(_db, "COMMIT", NULL, NULL, NULL))
        return YES;
    if (_db)
        sqlite3_exec(_db, "ROLLBACK", NULL, NULL, NULL);
    _warning = @"Could not save to disk. Copy the transcript before quitting.";
    return NO;
}
- (void)begin {
    _active = [Entry new];
    _active.uid = NSUUID.UUID.UUIDString;
    _active.date = NSDate.date;
    _active.text = @"";
    _active.draft = YES;
    _active.debug = [prefs boolForKey:@"debugRecordings"];
}
- (void)checkpoint:(NSString *)text {
    if (!_active || !text.length || [text isEqual:_active.text])
        return;
    _active.text = text;
    [self write:_active pcm:nil];
}
- (Entry *)detach {
    Entry *e = _active;
    _active = nil;
    return e;
}
- (BOOL)finish:(NSString *)final {
    Entry *e = [self detach];
    if (!e)
        return NO;
    if (final.length) {
        e.text = final;
        e.draft = NO;
        [self write:e pcm:nil];
    }
    if (!e.text.length)
        return NO;
    [_entries insertObject:e atIndex:0];
    reloadWindows();
    return YES;
}
- (BOOL)save:(Entry *)e pcm:(NSData *)audio {
    if (!e || (!audio.length && !e.text.length))
        return NO;
    if (audio.length) {
        e.canceled = YES;
        if (![self write:e pcm:audio]) {
            _unsaved[e.uid] = audio;
            _warning = @"Recording in memory only. Recover before quitting.";
        }
    }
    NSUInteger i = 0;
    while (i < _entries.count && [_entries[i].date compare:e.date] == NSOrderedDescending)
        i++;
    [_entries insertObject:e atIndex:i];
    reloadWindows();
    return e.canceled;
}
- (NSData *)audio:(NSString *)uid {
    if (_unsaved[uid])
        return _unsaved[uid];
    sqlite3_stmt *q = NULL;
    NSData *data = nil;
    if (_db && !sqlite3_prepare_v2(_db, "SELECT pcm FROM canceled_audio WHERE id=?", -1, &q, NULL) &&
        !sqlite3_bind_text(q, 1, uid.UTF8String, -1, SQLITE_TRANSIENT) && sqlite3_step(q) == SQLITE_ROW)
        data = [NSData dataWithBytes:sqlite3_column_blob(q, 0) length:sqlite3_column_bytes(q, 0)];
    sqlite3_finalize(q);
    return data;
}
- (void)recover:(Entry *)e {
    if (!e.canceled || e.busy)
        return;
    NSData *audio = [self audio:e.uid];
    e.busy = YES;
    e.error = nil;
    reloadWindows();
    dispatch_async(_recovery, ^{
        @autoreleasepool {
            NSString *text = decodePCM(audio);
            mainAsync(e.busy = NO; if (![self.entries containsObject:e]) return; if (text.length) {
                NSString *draft = e.text;
                e.text = text;
                e.draft = NO;
                e.canceled = NO;
                if ([self write:e pcm:nil])
                    [self->_unsaved removeObjectForKey:e.uid];
                else if (self->_db) {
                    e.draft = YES;
                    e.canceled = YES;
                    e.text = draft;
                    e.error = @"Save failed. Retry recovery.";
                }
            } else e.error = @"No speech recovered. Try again.";
                      reloadWindows());
        }
    });
}
- (void)remove:(NSString *)uid {
    sqlite3_stmt *q = NULL;
    if (_db) {
        BOOL ok=!sqlite3_prepare_v2(_db,uid?"DELETE FROM dictations WHERE id=?":"DELETE FROM dictations WHERE id!=?",-1,&q,NULL)&&
            !sqlite3_bind_text(q,1,(uid?:_active.uid?:@"").UTF8String,-1,SQLITE_TRANSIENT)&&sqlite3_step(q)==SQLITE_DONE;
        sqlite3_finalize(q);
        if (!ok) {
            _warning = @"Could not delete from disk.";
            reloadWindows();
            return;
        }
    }
    stopPlayback();
    [_debugArchive remove:uid];
    for (Entry *e in [_entries copy])
        if (!uid || [e.uid isEqual:uid]) {
            [_unsaved removeObjectForKey:e.uid];
            [_entries removeObject:e];
        }
    reloadWindows();
}
@end
