#import <Foundation/Foundation.h>
#import <AVFoundation/AVFoundation.h>
#include "mpv/client.h"
#include "mpv/render.h"
#include "mpv/render_gl.h"

NS_ASSUME_NONNULL_BEGIN
// 使用上游 ISC 客户端头声明 ABI。固定的应用内路径，仅在首次选择兼容内核时加载。
#define FI_MPV_FUNCTIONS(X) \
    X(create) X(initialize) X(set_option_string) X(command_async) X(command_ret) X(observe_property) \
    X(get_property) X(free_node_contents) X(wait_event) X(set_wakeup_callback) X(terminate_destroy) \
    X(render_context_create) X(render_context_set_update_callback) X(render_context_update) \
    X(render_context_render) X(render_context_free) X(client_api_version)
#define FI_DECLARE(name) __typeof__(&mpv_##name) name;
typedef struct { FI_MPV_FUNCTIONS(FI_DECLARE) } FIAPI;
extern FIAPI fi;
BOOL FIOpenLibrary(void);
BOOL FIConfigureLocal(mpv_handle *handle);
void FIWake(void *context);

@interface FIPicture : NSObject
@property (nonatomic, readonly) BOOL accelerated;
@property (nonatomic, readonly) BOOL hdrOutput;
+ (CGSize)bufferSizeForRequest:(CGSize)request aspect:(double)aspect;
+ (OSType)bufferFormatForHDR:(BOOL)hdr;
- (void)setHDROutput:(BOOL)hdr;
@property (nonatomic, readonly) AVSampleBufferDisplayLayer *surface;
#if DEBUG
- (CVPixelBufferRef _Nullable)copyRenderedFrame CF_RETURNS_RETAINED NS_SWIFT_NAME(renderedFrame());
@property (nonatomic, readonly) NSUInteger framesRendered;
#endif
- (BOOL)start:(mpv_handle *)handle;
- (void)resize:(CGSize)size;
- (void)setAspect:(double)aspect;
- (void)stop;
@end
NS_ASSUME_NONNULL_END
