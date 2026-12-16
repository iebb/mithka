#import "MithkaRangeLoader.h"
#import <objc/runtime.h>

// Keep the loopback URL private to this asset. Never send a request to a
// different endpoint, even when a port is reused after closing a stream.
@interface MithkaNoRedirect : NSObject <NSURLSessionTaskDelegate>
@end
@implementation MithkaNoRedirect
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task
    willPerformHTTPRedirection:(NSHTTPURLResponse *)response
                    newRequest:(NSURLRequest *)request
             completionHandler:(void (^)(NSURLRequest *))completion {
  completion(nil);
}
@end

@interface MithkaRangeLoader : NSObject <AVAssetResourceLoaderDelegate>
@property(nonatomic, strong) NSURL *source;
@property(nonatomic, copy) NSString *type;
@property(nonatomic, strong) NSURLSession *session;
@property(nonatomic, strong) NSMapTable<AVAssetResourceLoadingRequest *, NSURLSessionTask *> *tasks;
@property(nonatomic) int64_t length;
@end

@implementation MithkaRangeLoader

- (void)dealloc {
  [_session invalidateAndCancel];
}

- (void)fail:(AVAssetResourceLoadingRequest *)request {
  [request finishLoadingWithError:[NSError errorWithDomain:NSURLErrorDomain
                                                      code:NSURLErrorBadServerResponse
                                                  userInfo:nil]];
}

- (void)load:(AVAssetResourceLoadingRequest *)request {
  if (request.cancelled || request.finished) return;
  AVAssetResourceLoadingContentInformationRequest *info = request.contentInformationRequest;
  if (self.length > 0 && info) {
    info.contentLength = self.length;
    info.contentType = self.type;
    info.byteRangeAccessSupported = YES;
    [request finishLoading];
    return;
  }
  NSMutableURLRequest *http = [NSMutableURLRequest requestWithURL:self.source];
  const BOOL probe = self.length == 0;
  int64_t offset = 0;
  int64_t end = 0;
  if (probe) {
    http.HTTPMethod = @"HEAD";
  } else {
    AVAssetResourceLoadingDataRequest *data = request.dataRequest;
    offset = data.currentOffset;
    if (!data || offset < 0 || offset > self.length || data.requestedOffset < 0 ||
        data.requestedOffset > offset || data.requestedLength < 0) {
      [self fail:request];
      return;
    }
    end = self.length;
    if (!data.requestsAllDataToEndOfResource) {
      end = data.requestedOffset + MIN(self.length - data.requestedOffset, data.requestedLength);
    }
    if (offset >= end) {
      [request finishLoading];
      return;
    }
    // The server retires the old stream when a seek supersedes it. Keep
    // each response bounded so a subsequent range never truncates this one.
    end = offset + MIN(end - offset, 128 * 1024);
    [http setValue:[NSString stringWithFormat:@"bytes=%lld-%lld", offset, end-1]
        forHTTPHeaderField:@"Range"];
  }
  __weak MithkaRangeLoader *weakSelf = self;
  __weak AVAssetResourceLoadingRequest *weakRequest = request;
  NSURLSessionDataTask *task = [self.session dataTaskWithRequest:http
      completionHandler:^(NSData *body, NSURLResponse *response, NSError *error) {
    MithkaRangeLoader *owner = weakSelf;
    AVAssetResourceLoadingRequest *active = weakRequest;
    if (!owner || !active || ![owner.tasks objectForKey:active]) return;
    [owner.tasks removeObjectForKey:active];
    if (active.cancelled || active.finished) return;
    NSHTTPURLResponse *answer = (NSHTTPURLResponse *)response;
    if (error || ![answer isKindOfClass:NSHTTPURLResponse.class]) {
      [owner fail:active];
      return;
    }
    if (probe) {
      if (answer.statusCode != 200 || answer.expectedContentLength <= 0 ||
          (owner.length && owner.length != answer.expectedContentLength)) {
        [owner fail:active];
        return;
      }
      owner.length = answer.expectedContentLength;
    } else {
      NSString *expected = [NSString stringWithFormat:@"bytes %lld-%lld/%lld",offset,end-1,owner.length];
      if (answer.statusCode != 206 || body.length != (NSUInteger)(end-offset) ||
          ![[answer valueForHTTPHeaderField:@"Content-Range"] isEqualToString:expected]) {
        [owner fail:active];
        return;
      }
      [active.dataRequest respondWithData:body];
      if (active.dataRequest.currentOffset != end) {
        [owner fail:active];
        return;
      }
    }
    [owner load:active];
  }];
  [self.tasks setObject:task forKey:request];
  [task resume];
}

- (BOOL)resourceLoader:(AVAssetResourceLoader *)loader
    shouldWaitForLoadingOfRequestedResource:(AVAssetResourceLoadingRequest *)request {
  [self load:request];
  return YES;
}

- (void)resourceLoader:(AVAssetResourceLoader *)loader
    didCancelLoadingRequest:(AVAssetResourceLoadingRequest *)request {
  [[self.tasks objectForKey:request] cancel];
  [self.tasks removeObjectForKey:request];
}
@end

AVURLAsset *MithkaRangeAsset(NSURL *url) {
  if (![url.scheme isEqualToString:@"http"] || ![url.host isEqualToString:@"127.0.0.1"] ||
      !url.port || url.user || url.password || url.query || url.fragment ||
      [url.path rangeOfString:@"^/video/[0-9]+[.](mp4|mov|m4v)$"
                      options:NSRegularExpressionSearch].location == NSNotFound) return nil;
  MithkaRangeLoader *loader = [MithkaRangeLoader new];
  loader.source = url;
  loader.type = [url.pathExtension isEqualToString:@"mov"] ? @"com.apple.quicktime-movie" : @"public.mpeg-4";
  loader.tasks = [NSMapTable strongToStrongObjectsMapTable];
  NSURLSessionConfiguration *config = NSURLSessionConfiguration.ephemeralSessionConfiguration;
  config.URLCache = nil;
  config.HTTPCookieStorage = nil;
  config.URLCredentialStorage = nil;
  config.connectionProxyDictionary = @{};
  loader.session = [NSURLSession sessionWithConfiguration:config delegate:[MithkaNoRedirect new]
                                            delegateQueue:NSOperationQueue.mainQueue];
  NSURLComponents *parts = [NSURLComponents componentsWithURL:url resolvingAgainstBaseURL:NO];
  parts.scheme = @"mithka-local";
  AVURLAsset *asset = [AVURLAsset URLAssetWithURL:parts.URL options:nil];
  [asset.resourceLoader setDelegate:loader queue:dispatch_get_main_queue()];
  static char lifetime;
  objc_setAssociatedObject(asset, &lifetime, loader, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
  return asset;
}
