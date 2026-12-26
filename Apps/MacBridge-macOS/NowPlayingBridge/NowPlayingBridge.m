// Reads the Mac's system Now Playing (the menu bar's player) for MacBridge.
//
// Since macOS 15.4 MediaRemote only answers Apple's own processes, so this
// library isn't loaded by MacBridge: `now-playing.pl` loads it into Apple's
// /usr/bin/perl, which MediaRemote still answers (docs ADR-017). It writes
// one JSON line to standard output and returns. It takes no input.
//
// `macbridge_now_playing` prints the song; `macbridge_now_playing_artwork`
// prints its album cover as a JPEG of at most 240 px (base64), read only
// when the song changes.

#import <Foundation/Foundation.h>
#import <ImageIO/ImageIO.h>
#include <dlfcn.h>
#include <stdio.h>

typedef void (*MRGetInfo)(dispatch_queue_t, void (^)(CFDictionaryRef));
typedef void (*MRGetPlaying)(dispatch_queue_t, void (^)(Boolean));
typedef void (*MRGetPID)(dispatch_queue_t, void (^)(int));

static void macbridge_write(NSDictionary *object) {
    NSData *data = [NSJSONSerialization dataWithJSONObject:object options:0 error:nil];
    if (data) fwrite(data.bytes, 1, data.length, stdout);
    fputs("\n", stdout);
    fflush(stdout);
}

static id macbridge_text(id value) {
    return [value isKindOfClass:[NSString class]] ? value : @"";
}

static id macbridge_number(id value) {
    return [value isKindOfClass:[NSNumber class]] ? value : [NSNull null];
}

/// MediaRemote's answers, waited for at most 1 s; nil and an error line
/// when it isn't there or doesn't answer.
static NSDictionary *macbridge_read(BOOL *playing, int *pid) {
    void *framework = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_LAZY);
    MRGetInfo getInfo = framework ? (MRGetInfo)dlsym(framework, "MRMediaRemoteGetNowPlayingInfo") : NULL;
    MRGetPlaying getPlaying = framework ? (MRGetPlaying)dlsym(framework, "MRMediaRemoteGetNowPlayingApplicationIsPlaying") : NULL;
    MRGetPID getPID = framework ? (MRGetPID)dlsym(framework, "MRMediaRemoteGetNowPlayingApplicationPID") : NULL;
    if (!getInfo || !getPlaying) {
        macbridge_write(@{@"error": @"MediaRemote isn't available"});
        return nil;
    }
    dispatch_queue_t queue = dispatch_queue_create("macbridge.nowplaying", DISPATCH_QUEUE_SERIAL);
    dispatch_group_t group = dispatch_group_create();
    __block NSDictionary *info = nil;
    __block BOOL isPlaying = NO;
    __block int processID = 0;
    dispatch_group_enter(group);
    getInfo(queue, ^(CFDictionaryRef dictionary) {
        info = dictionary ? [(__bridge NSDictionary *)dictionary copy] : @{};
        dispatch_group_leave(group);
    });
    dispatch_group_enter(group);
    getPlaying(queue, ^(Boolean value) {
        isPlaying = value;
        dispatch_group_leave(group);
    });
    if (getPID) {
        dispatch_group_enter(group);
        getPID(queue, ^(int value) {
            processID = value;
            dispatch_group_leave(group);
        });
    }
    // At most 1 s: MediaRemote answers in milliseconds when it answers.
    if (dispatch_group_wait(group, dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC)) != 0) {
        macbridge_write(@{@"error": @"MediaRemote didn't answer"});
        return nil;
    }
    if (playing) *playing = isPlaying;
    if (pid) *pid = processID;
    return info ?: @{};
}

/// Perl calls this as an XSUB; it ignores perl's arguments.
__attribute__((visibility("default")))
void macbridge_now_playing(void) {
    @autoreleasepool {
        BOOL playing = NO;
        int pid = 0;
        NSDictionary *info = macbridge_read(&playing, &pid);
        if (!info) return;
        macbridge_write(@{
            @"title": macbridge_text(info[@"kMRMediaRemoteNowPlayingInfoTitle"]),
            @"artist": macbridge_text(info[@"kMRMediaRemoteNowPlayingInfoArtist"]),
            @"album": macbridge_text(info[@"kMRMediaRemoteNowPlayingInfoAlbum"]),
            @"elapsed": macbridge_number(info[@"kMRMediaRemoteNowPlayingInfoElapsedTime"]),
            @"duration": macbridge_number(info[@"kMRMediaRemoteNowPlayingInfoDuration"]),
            @"playing": @(playing),
            @"pid": @(pid),
        });
    }
}

/// The picture as a JPEG no wider or taller than `side`, or nil.
static NSData *macbridge_thumbnail(NSData *image, int side, double quality) {
    CGImageSourceRef source = CGImageSourceCreateWithData((__bridge CFDataRef)image, NULL);
    if (!source) return nil;
    NSDictionary *options = @{
        (__bridge id)kCGImageSourceCreateThumbnailFromImageAlways: @YES,
        (__bridge id)kCGImageSourceCreateThumbnailWithTransform: @YES,
        (__bridge id)kCGImageSourceThumbnailMaxPixelSize: @(side),
    };
    CGImageRef thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, (__bridge CFDictionaryRef)options);
    CFRelease(source);
    if (!thumbnail) return nil;
    NSMutableData *jpeg = [NSMutableData data];
    CGImageDestinationRef destination = CGImageDestinationCreateWithData((__bridge CFMutableDataRef)jpeg, CFSTR("public.jpeg"), 1, NULL);
    BOOL written = NO;
    if (destination) {
        NSDictionary *properties = @{(__bridge id)kCGImageDestinationLossyCompressionQuality: @(quality)};
        CGImageDestinationAddImage(destination, thumbnail, (__bridge CFDictionaryRef)properties);
        written = CGImageDestinationFinalize(destination);
        CFRelease(destination);
    }
    CGImageRelease(thumbnail);
    return written ? jpeg : nil;
}

/// Perl calls this as an XSUB; it ignores perl's arguments. Prints
/// {"title", "artist", "album", "jpeg"}; "jpeg" is "" with no picture.
__attribute__((visibility("default")))
void macbridge_now_playing_artwork(void) {
    @autoreleasepool {
        NSDictionary *info = macbridge_read(NULL, NULL);
        if (!info) return;
        id artwork = info[@"kMRMediaRemoteNowPlayingInfoArtworkData"];
        NSData *jpeg = nil;
        if ([artwork isKindOfClass:[NSData class]] && [(NSData *)artwork length] > 0) {
            jpeg = macbridge_thumbnail(artwork, 240, 0.75);
            if (jpeg.length > 64 * 1024) jpeg = macbridge_thumbnail(artwork, 160, 0.6);
            if (jpeg.length > 64 * 1024) jpeg = nil;
        }
        macbridge_write(@{
            @"title": macbridge_text(info[@"kMRMediaRemoteNowPlayingInfoTitle"]),
            @"artist": macbridge_text(info[@"kMRMediaRemoteNowPlayingInfoArtist"]),
            @"album": macbridge_text(info[@"kMRMediaRemoteNowPlayingInfoAlbum"]),
            @"jpeg": jpeg ? [jpeg base64EncodedStringWithOptions:0] : @"",
        });
    }
}
