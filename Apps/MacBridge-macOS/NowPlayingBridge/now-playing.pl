# MacBridge: prints the Mac's system Now Playing as one JSON line.
# Usage: /usr/bin/perl now-playing.pl /path/to/NowPlayingBridge.dylib
# Apple's perl is used because MediaRemote only answers Apple's processes
# since macOS 15.4 (docs ADR-017). The library takes no input.
use strict;
use warnings;
use DynaLoader;

my $library = shift or die "usage: now-playing.pl <library>\n";
my $handle = DynaLoader::dl_load_file($library, 0) or die "couldn't load the library: " . DynaLoader::dl_error() . "\n";
my $symbol = DynaLoader::dl_find_symbol($handle, "macbridge_now_playing") or die "no entry point: " . DynaLoader::dl_error() . "\n";
DynaLoader::dl_install_xsub("main::now_playing", $symbol);
now_playing();
