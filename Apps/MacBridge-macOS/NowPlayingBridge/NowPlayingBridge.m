// Reads the Mac's system Now Playing (the menu bar's player) for MacBridge.
//
// Since macOS 15.4 MediaRemote only answers Apple's own processes, so this
// library isn't loaded by MacBridge: `now-playing.pl` loads it into Apple's
// /usr/bin/perl, which MediaRemote still answers (docs ADR-017). It writes
// one JSON line to standard output and returns. It takes no input.

#import <Foundation/Foundation.h>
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

/// Perl calls this as an XSUB; it ignores perl's arguments.
__attribute__((visibility("default")))
void macbridge_now_playing(void) {
    @autoreleasepool {
        void *framework = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_LAZY);
        MRGetInfo getInfo = framework ? (MRGetInfo)dlsym(framework, "MRMediaRemoteGetNowPlayingInfo") : NULL;
        MRGetPlaying getPlaying = framework ? (MRGetPlaying)dlsym(framework, "MRMediaRemoteGetNowPlayingApplicationIsPlaying") : NULL;
        MRGetPID getPID = framework ? (MRGetPID)dlsym(framework, "MRMediaRemoteGetNowPlayingApplicationPID") : NULL;
        if (!getInfo || !getPlaying) {
            macbridge_write(@{@"error": @"MediaRemote isn't available"});
            return;
        }
        dispatch_queue_t queue = dispatch_queue_create("macbridge.nowplaying", DISPATCH_QUEUE_SERIAL);
        dispatch_group_t group = dispatch_group_create();
        __block NSDictionary *info = nil;
        __block BOOL playing = NO;
        __block int pid = 0;
        dispatch_group_enter(group);
        getInfo(queue, ^(CFDictionaryRef dictionary) {
            info = dictionary ? [(__bridge NSDictionary *)dictionary copy] : nil;
            dispatch_group_leave(group);
        });
        dispatch_group_enter(group);
        getPlaying(queue, ^(Boolean isPlaying) {
            playing = isPlaying;
            dispatch_group_leave(group);
        });
        if (getPID) {
            dispatch_group_enter(group);
            getPID(queue, ^(int processID) {
                pid = processID;
                dispatch_group_leave(group);
            });
        }
        // At most 1 s: MediaRemote answers in milliseconds when it answers.
        if (dispatch_group_wait(group, dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC)) != 0) {
            macbridge_write(@{@"error": @"MediaRemote didn't answer"});
            return;
        }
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
