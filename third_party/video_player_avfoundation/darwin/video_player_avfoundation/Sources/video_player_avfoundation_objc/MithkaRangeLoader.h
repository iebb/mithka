#import <AVFoundation/AVFoundation.h>

// Returns nil for normal local files, external HTTP URLs and unsupported containers.
AVURLAsset *_Nullable MithkaRangeAsset(NSURL *_Nonnull url);
