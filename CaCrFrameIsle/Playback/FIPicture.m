#import "FIMPV.h"
#import <Accelerate/Accelerate.h>
#import <CoreGraphics/CoreGraphics.h>
#import <OpenGL/OpenGL.h>
#import <OpenGL/gl3.h>
#import <OpenGL/CGLIOSurface.h>
#import <dlfcn.h>

// 与 IINA 的渲染回调一样只发出更新信号。独立串行队列独占上下文，不在回调内重入 mpv。
static void *FIGetProc(void *opaque, const char *name) {
    return dlsym(opaque, name);
}

static void FIEnableLayerEDR(CALayer *layer) {
    if (@available(macOS 26.0, *)) {
        layer.preferredDynamicRange = CADynamicRangeHigh;
    } else {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
        layer.wantsExtendedDynamicRangeContent = YES;
#pragma clang diagnostic pop
    }
}

@implementation FIPicture {
    dispatch_queue_t _queue;
    dispatch_source_t _updates;
    mpv_render_context *_context;
    CGLContextObj _gl;
    GLuint _framebuffer, _texture;
    CVPixelBufferPoolRef _pool;
    NSDictionary *_allocationLimit;
    CMVideoFormatDescriptionRef _format;
    CGSize _requested, _allocated;
    double _aspect;
    BOOL _hdrOutput;
    AVSampleBufferVideoRenderer *_renderer;
#if DEBUG
    CVPixelBufferRef _lastFrame;
    NSUInteger _frameCount;
#endif
}
+ (CGSize)bufferSizeForRequest:(CGSize)request aspect:(double)aspect {
    if (!isfinite(request.width) || !isfinite(request.height) || !isfinite(aspect) || aspect <= 0) {
        return CGSizeMake(2, 2);
    }
    double width = MIN(request.width, request.height * aspect);
    return CGSizeMake(MAX(2, 2 * round(width / 2)), MAX(2, 2 * round(width / aspect / 2)));
}
+ (OSType)bufferFormatForHDR:(BOOL)hdr {
    return hdr ? kCVPixelFormatType_64RGBAHalf : kCVPixelFormatType_32BGRA;
}
- (BOOL)isHDROutput { return _hdrOutput; }
- (void)setHDROutput:(BOOL)hdr {
    dispatch_async(_queue, ^{
        if (self->_hdrOutput == hdr) return;
        self->_hdrOutput = hdr;
        [self resetPool];
        [self draw:YES];
    });
}
- (instancetype)init {
    if ((self = [super init])) {
        _queue = dispatch_queue_create("frameisle.mpv.render", DISPATCH_QUEUE_SERIAL_WITH_AUTORELEASE_POOL);
        _surface = [AVSampleBufferDisplayLayer layer];
        _surface.videoGravity = AVLayerVideoGravityResizeAspect;
        _surface.opaque = YES;
        FIEnableLayerEDR(_surface);
        _renderer = _surface.sampleBufferRenderer;
        _requested = CGSizeMake(960, 540);
        _aspect = 16.0 / 9;
        _allocationLimit = @{(id)kCVPixelBufferPoolAllocationThresholdKey: @5};
    }
    return self;
}
- (BOOL)openGL:(mpv_handle *)handle {
    CGLPixelFormatAttribute attrs[] = {
        kCGLPFAAccelerated, kCGLPFAAllowOfflineRenderers,
        kCGLPFAOpenGLProfile, (CGLPixelFormatAttribute)kCGLOGLPVersion_3_2_Core, 0
    };
    CGLPixelFormatObj pixel = NULL;
    GLint count = 0;
    if (CGLChoosePixelFormat(attrs, &pixel, &count) || !pixel) return NO;
    CGLError result = CGLCreateContext(pixel, NULL, &_gl);
    CGLReleasePixelFormat(pixel);
    if (result || !_gl) return NO;
    CGLSetCurrentContext(_gl);
    glGenFramebuffers(1, &_framebuffer);
    glGenTextures(1, &_texture);
    static void *framework;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        framework = dlopen("/System/Library/Frameworks/OpenGL.framework/OpenGL", RTLD_LOCAL | RTLD_LAZY);
    });
    mpv_opengl_init_params init = { .get_proc_address = FIGetProc, .get_proc_address_ctx = framework };
    mpv_render_param params[] = {
        { MPV_RENDER_PARAM_API_TYPE, (void *)MPV_RENDER_API_TYPE_OPENGL },
        { MPV_RENDER_PARAM_OPENGL_INIT_PARAMS, &init }, {0}
    };
    // 有些虚拟显卡能创建 CGL 上下文，却不能绑定系统的 IOSurface。
    CVPixelBufferRef probe = [self takeBuffer];
    BOOL usable = probe && [self attachSurface:probe];
    if (probe) CVPixelBufferRelease(probe);
    BOOL ok = framework && usable && fi.render_context_create(&_context, handle, params) >= 0;
    CGLSetCurrentContext(NULL);
    if (!ok) { [self releaseGL]; [self resetPool]; }
    return ok;
}
- (void)releaseGL {
    if (!_gl) return;
    CGLSetCurrentContext(_gl);
    glDeleteTextures(1, &_texture);
    glDeleteFramebuffers(1, &_framebuffer);
    CGLSetCurrentContext(NULL);
    CGLReleaseContext(_gl);
    _gl = NULL;
}
- (BOOL)start:(mpv_handle *)handle {
    dispatch_sync(_queue, ^{
        self->_accelerated = [self openGL:handle];
        if (!self->_accelerated) {
            mpv_render_param params[] = {{MPV_RENDER_PARAM_API_TYPE, (void *)MPV_RENDER_API_TYPE_SW}, {0}};
            if (fi.render_context_create(&self->_context, handle, params) < 0) self->_context = NULL;
        }
        if (!self->_context) return;
        self->_updates = dispatch_source_create(DISPATCH_SOURCE_TYPE_DATA_ADD, 0, 0, self->_queue);
        __weak FIPicture *weak = self;
        dispatch_source_set_event_handler(self->_updates, ^{ [weak draw:NO]; });
        dispatch_resume(self->_updates);
        fi.render_context_set_update_callback(self->_context, FIWake, (__bridge void *)self->_updates);
    });
    return _context != NULL;
}
- (void)resize:(CGSize)size {
    dispatch_async(_queue, ^{
        if (size.width < 2 || size.height < 2 || CGSizeEqualToSize(self->_requested, size)) return;
        self->_requested = size;
        [self draw:YES];
    });
}
- (void)setAspect:(double)aspect {
    dispatch_async(_queue, ^{
        if (!isfinite(aspect) || aspect <= 0 || self->_aspect == aspect) return;
        self->_aspect = aspect;
        [self draw:YES];
    });
}
- (void)resetPool {
    if (_format) CFRelease(_format);
    _format = NULL;
    if (_pool) CVPixelBufferPoolRelease(_pool);
    _pool = NULL;
}
- (CVPixelBufferRef)takeBuffer CF_RETURNS_RETAINED {
    BOOL hdr = _hdrOutput && _gl;
    CGSize size = [FIPicture bufferSizeForRequest:_requested aspect:_aspect];
    if (!_pool || !CGSizeEqualToSize(_allocated, size)) {
        [self resetPool];
        NSDictionary *attrs = @{
            (id)kCVPixelBufferWidthKey: @((int)size.width), (id)kCVPixelBufferHeightKey: @((int)size.height),
            (id)kCVPixelBufferPixelFormatTypeKey: @([FIPicture bufferFormatForHDR:hdr]),
            (id)kCVPixelBufferIOSurfacePropertiesKey: @{}, (id)kCVPixelBufferOpenGLCompatibilityKey: @YES,
            (id)kCVPixelBufferBytesPerRowAlignmentKey: @64
        };
        if (CVPixelBufferPoolCreate(NULL, NULL, (__bridge CFDictionaryRef)attrs, &_pool)) return NULL;
        _allocated = size;
    }
    CVPixelBufferRef buffer = NULL;
    CVPixelBufferPoolCreatePixelBufferWithAuxAttributes(NULL, _pool, (__bridge CFDictionaryRef)_allocationLimit, &buffer);
    if (buffer && hdr) {
        CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceExtendedLinearDisplayP3);
        if (space) {
            CVBufferSetAttachment(buffer, kCVImageBufferCGColorSpaceKey, space, kCVAttachmentMode_ShouldPropagate);
            CGColorSpaceRelease(space);
        }
    }
    return buffer;
}
- (BOOL)attachSurface:(CVPixelBufferRef)buffer {
    int w = (int)_allocated.width, h = (int)_allocated.height;
    glBindTexture(GL_TEXTURE_RECTANGLE, _texture);
    CGLError tex = _hdrOutput
        ? CGLTexImageIOSurface2D(_gl, GL_TEXTURE_RECTANGLE, GL_RGBA16F, w, h, GL_RGBA,
                                 GL_HALF_FLOAT, CVPixelBufferGetIOSurface(buffer), 0)
        : CGLTexImageIOSurface2D(_gl, GL_TEXTURE_RECTANGLE, GL_RGBA8, w, h, GL_BGRA,
                                 GL_UNSIGNED_INT_8_8_8_8_REV, CVPixelBufferGetIOSurface(buffer), 0);
    if (tex) return NO;
    glBindFramebuffer(GL_FRAMEBUFFER, _framebuffer);
    glFramebufferTexture2D(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_RECTANGLE, _texture, 0);
    if (glCheckFramebufferStatus(GL_FRAMEBUFFER) != GL_FRAMEBUFFER_COMPLETE) return NO;
    glBindTexture(GL_TEXTURE_RECTANGLE, 0);
    return YES;
}
- (BOOL)renderGL:(CVPixelBufferRef)buffer {
    if (![self attachSurface:buffer]) return NO;
    int w = (int)_allocated.width, h = (int)_allocated.height;
    mpv_opengl_fbo fbo = { .fbo = (int)_framebuffer, .w = w, .h = h,
        .internal_format = _hdrOutput ? GL_RGBA16F : GL_RGBA8 };
    mpv_render_param params[] = {
        {MPV_RENDER_PARAM_OPENGL_FBO, &fbo}, {0}
    };
    BOOL rendered = fi.render_context_render(_context, params) >= 0;
    if (rendered) {
        // 视频层与画中画都要求不透明的 BGRA。只写 alpha，避免从显存读回整帧。
        glBindFramebuffer(GL_DRAW_FRAMEBUFFER, _framebuffer);
        glDisable(GL_SCISSOR_TEST);
        glColorMask(GL_FALSE, GL_FALSE, GL_FALSE, GL_TRUE);
        const GLfloat opaque[] = {0, 0, 0, 1};
        glClearBufferfv(GL_COLOR, 0, opaque);
        glColorMask(GL_TRUE, GL_TRUE, GL_TRUE, GL_TRUE);
    }
    glFlush();
    return rendered;
}
- (BOOL)renderCPU:(CVPixelBufferRef)buffer {
    if (CVPixelBufferLockBaseAddress(buffer, 0)) return NO;
    int dims[] = {(int)_allocated.width, (int)_allocated.height};
    size_t stride = CVPixelBufferGetBytesPerRow(buffer);
    mpv_render_param params[] = {
        {MPV_RENDER_PARAM_SW_SIZE, dims}, {MPV_RENDER_PARAM_SW_FORMAT, "bgr0"},
        {MPV_RENDER_PARAM_SW_STRIDE, &stride}, {MPV_RENDER_PARAM_SW_POINTER, CVPixelBufferGetBaseAddress(buffer)},
        {0}
    };
    BOOL rendered = fi.render_context_render(_context, params) >= 0;
    if (rendered) {
        // mpv 的 bgr0 第四字节未定义。用系统向量库原地写入第四通道，无需复制或分配整帧。
        vImage_Buffer pixels = {CVPixelBufferGetBaseAddress(buffer), (size_t)dims[1], (size_t)dims[0], stride};
        rendered = vImageOverwriteChannelsWithScalar_ARGB8888(255, &pixels, &pixels, 0x1,
                                                               kvImageDoNotTile) == kvImageNoError;
    }
    CVPixelBufferUnlockBaseAddress(buffer, 0);
    return rendered;
}
- (void)display:(CVPixelBufferRef)pixel {
    if (!_format && CMVideoFormatDescriptionCreateForImageBuffer(NULL, pixel, &_format)) return;
    CMSampleTimingInfo timing = {kCMTimeInvalid, CMClockGetTime(CMClockGetHostTimeClock()), kCMTimeInvalid};
    CMSampleBufferRef sample = NULL;
    if (CMSampleBufferCreateReadyWithImageBuffer(NULL, pixel, _format, &timing, &sample)) return;
    CFArrayRef attachments = CMSampleBufferGetSampleAttachmentsArray(sample, true);
    CFDictionarySetValue((CFMutableDictionaryRef)CFArrayGetValueAtIndex(attachments, 0),
                         kCMSampleAttachmentKey_DisplayImmediately, kCFBooleanTrue);
#if DEBUG
    @synchronized (self) {
        if (_lastFrame) CVPixelBufferRelease(_lastFrame);
        _lastFrame = CVPixelBufferRetain(pixel);
        _frameCount++;
    }
#endif
    AVSampleBufferVideoRenderer *renderer = _renderer;
    if (renderer.requiresFlushToResumeDecoding) [renderer flush];
    if (renderer.readyForMoreMediaData) [renderer enqueueSampleBuffer:sample];
    CFRelease(sample);
}
- (void)draw:(BOOL)forced {
    if (!_context) return;
    if (_gl) CGLSetCurrentContext(_gl);
    uint64_t flags = fi.render_context_update(_context);
    if (forced || flags & MPV_RENDER_UPDATE_FRAME) {
        CVPixelBufferRef buffer = [self takeBuffer];
        if (buffer && (_gl ? [self renderGL:buffer] : [self renderCPU:buffer])) {
            [self display:buffer];
        } else if (flags & MPV_RENDER_UPDATE_FRAME) {
            // 缓冲池满时也消费这次更新，防止内核等待已丢弃的画面。
            int skip = 1;
            mpv_render_param params[] = {{MPV_RENDER_PARAM_SKIP_RENDERING, &skip}, {0}};
            fi.render_context_render(_context, params);
        }
        if (buffer) CVPixelBufferRelease(buffer);
    }
    if (_gl) CGLSetCurrentContext(NULL);
}
#if DEBUG
- (CVPixelBufferRef)copyRenderedFrame {
    @synchronized (self) { return _lastFrame ? CVPixelBufferRetain(_lastFrame) : NULL; }
}
- (NSUInteger)framesRendered {
    @synchronized (self) { return _frameCount; }
}
#endif
- (void)stop {
    dispatch_sync(_queue, ^{
        if (!self->_context) return;
        if (self->_gl) CGLSetCurrentContext(self->_gl);
        fi.render_context_set_update_callback(self->_context, NULL, NULL);
        fi.render_context_free(self->_context);
        self->_context = NULL;
        dispatch_source_cancel(self->_updates);
        [self releaseGL];
        [self resetPool];
        [self->_renderer flush];
#if DEBUG
        @synchronized (self) {
            if (self->_lastFrame) CVPixelBufferRelease(self->_lastFrame);
            self->_lastFrame = NULL;
        }
#endif
    });
}
@end
