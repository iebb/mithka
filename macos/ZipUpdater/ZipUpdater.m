// Compiled into the GitHub ZIP only. Sparkle owns authentication, the
// sandbox-compatible installer, termination via AppKit and relaunch.
// All Sparkle interaction stays on the main queue. Dart only reads an atomic
// progress value and submits commands, never a retained callback or context.
#import <Cocoa/Cocoa.h>
#import <Sparkle/Sparkle.h>
#import <stdatomic.h>

enum { Failed = -1, Extracting = 101, Ready = 102, Installing = 103 };
static atomic_int progress = Failed;

@interface MithkaZipDriver : NSObject <SPUUserDriver, SPUUpdaterDelegate>
@property(nonatomic, strong) SPUUpdater *updater;
@property(nonatomic, copy) NSString *feed;
@property(nonatomic, copy) NSString *archive;
@property(nonatomic, copy) NSString *version;
@property(nonatomic, copy) void (^choice)(SPUUserUpdateChoice);
@property(nonatomic, copy) void (^cancel)(void);
@property(nonatomic) uint64_t received;
@property(nonatomic) uint64_t total;
@property(nonatomic) BOOL stopping;
@end

@implementation MithkaZipDriver
- (NSString *)feedURLStringForUpdater:(SPUUpdater *)updater { return self.feed; }
- (BOOL)updater:(SPUUpdater *)updater shouldDownloadReleaseNotesForUpdate:(SUAppcastItem *)item { return NO; }
- (void)showUpdatePermissionRequest:(SPUUpdatePermissionRequest *)request reply:(void (^)(SUUpdatePermissionResponse *))reply {
    reply([[SUUpdatePermissionResponse alloc] initWithAutomaticUpdateChecks:NO sendSystemProfile:NO]);
}
- (void)showUserInitiatedUpdateCheckWithCancellation:(void (^)(void))cancel { self.cancel = cancel; }
- (void)showUpdateFoundWithAppcastItem:(SUAppcastItem *)item state:(SPUUserUpdateState *)state reply:(void (^)(SPUUserUpdateChoice))reply {
    self.cancel = nil;
    if (self.stopping || item.informationOnlyUpdate ||
        ![item.fileURL.absoluteString isEqualToString:self.archive] ||
        ![item.displayVersionString isEqualToString:self.version]) {
        reply(SPUUserUpdateChoiceDismiss);
        progress = Failed;
    } else if (state.stage == SPUUserUpdateStageInstalling) {
        [self showReadyToInstallAndRelaunch:reply];
    } else {
        reply(SPUUserUpdateChoiceInstall); // Download, then ask before relaunch.
    }
}
- (void)showUpdateReleaseNotesWithDownloadData:(SPUDownloadData *)data {}
- (void)showUpdateReleaseNotesFailedToDownloadWithError:(NSError *)error {}
- (void)showUpdateNotFoundWithError:(NSError *)error acknowledgement:(void (^)(void))done { done(); progress = Failed; }
- (void)showUpdaterError:(NSError *)error acknowledgement:(void (^)(void))done { done(); progress = Failed; }
- (void)showDownloadInitiatedWithCancellation:(void (^)(void))cancel {
    if (self.stopping) { cancel(); return; }
    self.cancel = cancel;
    self.received = self.total = 0;
}
- (void)showDownloadDidReceiveExpectedContentLength:(uint64_t)total { self.total = total; }
- (void)showDownloadDidReceiveDataOfLength:(uint64_t)length {
    self.received += length;
    if (self.total) progress = (int)MIN(100., 100. * self.received / self.total);
}
- (void)showDownloadDidStartExtractingUpdate { self.cancel = nil; progress = Extracting; }
- (void)showExtractionReceivedProgress:(double)fraction {}
- (void)showReadyToInstallAndRelaunch:(void (^)(SPUUserUpdateChoice))reply {
    self.cancel = nil;
    if (self.stopping) { reply(SPUUserUpdateChoiceSkip); progress = Failed; return; }
    self.choice = reply;
    progress = Ready;
}
- (void)showInstallingUpdateWithApplicationTerminated:(BOOL)terminated retryTerminatingApplication:(void (^)(void))retry {
    // AppKit may be draining accounts. Let the existing quit request finish.
}
- (void)showUpdateInstalledAndRelaunched:(BOOL)relaunched acknowledgement:(void (^)(void))done { done(); }
- (void)dismissUpdateInstallation {
    self.choice = nil;
    self.cancel = nil;
    progress = Failed;
}
- (void)updater:(SPUUpdater *)updater didAbortWithError:(NSError *)error { progress = Failed; }
@end

static MithkaZipDriver *driver;
int mithkaUpdateProgress(void) { return progress; }

void mithkaUpdateStart(const char *feed, const char *archive, const char *version) {
    NSString *url = @(feed), *zip = @(archive), *expected = @(version);
    progress = 0;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (driver.updater.sessionInProgress) { progress = Failed; return; }
        if (!driver) driver = [MithkaZipDriver new];
        driver.feed = url;
        driver.archive = zip;
        driver.version = expected;
        driver.stopping = NO;
        if (!driver.updater) {
            NSBundle *app = NSBundle.mainBundle;
            driver.updater = [[SPUUpdater alloc] initWithHostBundle:app applicationBundle:app userDriver:driver delegate:driver];
            NSError *error = nil;
            if (![driver.updater startUpdater:&error]) {
                driver.updater = nil;
                progress = Failed;
                return;
            }
        }
        [driver.updater checkForUpdates];
    });
}

void mithkaUpdateFinish(int install) {
    dispatch_async(dispatch_get_main_queue(), ^{
        driver.stopping = !install;
        void (^reply)(SPUUserUpdateChoice) = driver.choice;
        void (^cancel)(void) = driver.cancel;
        driver.choice = nil;
        driver.cancel = nil;
        if (reply) {
            progress = install ? Installing : Failed;
            reply(install ? SPUUserUpdateChoiceInstall : SPUUserUpdateChoiceSkip);
        } else if (!install && cancel) {
            cancel();
            progress = Failed;
        }
    });
}
