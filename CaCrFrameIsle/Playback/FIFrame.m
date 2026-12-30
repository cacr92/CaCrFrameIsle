#import "FIPlayer.h"
#import "FIMPV.h"

// 只接受内部视频帧，不捕获屏幕，不生成用户目录里的临时文件。
static CGImageRef FICopyPixels(mpv_node result) CF_RETURNS_RETAINED {
    if (result.format != MPV_FORMAT_NODE_MAP) return NULL;
    mpv_node_list *list = result.u.list;
    int64_t w = 0, h = 0, stride = 0;
    mpv_byte_array *bytes = NULL;
    for (int i = 0; i < list->num; ++i) {
        mpv_node value = list->values[i];
        const char *key = list->keys[i];
        if (value.format == MPV_FORMAT_BYTE_ARRAY && !strcmp(key, "data")) bytes = value.u.ba;
        if (value.format != MPV_FORMAT_INT64) continue;
        if (!strcmp(key, "w")) w = value.u.int64;
        if (!strcmp(key, "h")) h = value.u.int64;
        if (!strcmp(key, "stride")) stride = value.u.int64;
    }
    if (!bytes || !bytes->data || w < 1 || w > 256 || h < 1 || h > 256 ||
        stride < 4 * w || stride > 4096 || bytes->size < (size_t)(stride * h)) return NULL;
    CFDataRef data = CFDataCreate(NULL, bytes->data, stride * h);
    CGDataProviderRef provider = CGDataProviderCreateWithCFData(data);
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGImageRef image = CGImageCreate(w, h, 8, 32, stride, space,
        kCGBitmapByteOrder32Big | (CGBitmapInfo)kCGImageAlphaNoneSkipLast, provider, NULL, true, kCGRenderingIntentDefault);
    CGColorSpaceRelease(space);
    CGDataProviderRelease(provider);
    CFRelease(data);
    return image;
}

static BOOL FIPrepareProbe(mpv_handle *handle, double seconds) {
    if (!FIConfigureLocal(handle)) return NO;
    const char *settings[][2] = {
        {"vo","null"}, {"ao","null"}, {"audio","no"}, {"sub","no"}, {"hwdec","no"},
        {"vd-lavc-threads","1"}, {"demuxer-max-bytes","2MiB"}, {"demuxer-max-back-bytes","0"},
        {"vf","lavfi=[scale=w=256:h=256:force_original_aspect_ratio=decrease:force_divisible_by=2]"},
        {"keep-open","yes"}, {"pause","yes"}, {"hr-seek", seconds < 0 ? "no" : "yes"}
    };
    for (size_t i = 0; i < sizeof(settings) / sizeof(settings[0]); ++i) {
        if (fi.set_option_string(handle, settings[i][0], settings[i][1]) < 0) return NO;
    }
    const char *start = seconds < 0 ? "8%" : @(seconds).stringValue.UTF8String;
    return fi.set_option_string(handle, "start", start) >= 0 && fi.initialize(handle) >= 0;
}

CGImageRef FICopyMovieFrame(NSURL *url, double seconds, NSProgress *cancel, double *duration) {
    if (!url.isFileURL || !isfinite(seconds) || cancel.cancelled || !FIOpenLibrary()) return NULL;
    mpv_handle *handle = fi.create();
    if (!handle) return NULL;
    CGImageRef image = NULL;
    const char *load[] = {"loadfile", url.path.UTF8String, NULL};
    CFTimeInterval deadline = CACurrentMediaTime() + 3;
    if (FIPrepareProbe(handle, seconds) && fi.command_async(handle, 0, load) >= 0) {
        while (!cancel.cancelled && CACurrentMediaTime() < deadline) {
            mpv_event *event = fi.wait_event(handle, 0.05);
            if (event->event_id == MPV_EVENT_END_FILE || event->event_id == MPV_EVENT_SHUTDOWN) break;
            if (event->event_id != MPV_EVENT_PLAYBACK_RESTART) continue;
            fi.get_property(handle, "duration", MPV_FORMAT_DOUBLE, duration);
            mpv_node result = {0};
            const char *read[] = {"screenshot-raw", "video", "rgba", NULL};
            if (fi.command_ret(handle, read, &result) >= 0) {
                image = FICopyPixels(result);
                fi.free_node_contents(&result);
            }
            break;
        }
    }
    fi.terminate_destroy(handle);
    return image;
}
