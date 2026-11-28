//
//  StreamStats.h
//  Moonlight
//
//  Video statistics of the running stream, for the statistics overlay. Collected in Connection.m.
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Video statistics over the last second of a stream.
@interface StreamStats : NSObject
@property (nonatomic) int width;
@property (nonatomic) int height;
/// The frame rate asked of the host.
@property (nonatomic) int targetFps;
@property (nonatomic) BOOL hevc;
@property (nonatomic) BOOL hdr;
@property (nonatomic) double receivedFps;
/// Frames handed to the screen.
@property (nonatomic) double renderedFps;
/// Share of frames lost on the network, in percent.
@property (nonatomic) double networkDropPercent;
/// Time from the first to the last packet of a frame.
@property (nonatomic) double averageReceiveMs;
/// Time a complete frame waited before going to the decoder.
@property (nonatomic) double averageQueueMs;
@property (nonatomic) BOOL hasHostLatency;
@property (nonatomic) double minHostLatencyMs;
@property (nonatomic) double maxHostLatencyMs;
@property (nonatomic) double averageHostLatencyMs;
@property (nonatomic) BOOL hasRtt;
@property (nonatomic) unsigned int rttMs;
@property (nonatomic) unsigned int rttVarianceMs;

/// Statistics of the last complete second of the running stream, or nil without a stream.
+ (nullable StreamStats *)current;
@end

NS_ASSUME_NONNULL_END
