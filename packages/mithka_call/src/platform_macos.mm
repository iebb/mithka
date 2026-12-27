#import <AVFoundation/AVFoundation.h>
#import <AppKit/AppKit.h>
#import <AudioToolbox/AudioToolbox.h>
#import <CoreGraphics/CoreGraphics.h>
#import <CoreMedia/CoreMedia.h>
#import <CoreVideo/CoreVideo.h>
#import <ScreenCaptureKit/ScreenCaptureKit.h>

#include <algorithm>
#include <atomic>
#include <cmath>
#include <cstring>
#include <mutex>
#include <set>
#include <vector>

#include "platform.h"

namespace mc {

// The pinned engine is built for macOS 14.
bool platform_supported() {
  if (@available(macOS 14.0, *)) return true;
  return false;
}

// ---- permissions ----

int permission(int kind) {
  switch (kind) {
    case MC_PERMISSION_MICROPHONE:
    case MC_PERMISSION_CAMERA: {
      const auto status = [AVCaptureDevice
          authorizationStatusForMediaType:kind == MC_PERMISSION_CAMERA
                                              ? AVMediaTypeVideo
                                              : AVMediaTypeAudio];
      if (status == AVAuthorizationStatusAuthorized) return MC_PERMISSION_GRANTED;
      return status == AVAuthorizationStatusNotDetermined ? MC_PERMISSION_UNDETERMINED
                                                          : MC_PERMISSION_DENIED;
    }
    case MC_PERMISSION_SCREEN:
      return CGPreflightScreenCaptureAccess() ? MC_PERMISSION_GRANTED
                                              : MC_PERMISSION_DENIED;
    case MC_PERMISSION_INPUT:
      return CGPreflightPostEventAccess() ? MC_PERMISSION_GRANTED : MC_PERMISSION_DENIED;
    default:
      return MC_PERMISSION_UNSUPPORTED;
  }
}

void request_permission(int kind, std::function<void(bool)> done) {
  if (kind == MC_PERMISSION_MICROPHONE || kind == MC_PERMISSION_CAMERA) {
    AVMediaType type = kind == MC_PERMISSION_CAMERA ? AVMediaTypeVideo : AVMediaTypeAudio;
    [AVCaptureDevice requestAccessForMediaType:type
                             completionHandler:^(BOOL granted) {
                               done(granted);
                             }];
    return;
  }
  // These two show the system prompt once and answer for the current state; the
  // user grants them in System Settings.
  if (kind == MC_PERMISSION_SCREEN) {
    done(CGRequestScreenCaptureAccess());
  } else if (kind == MC_PERMISSION_INPUT) {
    done(CGRequestPostEventAccess());
  } else {
    done(false);
  }
}

void open_permission_settings(int kind) {
  NSString* pane = nil;
  switch (kind) {
    case MC_PERMISSION_MICROPHONE: pane = @"Privacy_Microphone"; break;
    case MC_PERMISSION_CAMERA: pane = @"Privacy_Camera"; break;
    case MC_PERMISSION_SCREEN: pane = @"Privacy_ScreenCapture"; break;
    case MC_PERMISSION_INPUT: pane = @"Privacy_Accessibility"; break;
    default: return;
  }
  NSURL* url = [NSURL
      URLWithString:[@"x-apple.systempreferences:com.apple.preference.security?"
                        stringByAppendingString:pane]];
  [NSWorkspace.sharedWorkspace openURL:url];
}

// ---- displays ----

int displays(mc_display* out, int capacity) {
  CGDirectDisplayID ids[16];
  uint32_t count = 0;
  if (CGGetActiveDisplayList(16, ids, &count) != kCGErrorSuccess) return 0;
  int written = 0;
  for (uint32_t i = 0; i < count && written < capacity; i++) {
    const CGRect bounds = CGDisplayBounds(ids[i]);
    mc_display& display = out[written++];
    display = {};
    display.id = ids[i];
    display.x = bounds.origin.x;
    display.y = bounds.origin.y;
    display.width = bounds.size.width;
    display.height = bounds.size.height;
    display.pixel_width = static_cast<int32_t>(bounds.size.width);
    display.pixel_height = static_cast<int32_t>(bounds.size.height);
    if (CGDisplayModeRef mode = CGDisplayCopyDisplayMode(ids[i])) {
      display.pixel_width = static_cast<int32_t>(CGDisplayModeGetPixelWidth(mode));
      display.pixel_height = static_cast<int32_t>(CGDisplayModeGetPixelHeight(mode));
      CGDisplayModeRelease(mode);
    }
    display.primary = CGDisplayIsMain(ids[i]) ? 1 : 0;
  }
  return written;
}

// ---- screen capture ----

// Outlives the stream's own queue: a late callback finds no owner and returns.
struct CaptureSink {
  std::mutex mutex;
  ScreenFrame on_frame;
  std::function<void()> on_ended;
  std::vector<uint8_t> last;
  int width = 0;
  int height = 0;
  CFAbsoluteTime sent_at = 0;

  void close() {
    std::lock_guard<std::mutex> lock(mutex);
    on_frame = nullptr;
    on_ended = nullptr;
  }

  void push(CVPixelBufferRef pixels) {
    std::lock_guard<std::mutex> lock(mutex);
    if (!on_frame) return;
    if (CVPixelBufferLockBaseAddress(pixels, kCVPixelBufferLock_ReadOnly) !=
        kCVReturnSuccess) {
      return;
    }
    width = static_cast<int>(CVPixelBufferGetWidth(pixels)) & ~1;
    height = static_cast<int>(CVPixelBufferGetHeight(pixels)) & ~1;
    const size_t luma = static_cast<size_t>(width) * height;
    last.resize(luma + luma / 2);
    const auto* y = static_cast<const uint8_t*>(CVPixelBufferGetBaseAddressOfPlane(pixels, 0));
    const auto* uv = static_cast<const uint8_t*>(CVPixelBufferGetBaseAddressOfPlane(pixels, 1));
    const size_t y_stride = CVPixelBufferGetBytesPerRowOfPlane(pixels, 0);
    const size_t uv_stride = CVPixelBufferGetBytesPerRowOfPlane(pixels, 1);
    for (int row = 0; row < height; row++) {
      std::memcpy(last.data() + static_cast<size_t>(row) * width, y + row * y_stride, width);
    }
    uint8_t* u_out = last.data() + luma;
    uint8_t* v_out = u_out + luma / 4;
    for (int row = 0; row < height / 2; row++) {
      const uint8_t* line = uv + row * uv_stride;
      for (int column = 0; column < width / 2; column++) {
        *u_out++ = line[column * 2];
        *v_out++ = line[column * 2 + 1];
      }
    }
    CVPixelBufferUnlockBaseAddress(pixels, kCVPixelBufferLock_ReadOnly);
    sent_at = CFAbsoluteTimeGetCurrent();
    on_frame(last.data(), width, height);
  }

  // A still screen produces no frames, but a peer that lost one needs another.
  void repeat() {
    std::lock_guard<std::mutex> lock(mutex);
    if (!on_frame || last.empty() || CFAbsoluteTimeGetCurrent() - sent_at < 0.4) return;
    sent_at = CFAbsoluteTimeGetCurrent();
    on_frame(last.data(), width, height);
  }

  void ended() {
    std::function<void()> notify;
    {
      std::lock_guard<std::mutex> lock(mutex);
      notify = std::exchange(on_ended, nullptr);
    }
    if (notify) notify();
  }
};

}  // namespace mc

API_AVAILABLE(macos(12.3))
@interface MithkaScreenOutput : NSObject <SCStreamOutput, SCStreamDelegate>
@property(nonatomic) std::shared_ptr<mc::CaptureSink> sink;
@end

@implementation MithkaScreenOutput
- (void)stream:(SCStream*)stream
    didOutputSampleBuffer:(CMSampleBufferRef)sample
                   ofType:(SCStreamOutputType)type {
  if (type != SCStreamOutputTypeScreen || !CMSampleBufferIsValid(sample)) return;
  CVPixelBufferRef pixels = CMSampleBufferGetImageBuffer(sample);
  if (pixels != nullptr) self.sink->push(pixels);
}
- (void)stream:(SCStream*)stream didStopWithError:(NSError*)error {
  self.sink->ended();
}
@end

namespace mc {

class API_AVAILABLE(macos(14.0)) MacScreenCapture final : public ScreenCapture {
 public:
  ~MacScreenCapture() override {
    sink_->close();
    if (timer_ != nil) dispatch_source_cancel(timer_);
    if (stream_ != nil) {
      // The object stays alive until the system confirms the stop.
      SCStream* stream = stream_;
      MithkaScreenOutput* output = output_;
      [stream stopCaptureWithCompletionHandler:^(NSError*) {
        (void)output;
      }];
    }
  }

  bool start(CGDirectDisplayID display_id, int width, int height, int fps,
             ScreenFrame on_frame, std::function<void()> on_ended, std::string* error) {
    sink_->on_frame = std::move(on_frame);
    sink_->on_ended = std::move(on_ended);
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    __block SCShareableContent* content = nil;
    [SCShareableContent getShareableContentWithCompletionHandler:^(
                            SCShareableContent* found, NSError*) {
      content = found;
      dispatch_semaphore_signal(done);
    }];
    const auto limit = dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC);
    if (dispatch_semaphore_wait(done, limit) != 0 || content == nil) {
      *error = "permission";
      return false;
    }
    SCDisplay* target = nil;
    for (SCDisplay* display in content.displays) {
      if (display.displayID == display_id) target = display;
    }
    if (target == nil) {
      *error = "display not found";
      return false;
    }
    SCStreamConfiguration* config = [[SCStreamConfiguration alloc] init];
    config.width = width;
    config.height = height;
    config.minimumFrameInterval = CMTimeMake(1, fps);
    config.pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange;
    config.colorMatrix = kCGDisplayStreamYCbCrMatrix_ITU_R_601_4;
    // Fill the picture even after the resolution changes: with bars around it,
    // the controller's clicks would land beside what they see.
    config.preservesAspectRatio = NO;
    config.showsCursor = YES;
    config.capturesAudio = NO;
    config.queueDepth = 5;
    output_ = [[MithkaScreenOutput alloc] init];
    output_.sink = sink_;
    stream_ = [[SCStream alloc]
        initWithFilter:[[SCContentFilter alloc] initWithDisplay:target excludingWindows:@[]]
         configuration:config
              delegate:output_];
    dispatch_queue_t queue =
        dispatch_queue_create("ad.neko.mithka.screen", DISPATCH_QUEUE_SERIAL);
    if (![stream_ addStreamOutput:output_
                             type:SCStreamOutputTypeScreen
               sampleHandlerQueue:queue
                            error:nil]) {
      stream_ = nil;
      *error = "screen capture unavailable";
      return false;
    }
    __block bool started = false;
    dispatch_semaphore_t ready = dispatch_semaphore_create(0);
    [stream_ startCaptureWithCompletionHandler:^(NSError* failure) {
      started = failure == nil;
      dispatch_semaphore_signal(ready);
    }];
    if (dispatch_semaphore_wait(ready, dispatch_time(DISPATCH_TIME_NOW,
                                                     5 * NSEC_PER_SEC)) != 0 ||
        !started) {
      stream_ = nil;
      *error = "permission";
      return false;
    }
    timer_ = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, queue);
    dispatch_source_set_timer(timer_, DISPATCH_TIME_NOW, NSEC_PER_SEC / 2,
                              NSEC_PER_SEC / 20);
    auto sink = sink_;
    dispatch_source_set_event_handler(timer_, ^{
      sink->repeat();
    });
    dispatch_resume(timer_);
    return true;
  }

 private:
  std::shared_ptr<CaptureSink> sink_ = std::make_shared<CaptureSink>();
  SCStream* stream_ = nil;
  MithkaScreenOutput* output_ = nil;
  dispatch_source_t timer_ = nil;
};

bool system_picks_screen() { return false; }

std::unique_ptr<ScreenCapture> start_screen_capture(int64_t display, int width, int height,
                                                    int fps, bool, ScreenFrame on_frame,
                                                    std::function<void()> on_ended,
                                                    const std::atomic<bool>&,
                                                    std::string* error) {
  if (@available(macOS 14.0, *)) {
    if (!CGPreflightScreenCaptureAccess()) {
      *error = "permission";
      return nullptr;
    }
    auto capture = std::make_unique<MacScreenCapture>();
    if (!capture->start(static_cast<CGDirectDisplayID>(display), width, height, fps,
                        std::move(on_frame), std::move(on_ended), error)) {
      return nullptr;
    }
    return capture;
  }
  *error = "unsupported";
  return nullptr;
}

// ---- voice ----

// The engine opens the raw microphone and speaker without echo cancellation.
// Apple's voice-processing unit runs both sides together, which is what lets it
// remove the peer's own voice from the microphone.
class MacVoiceIO final : public VoiceIO {
 public:
  explicit MacVoiceIO(std::function<void(const int16_t*)> on_samples)
      : on_samples_(std::move(on_samples)) {}

  ~MacVoiceIO() override {
    if (unit_ == nullptr) return;
    AudioOutputUnitStop(unit_);
    AudioUnitUninitialize(unit_);
    AudioComponentInstanceDispose(unit_);
  }

  bool start() {
    AudioComponentDescription description{};
    description.componentType = kAudioUnitType_Output;
    description.componentSubType = kAudioUnitSubType_VoiceProcessingIO;
    description.componentManufacturer = kAudioUnitManufacturer_Apple;
    AudioComponent component = AudioComponentFindNext(nullptr, &description);
    if (component == nullptr || AudioComponentInstanceNew(component, &unit_) != noErr) {
      unit_ = nullptr;
      return false;
    }
    AudioStreamBasicDescription format{};
    format.mSampleRate = 48000;
    format.mFormatID = kAudioFormatLinearPCM;
    format.mFormatFlags = kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked |
                          kAudioFormatFlagIsNonInterleaved;
    format.mBitsPerChannel = 32;
    format.mChannelsPerFrame = 1;
    format.mFramesPerPacket = 1;
    format.mBytesPerFrame = sizeof(float);
    format.mBytesPerPacket = sizeof(float);
    const AURenderCallbackStruct output{&MacVoiceIO::render_output, this};
    const AURenderCallbackStruct input{&MacVoiceIO::render_input, this};
    if (@available(macOS 14.0, *)) {
      // Leave the user's other audio alone; the default turns it well down.
      AUVoiceIOOtherAudioDuckingConfiguration ducking{};
      ducking.mEnableAdvancedDucking = false;
      ducking.mDuckingLevel = kAUVoiceIOOtherAudioDuckingLevelMin;
      AudioUnitSetProperty(unit_, kAUVoiceIOProperty_OtherAudioDuckingConfiguration,
                           kAudioUnitScope_Global, 0, &ducking, sizeof(ducking));
    }
    return set(kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 0, format) &&
           set(kAudioUnitProperty_StreamFormat, kAudioUnitScope_Output, 1, format) &&
           set(kAudioUnitProperty_SetRenderCallback, kAudioUnitScope_Input, 0, output) &&
           set(kAudioOutputUnitProperty_SetInputCallback, kAudioUnitScope_Global, 0,
               input) &&
           AudioUnitInitialize(unit_) == noErr && AudioOutputUnitStart(unit_) == noErr;
  }

  void play(const int16_t* samples, size_t count) override {
    std::lock_guard<std::mutex> lock(mutex_);
    pending_.insert(pending_.end(), samples, samples + count);
    // 200 ms: beyond that the peer would only fall further behind.
    constexpr size_t kLimit = 9600;
    if (pending_.size() > kLimit) {
      pending_.erase(pending_.begin(), pending_.end() - kLimit / 2);
    }
  }

 private:
  template <typename T>
  bool set(AudioUnitPropertyID property, AudioUnitScope scope, AudioUnitElement element,
           const T& value) {
    return AudioUnitSetProperty(unit_, property, scope, element, &value, sizeof(T)) == noErr;
  }

  static OSStatus render_output(void* context, AudioUnitRenderActionFlags* flags,
                                const AudioTimeStamp*, UInt32, UInt32 frames,
                                AudioBufferList* buffers) {
    auto* self = static_cast<MacVoiceIO*>(context);
    auto* out = static_cast<float*>(buffers->mBuffers[0].mData);
    size_t available = 0;
    {
      std::lock_guard<std::mutex> lock(self->mutex_);
      available = std::min<size_t>(frames, self->pending_.size());
      for (size_t i = 0; i < available; i++) out[i] = self->pending_[i] / 32768.0f;
      self->pending_.erase(self->pending_.begin(),
                           self->pending_.begin() + static_cast<long>(available));
    }
    std::fill(out + available, out + frames, 0.0f);
    if (available == 0) *flags |= kAudioUnitRenderAction_OutputIsSilence;
    return noErr;
  }

  static OSStatus render_input(void* context, AudioUnitRenderActionFlags* flags,
                               const AudioTimeStamp* time, UInt32, UInt32 frames,
                               AudioBufferList*) {
    auto* self = static_cast<MacVoiceIO*>(context);
    self->captured_.resize(frames);
    AudioBufferList list{};
    list.mNumberBuffers = 1;
    list.mBuffers[0].mNumberChannels = 1;
    list.mBuffers[0].mDataByteSize = frames * sizeof(float);
    list.mBuffers[0].mData = self->captured_.data();
    const OSStatus status = AudioUnitRender(self->unit_, flags, time, 1, frames, &list);
    if (status != noErr) return status;
    for (UInt32 i = 0; i < frames; i++) {
      const float sample = std::min(1.0f, std::max(-1.0f, self->captured_[i]));
      self->chunk_[self->filled_++] = static_cast<int16_t>(std::lround(sample * 32767.0f));
      if (self->filled_ == kChunk) {
        self->filled_ = 0;
        self->on_samples_(self->chunk_);
      }
    }
    return noErr;
  }

  static constexpr size_t kChunk = 480;
  AudioUnit unit_ = nullptr;
  std::function<void(const int16_t*)> on_samples_;
  std::mutex mutex_;
  std::vector<int16_t> pending_;
  std::vector<float> captured_;
  int16_t chunk_[kChunk] = {};
  size_t filled_ = 0;
};

std::unique_ptr<VoiceIO> start_voice_io(std::function<void(const int16_t*)> on_samples) {
  if (permission(MC_PERMISSION_MICROPHONE) != MC_PERMISSION_GRANTED) return nullptr;
  auto voice = std::make_unique<MacVoiceIO>(std::move(on_samples));
  if (!voice->start()) return nullptr;
  return voice;
}

// ---- input ----

namespace {

CGEventSourceRef event_source() {
  static CGEventSourceRef source = [] {
    CGEventSourceRef created = CGEventSourceCreate(kCGEventSourceStateHIDSystemState);
    // Without this the local mouse freezes briefly after each posted event.
    if (created != nullptr) CGEventSourceSetLocalEventsSuppressionInterval(created, 0);
    return created;
  }();
  return source;
}

std::set<int> pressed_modifiers;
std::set<int> pressed_buttons;
int click_count = 0;
int click_button = -1;
CFAbsoluteTime click_time = 0;
CGPoint click_point{};
double scroll_remainder_x = 0;
double scroll_remainder_y = 0;

CGEventFlags modifier_flag(int code) {
  switch (code) {
    case 0x36: case 0x37: return kCGEventFlagMaskCommand;
    case 0x38: case 0x3C: return kCGEventFlagMaskShift;
    case 0x3A: case 0x3D: return kCGEventFlagMaskAlternate;
    case 0x3B: case 0x3E: return kCGEventFlagMaskControl;
    case 0x3F: return kCGEventFlagMaskSecondaryFn;
    default: return 0;
  }
}

CGEventFlags current_modifiers() {
  uint64_t flags = 0;
  for (const int code : pressed_modifiers) flags |= modifier_flag(code);
  return static_cast<CGEventFlags>(flags);
}

void post(CGEventRef event) {
  if (event == nullptr) return;
  CGEventPost(kCGHIDEventTap, event);
  CFRelease(event);
}

}  // namespace

void input_move(double x, double y) {
  CGEventType type = kCGEventMouseMoved;
  CGMouseButton button = kCGMouseButtonLeft;
  if (pressed_buttons.count(0) != 0) {
    type = kCGEventLeftMouseDragged;
  } else if (pressed_buttons.count(1) != 0) {
    type = kCGEventRightMouseDragged;
    button = kCGMouseButtonRight;
  } else if (!pressed_buttons.empty()) {
    type = kCGEventOtherMouseDragged;
    button = static_cast<CGMouseButton>(*pressed_buttons.begin());
  }
  CGEventRef event =
      CGEventCreateMouseEvent(event_source(), type, CGPointMake(x, y), button);
  if (event != nullptr) CGEventSetFlags(event, current_modifiers());
  post(event);
}

void input_button(int button, bool down, double x, double y) {
  const CGPoint point = CGPointMake(x, y);
  CGEventType type;
  if (button == 0) {
    type = down ? kCGEventLeftMouseDown : kCGEventLeftMouseUp;
  } else if (button == 1) {
    type = down ? kCGEventRightMouseDown : kCGEventRightMouseUp;
  } else {
    type = down ? kCGEventOtherMouseDown : kCGEventOtherMouseUp;
  }
  if (down) {
    pressed_buttons.insert(button);
    // Posted events carry no click count of their own; double-clicks need it.
    const CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    const bool repeated = button == click_button &&
                          now - click_time <= NSEvent.doubleClickInterval &&
                          std::fabs(point.x - click_point.x) < 4 &&
                          std::fabs(point.y - click_point.y) < 4;
    click_count = repeated ? click_count + 1 : 1;
    click_button = button;
    click_time = now;
    click_point = point;
  } else {
    pressed_buttons.erase(button);
  }
  CGEventRef event = CGEventCreateMouseEvent(event_source(), type, point,
                                             static_cast<CGMouseButton>(button));
  if (event != nullptr) {
    CGEventSetIntegerValueField(event, kCGMouseEventClickState, click_count);
    CGEventSetFlags(event, current_modifiers());
  }
  post(event);
}

void input_scroll(double dx, double dy) {
  scroll_remainder_x += dx;
  scroll_remainder_y += dy;
  const auto whole_x = static_cast<int32_t>(scroll_remainder_x);
  const auto whole_y = static_cast<int32_t>(scroll_remainder_y);
  if (whole_x == 0 && whole_y == 0) return;
  scroll_remainder_x -= whole_x;
  scroll_remainder_y -= whole_y;
  CGEventRef event = CGEventCreateScrollWheelEvent(
      event_source(), kCGScrollEventUnitPixel, 2, -whole_y, -whole_x);
  if (event != nullptr) CGEventSetFlags(event, current_modifiers());
  post(event);
}

void input_key(int code, bool down) {
  if (code < 0 || code > 0x7F) return;
  const bool modifier = modifier_flag(code) != 0;
  if (modifier) {
    if (down) {
      pressed_modifiers.insert(code);
    } else {
      pressed_modifiers.erase(code);
    }
  }
  CGEventRef event =
      CGEventCreateKeyboardEvent(event_source(), static_cast<CGKeyCode>(code), down);
  if (event == nullptr) return;
  // Arrow and function keys keep the marker bits the system gave them.
  const uint64_t own = CGEventGetFlags(event) & (static_cast<uint64_t>(kCGEventFlagMaskNumericPad) |
                                                 (modifier ? 0 : static_cast<uint64_t>(kCGEventFlagMaskSecondaryFn)));
  CGEventSetFlags(event, static_cast<CGEventFlags>(own | current_modifiers()));
  post(event);
}

}  // namespace mc
