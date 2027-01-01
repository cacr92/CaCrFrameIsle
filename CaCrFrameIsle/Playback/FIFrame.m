#import "FIPlayer.h"
#import "FIMPV.h"
#import <stdio.h>

// 只接受内部视频帧，不捕获屏幕，不生成用户目录里的临时文件。
static CGImageRef FICopyPixels(mpv_node result, int maxPixel) CF_RETURNS_RETAINED {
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
    if (maxPixel < 1 || !bytes || !bytes->data || w < 1 || w > maxPixel || h < 1 || h > maxPixel ||
        stride < 4 * w || stride > 4 * maxPixel || bytes->size < (size_t)(stride * h)) return NULL;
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

static BOOL FIPrepareProbe(mpv_handle *handle, double seconds, int maxPixel, BOOL exporting) {
    if (!FIConfigureLocal(handle)) return NO;
    // 封面和时间轴小图仍填满预览档位。导出时只缩小超过上限的源帧。
    char bounds[64] = {0};
    snprintf(bounds, sizeof(bounds), exporting ? "w='min(iw,%d)':h='min(ih,%d)'" : "w=%d:h=%d",
        maxPixel, maxPixel);
    char filter[160] = {0};
    snprintf(filter, sizeof(filter),
        "lavfi=[scale=%s:force_original_aspect_ratio=decrease:force_divisible_by=2]", bounds);
    const char *settings[][2] = {
        {"vo","null"}, {"ao","null"}, {"audio","no"}, {"sub","no"}, {"hwdec","no"},
        {"vd-lavc-threads","1"}, {"demuxer-max-bytes","2MiB"}, {"demuxer-max-back-bytes","0"},
        {"vf", filter},
        {"keep-open","yes"}, {"pause","yes"}, {"hr-seek", seconds < 0 ? "no" : "yes"}
    };
    for (size_t i = 0; i < sizeof(settings) / sizeof(settings[0]); ++i) {
        if (fi.set_option_string(handle, settings[i][0], settings[i][1]) < 0) return NO;
    }
    const char *start = seconds < 0 ? "8%" : @(seconds).stringValue.UTF8String;
    return fi.set_option_string(handle, "start", start) >= 0 && fi.initialize(handle) >= 0;
}

static CGImageRef FICopyMovieFrameLimited(NSURL *url, double seconds, int maxPixel, BOOL exporting,
    NSProgress *cancel, double *duration) CF_RETURNS_RETAINED {
    if (!url.isFileURL || !isfinite(seconds) || maxPixel < 1 || cancel.cancelled || !FIOpenLibrary()) return NULL;
    mpv_handle *handle = fi.create();
    if (!handle) return NULL;
    CGImageRef image = NULL;
    const char *load[] = {"loadfile", url.path.UTF8String, NULL};
    CFTimeInterval deadline = CACurrentMediaTime() + 3;
    if (FIPrepareProbe(handle, seconds, maxPixel, exporting) && fi.command_async(handle, 0, load) >= 0) {
        while (!cancel.cancelled && CACurrentMediaTime() < deadline) {
            mpv_event *event = fi.wait_event(handle, 0.05);
            if (event->event_id == MPV_EVENT_END_FILE || event->event_id == MPV_EVENT_SHUTDOWN) break;
            if (event->event_id != MPV_EVENT_PLAYBACK_RESTART) continue;
            fi.get_property(handle, "duration", MPV_FORMAT_DOUBLE, duration);
            mpv_node result = {0};
            const char *read[] = {"screenshot-raw", "video", "rgba", NULL};
            if (fi.command_ret(handle, read, &result) >= 0) {
                image = FICopyPixels(result, maxPixel);
                fi.free_node_contents(&result);
            }
            break;
        }
    }
    fi.terminate_destroy(handle);
    return image;
}

CGImageRef FICopyMovieFrame(NSURL *url, double seconds, NSProgress *cancel, double *duration) {
    return FICopyMovieFrameLimited(url, seconds, 256, NO, cancel, duration);
}

CGImageRef FICopyMovieExportFrame(NSURL *url, double seconds, int maxPixel, NSProgress *cancel, double *duration) {
    if (maxPixel > 8192) maxPixel = 8192;
    return FICopyMovieFrameLimited(url, seconds, maxPixel, YES, cancel, duration);
}
