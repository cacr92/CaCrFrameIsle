#import "FIPlayer.h"
#import "FIMPV.h"
#import <dlfcn.h>
#import <stdatomic.h>

FIAPI fi = {0};

BOOL FIOpenLibrary(void) {
    static dispatch_once_t once;
    static BOOL loaded;
    dispatch_once(&once, ^{
        NSURL *url = [NSBundle.mainBundle.privateFrameworksURL URLByAppendingPathComponent:@"libmpv.2.dylib"];
        if (!url) return;
        void *library = dlopen(url.fileSystemRepresentation, RTLD_NOW | RTLD_LOCAL);
        if (!library) return;
#define FI_BIND(name) fi.name = dlsym(library, "mpv_" #name); if (!fi.name) return;
        FI_MPV_FUNCTIONS(FI_BIND)
#undef FI_BIND
        loaded = (fi.client_api_version() >> 16) == (MPV_CLIENT_API_VERSION >> 16);
    });
    return loaded;
}

// 所有打开入口共用同一套只读配置。无法禁用外部引用和脚本时停止加载。
BOOL FIConfigureLocal(mpv_handle *handle) {
    const char *required[][2] = {
        {"config","no"}, {"load-scripts","no"}, {"access-references","no"},
        {"autoload-files","no"}, {"sub-auto","no"}, {"audio-file-auto","no"},
        {"use-filedir-conf","no"}, {"save-position-on-quit","no"}, {"resume-playback","no"}
    };
    for (size_t i = 0; i < sizeof(required) / sizeof(required[0]); i++) {
        if (fi.set_option_string(handle, required[i][0], required[i][1]) < 0) return NO;
    }
    const char *options[][2] = {
        {"ytdl","no"}, {"osc","no"}, {"input-default-bindings","no"}, {"input-vo-keyboard","no"},
        {"terminal","no"}, {"load-unsafe-playlists","no"}, {"cache","no"}, {"osd-level","0"}, {"pause","yes"}
    };
    for (size_t i = 0; i < sizeof(options) / sizeof(options[0]); i++) {
        fi.set_option_string(handle, options[i][0], options[i][1]);
    }
    return YES;
}

void FIWake(void *context) {
    dispatch_source_merge_data((__bridge dispatch_source_t)context, 1);
}

// 仅解包明确请求的媒体属性，限制文件内嵌元数据的数量和长度。
static id FIValue(mpv_node value, int depth) {
    if (depth > 4) return nil;
    switch (value.format) {
        case MPV_FORMAT_STRING:
            return value.u.string && strnlen(value.u.string, 4097) <= 4096
                ? [NSString stringWithUTF8String:value.u.string] : nil;
        case MPV_FORMAT_INT64: return @(value.u.int64);
        case MPV_FORMAT_DOUBLE: return isfinite(value.u.double_) ? @(value.u.double_) : nil;
        case MPV_FORMAT_FLAG: return @(value.u.flag);
        case MPV_FORMAT_NODE_ARRAY: {
            NSMutableArray *values = [NSMutableArray array];
            for (int i = 0; i < MIN(1024, value.u.list->num); i++) {
                id child = FIValue(value.u.list->values[i], depth + 1);
                if (child) [values addObject:child];
            }
            return values;
        }
        case MPV_FORMAT_NODE_MAP: {
            NSMutableDictionary *map = [NSMutableDictionary dictionary];
            for (int i = 0; i < MIN(128, value.u.list->num); i++) {
                NSString *key = [NSString stringWithUTF8String:value.u.list->keys[i]];
                if (key) map[key] = FIValue(value.u.list->values[i], depth + 1);
            }
            return map;
        }
        default: return nil;
    }
}

@implementation FIPlayer {
    dispatch_queue_t _queue;
    dispatch_source_t _events;
    mpv_handle *_handle;
    FIPicture *_video;
    NSArray *_access;
    id _subtitleAccess;
    atomic_bool _closing;
    BOOL _loaded, _restarting;
    CFTimeInterval _lastTick;
}
- (instancetype)init {
    if ((self = [super init])) {
        _queue = dispatch_queue_create("frameisle.mpv.control", DISPATCH_QUEUE_SERIAL_WITH_AUTORELEASE_POOL);
        _video = [FIPicture new];
    }
    return self;
}
- (AVSampleBufferDisplayLayer *)surface { return _video.surface; }
#if DEBUG
- (CVPixelBufferRef)copyRenderedFrame { return [_video copyRenderedFrame]; }
- (NSUInteger)framesRendered { return _video.framesRendered; }
#endif
- (void)resize:(CGSize)pixels { [_video resize:pixels]; }
- (void)emit:(NSString *)event values:(NSDictionary *)values {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self.receive) self.receive(event, values);
    });
}
- (id)read:(const char *)name {
    mpv_node node = {0};
    if (fi.get_property(_handle, name, MPV_FORMAT_NODE, &node) < 0) return nil;
    id value = FIValue(node, 0);
    fi.free_node_contents(&node);
    return value;
}
- (void)metadata {
    if (!_loaded) return;
    NSMutableDictionary *info = [NSMutableDictionary dictionary];
    // 轨道、编码和选中状态均来自 track-list，不再同步请求重复属性。
    for (NSString *key in @[@"duration", @"dwidth", @"dheight", @"container-fps",
                             @"track-list", @"chapter-list", @"audio-params", @"hwdec-current"]) {
        info[key] = [self read:key.UTF8String];
    }
    info[@"gpu"] = @(_video.accelerated);
    double width = [info[@"dwidth"] doubleValue], height = [info[@"dheight"] doubleValue];
    if (width > 0 && height > 0) [_video setAspect:width / height];
    [self emit:@"media" values:info];
}
- (void)syncHDROutput {
    id gamma = [self read:"video-params/gamma"];
    BOOL hdr = [gamma isKindOfClass:NSString.class] &&
        ([gamma caseInsensitiveCompare:@"pq"] == NSOrderedSame || [gamma caseInsensitiveCompare:@"hlg"] == NSOrderedSame);
    [_video setHDROutput:hdr];
}

+ (CGSize)bufferSizeForRequest:(CGSize)request aspect:(double)aspect {
    return [FIPicture bufferSizeForRequest:request aspect:aspect];
}

+ (OSType)bufferFormatForHDR:(BOOL)hdr {
    return [FIPicture bufferFormatForHDR:hdr];
}

- (void)drain {
    if (!_handle) return;
    BOOL refresh = NO;
    for (;;) {
        mpv_event *event = fi.wait_event(_handle, 0);
        if (event->event_id == MPV_EVENT_NONE) break;
        switch (event->event_id) {
            case MPV_EVENT_FILE_LOADED:
                _loaded = YES;
                refresh = YES;
                [self syncHDROutput];
                break;
            case MPV_EVENT_AUDIO_RECONFIG:
            case MPV_EVENT_VIDEO_RECONFIG:
                refresh = YES;
                [self syncHDROutput];
                break;
            case MPV_EVENT_SEEK:
                _restarting = YES;
                break;
            case MPV_EVENT_PLAYBACK_RESTART: {
                // FILE_LOADED 可能早于解码器选定，此时再读取一次实际的音频和硬解参数。
                if (!_restarting) refresh = YES;
                NSNumber *stamp = [self read:"time-pos"];
                // 零秒也是有效位置，只有缺失时间时才跳过通知。
                if (stamp != nil) [self emit:_restarting ? @"seeked" : @"position" values:@{@"time": stamp}];
                _restarting = NO;
                break;
            }
            case MPV_EVENT_PROPERTY_CHANGE: {
                mpv_event_property *change = event->data;
                if (!change->data || !_loaded) break;
                if (!strcmp(change->name, "time-pos") && change->format == MPV_FORMAT_DOUBLE) {
                    double time = *(double *)change->data;
                    CFTimeInterval now = CACurrentMediaTime();
                    if (isfinite(time) && now - _lastTick >= 0.083) {
                        _lastTick = now;
                        [self emit:@"position" values:@{@"time": @(time)}];
                    }
                } else if (!strcmp(change->name, "eof-reached") && *(int *)change->data) {
                    [self emit:@"ended" values:@{}];
                } else if (!strcmp(change->name, "track-list")) {
                    refresh = YES;
                } else if (!strcmp(change->name, "video-params/gamma") && change->format == MPV_FORMAT_STRING) {
                    [self syncHDROutput];
                }
                break;
            }
            case MPV_EVENT_END_FILE: {
                mpv_event_end_file *end = event->data;
                if (end->reason == MPV_END_FILE_REASON_ERROR || !_loaded) [self emit:@"failed" values:@{}];
                break;
            }
            case MPV_EVENT_COMMAND_REPLY:
                if (event->error < 0) {
                    [self emit:event->reply_userdata == 1 ? @"failed" : @"error"
                         values:@{@"code": @(event->error)}];
                } else if (event->reply_userdata == 3) {
                    refresh = YES;
                }
                break;
            default: break;
        }
    }
    if (refresh) [self metadata];
}
- (void)command:(NSArray<NSString *> *)args token:(uint64_t)token {
    if (!_handle || !args.count || args.count > 12) return;
    const char *parts[13] = {0};
    for (NSUInteger i = 0; i < args.count; i++) parts[i] = args[i].UTF8String;
    if (fi.command_async(_handle, token, parts) < 0)
        [self emit:token == 1 ? @"failed" : @"error" values:@{}];
}
- (void)send:(NSArray<NSString *> *)arguments {
    if (_closing) return;
    dispatch_async(_queue, ^{
        BOOL tracks = [arguments.firstObject isEqual:@"set"] && arguments.count > 1 &&
            [@[@"aid", @"sid"] containsObject:arguments[1]];
        [self command:arguments token:tracks ? 3 : 2];
    });
}
// 字幕只在控制队列串行替换，等待内核确认移除旧轨道后才结束旧授权。
// 直接读取内核状态，避免连续载入时依赖尚未送到主线程的轨道列表。
- (void)replaceSubtitle:(NSURL *)url access:(id)access {
    if (_closing || !url.isFileURL) return;
    dispatch_async(_queue, ^{
        if (self->_closing || !self->_handle) return;
        if (self->_subtitleAccess) {
            for (NSDictionary *track in [self read:"track-list"]) {
                if (![track[@"type"] isEqual:@"sub"] || ![track[@"external"] boolValue]) continue;
                const char *remove[] = {"sub-remove", [track[@"id"] stringValue].UTF8String, NULL};
                if (fi.command_ret(self->_handle, remove, NULL) < 0) {
                    [self emit:@"error" values:@{}];
                    return;
                }
            }
            self->_subtitleAccess = nil;
        }
        const char *add[] = {"sub-add", url.path.UTF8String, "select", url.lastPathComponent.UTF8String, NULL};
        if (fi.command_ret(self->_handle, add, NULL) < 0) {
            [self emit:@"error" values:@{}];
        } else {
            self->_subtitleAccess = access;
        }
        [self metadata];
    });
}
- (BOOL)prepare {
    if (!FIOpenLibrary() || !(_handle = fi.create())) return NO;
    if (!FIConfigureLocal(_handle)) return NO;
    const char *options[][2] = {
        {"demuxer-max-bytes","32MiB"}, {"demuxer-max-back-bytes","8MiB"},
        {"sub-ass","yes"}, {"embeddedfonts","yes"}, {"keep-open","yes"},
        {"vid","auto"}, {"vo","libmpv"}, {"hwdec","videotoolbox,videotoolbox-copy"},
        {"gpu-shader-cache","no"}, {"idle","yes"}, {"audio-display","no"},
        {"tone-mapping","bt.2390"}, {"target-peak","auto"}, {"target-prim","auto"}, {"target-trc","auto"}
    };
    for (int i = 0; i < sizeof(options) / sizeof(options[0]); i++) {
        fi.set_option_string(_handle, options[i][0], options[i][1]);
    }
    if (fi.initialize(_handle) < 0 || ![_video start:_handle]) return NO;
    _events = dispatch_source_create(DISPATCH_SOURCE_TYPE_DATA_ADD, 0, 0, _queue);
    __weak FIPlayer *weak = self;
    dispatch_source_set_event_handler(_events, ^{ [weak drain]; });
    dispatch_resume(_events);
    fi.set_wakeup_callback(_handle, FIWake, (__bridge void *)_events);
    fi.observe_property(_handle, 0, "time-pos", MPV_FORMAT_DOUBLE);
    fi.observe_property(_handle, 0, "eof-reached", MPV_FORMAT_FLAG);
    fi.observe_property(_handle, 0, "track-list", MPV_FORMAT_NODE);
    fi.observe_property(_handle, 0, "video-params/gamma", MPV_FORMAT_STRING);
    return YES;
}
- (void)openFile:(NSURL *)url access:(NSArray *)access {
    if (_closing || _access || !url.isFileURL) return;
    _access = access;
    dispatch_async(_queue, ^{
        if (self->_closing) return;
        if (![self prepare]) {
            [self emit:@"failed" values:@{}];
            return;
        }
        if (self->_closing) return;
        // 每项单独传参。文件名中的引号、换行和符号不解释为命令。
        [self command:@[@"loadfile", url.path, @"replace"] token:1];
    });
}
- (void)closeHolding:(id)access {
    if (_closing) return;
    _closing = YES;
    self.receive = nil;
    dispatch_async(_queue, ^{
        if (self->_handle) {
            fi.set_wakeup_callback(self->_handle, NULL, NULL);
            [self->_video stop];
            if (self->_events) dispatch_source_cancel(self->_events);
            fi.terminate_destroy(self->_handle);
            self->_handle = NULL;
        }
        self->_access = nil;
        self->_subtitleAccess = nil;
        // 最后一个外挂字幕的授权与播放文件一样，跨过异步销毁。
        __attribute__((objc_precise_lifetime)) id retained = access;
        (void)retained;
    });
}
@end
