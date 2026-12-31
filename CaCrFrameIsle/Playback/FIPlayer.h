#import <AVFoundation/AVFoundation.h>

NS_ASSUME_NONNULL_BEGIN
/// 仅主线程调度。回调也交回主线程，底层解码和释放均在专用队列。
NS_SWIFT_UI_ACTOR
@interface FIPlayer : NSObject
@property (nonatomic, readonly) AVSampleBufferDisplayLayer *surface;
#if DEBUG
- (CVPixelBufferRef _Nullable)copyRenderedFrame CF_RETURNS_RETAINED NS_SWIFT_NAME(renderedFrame());
@property (nonatomic, readonly) NSUInteger framesRendered;
#endif
@property (nonatomic, copy, nullable) void (^receive)(NSString *, NSDictionary<NSString *, id> *);
- (void)openFile:(NSURL *)url access:(NSArray *)access NS_SWIFT_NAME(open(_:access:));
- (void)replaceSubtitle:(NSURL *)url access:(id)access NS_SWIFT_NAME(replaceSubtitle(_:access:));
- (void)send:(NSArray<NSString *> *)arguments NS_SWIFT_NAME(send(_:));
- (void)resize:(CGSize)pixels;
- (void)closeHolding:(nullable id)access NS_SWIFT_NAME(close(holding:));
+ (CGSize)bufferSizeForRequest:(CGSize)request aspect:(double)aspect NS_SWIFT_NAME(bufferSize(request:aspect:));
+ (OSType)bufferFormatForHDR:(BOOL)hdr NS_SWIFT_NAME(bufferFormat(hdr:));
@end
/// 调用方持有 URL 授权并在后台队列上调用。负时间代表封面。
CGImageRef _Nullable FICopyMovieFrame(NSURL *url, double time, NSProgress *cancel, double *duration)
    CF_RETURNS_RETAINED;
CGImageRef _Nullable FICopyMovieExportFrame(NSURL *url, double time, int maxPixel, NSProgress *cancel, double *duration)
    CF_RETURNS_RETAINED;
NS_ASSUME_NONNULL_END
