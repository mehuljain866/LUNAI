// SPDX-License-Identifier: GPL-3.0-or-later
// Private class layouts, stream properties and callback signatures were
// observed at the provider boundary on the iPhone14,7 guest.
// The iOS 27 ModuleInfo and output-negotiation contract is cross-checked
// against OneiOS (MIT); see docs/THIRD_PARTY_NOTICES.md. The Android bridge
// remains this fork's own full-resolution NV12 transport.
#include <Accelerate/Accelerate.h>
#include <CoreFoundation/CoreFoundation.h>
#include <CoreMedia/CMFormatDescription.h>
#include <CoreMedia/CMSync.h>
#include <CoreVideo/CoreVideo.h>
#import <Foundation/Foundation.h>
#include <errno.h>
#include <fcntl.h>
#include <math.h>
#include <poll.h>
#include <pthread.h>
#include <stdio.h>
#include <string.h>
#include <sys/socket.h>
#include <time.h>
#include <unistd.h>

#define PF_420V 0x34323076u
#define PF_420F 0x34323066u
#define PF_BVC8 0x62766338u /* iOS 27 sensor-raw graph's regrouped Bayer-compatible format */
#define PF_BXC8 0x62786338u
#define PF_BGG4 0x62676734u
#define PF_RGG4 0x72676734u
#define PF_GBR4 0x67627234u
#define PF_GRB4 0x67726234u
#define PF_BGP2 0x62677032u
#define PF_BP16 0x62703136u
#define PF_L008 0x4c303038u

#define TORCH_DEVICE "/dev/idroid-torch"
#define TORCH_REQUEST_MAGIC 0x52544449u /* 'IDTR' */
#define TORCH_STATUS_MAGIC 0x53544449u  /* 'IDTS' */
#define TORCH_REQUEST_OFF 0u
#define TORCH_REQUEST_ON 1u
#define TORCH_FLAG_AVAILABLE (1u << 0)
#define TORCH_FLAG_ON (1u << 1)
#define TORCH_FLAG_HAS_FLASH (1u << 2)
#define TORCH_FLAG_KNOWN (1u << 3)
#define TORCH_FLAG_BRIDGE_ENABLED (1u << 4)

struct __attribute__((packed)) TorchRequest {
  uint32_t magic;
  uint32_t on;
  float level;
};

struct __attribute__((packed)) TorchStatus {
  uint32_t magic;
  uint32_t flags;
  uint32_t max_strength;
  float level;
};
extern int CMDerivedObjectCreate(CFAllocatorRef, const void *, const void *,
                                 CFTypeRef *);
extern const void *FigCaptureDeviceGetClassID(void),
    *FigCaptureStreamGetClassID(void);
extern const void *FigCaptureSynchronizedStreamsGroupGetClassID(void);
extern void *CMBaseObjectGetDerivedStorage(CFTypeRef);

typedef int (*CopyProperty)(CFTypeRef, CFStringRef, CFAllocatorRef,
                            CFTypeRef *);
typedef int (*SetProperty)(CFTypeRef, CFStringRef, CFTypeRef);
struct Base {
  uintptr_t version;
  size_t storage;
  void *equal;
  int (*invalidate)(CFTypeRef);
  void (*finalize)(CFTypeRef);
  void *description;
  CopyProperty copy;
  SetProperty set;
  void *barrier, *protocols;
};
struct Table {
  const void *reserved;
  const struct Base *base;
  const void *methods;
};
enum LensKind {
  LENS_BACK = 0,
  LENS_BACK_ULTRAWIDE = 1,
  LENS_FRONT = 2,
};

struct StreamState {
  pthread_mutex_t lock;
  pthread_cond_t done;
  bool lockInit;
  NSMutableDictionary *properties;
  bool hasStillOutput;
  int width, height;
  enum LensKind lens;
  float zoom;
  int control; /* fd + 1 while active, zero-initialized by Core Media */
  int torchFd; /* /dev/idroid-torch fd + 1 while active */
  float torchLevel;
  bool torchConfirmedOn;
  uint64_t torchOnDeadlineNs;
  bool torchStatusValid;
  struct TorchStatus torchStatus;
  uint64_t torchGen;
  uint64_t session;
  bool pumping;
  pthread_t pumpThread;
  bool hasPumpThread;
};

static NSString *stream_port_type(enum LensKind lens) {
  switch (lens) {
  case LENS_FRONT: return @"PortTypeFront";
  case LENS_BACK_ULTRAWIDE: return @"PortTypeBackSuperWide";
  default: return @"PortTypeBack";
  }
}

static NSString *stream_unique_id(enum LensKind lens) {
  switch (lens) {
  case LENS_FRONT: return @"Front Camera";
  case LENS_BACK_ULTRAWIDE: return @"Back Ultra Wide Camera";
  default: return @"Back Camera";
  }
}

static const char *stream_device_path(enum LensKind lens) {
  switch (lens) {
  case LENS_FRONT: return "/dev/idroid-camera-front-stream";
  case LENS_BACK_ULTRAWIDE: return "/dev/idroid-camera-ultrawide-stream";
  default: return "/dev/idroid-camera-stream";
  }
}

/* Sensor IDs come from this guest's D27/CameraSetup.plist DefaultSensorIDs,
 * not from another iPhone model's ISP profile. */
static uint32_t stream_sensor_id(enum LensKind lens) {
  switch (lens) {
  case LENS_BACK_ULTRAWIDE: return 0x0772;
  case LENS_FRONT: return 0x0714;
  default: return 0x0703;
  }
}

static NSDictionary *stream_module_info(enum LensKind lens) {
  NSNumber *sensor = @(stream_sensor_id(lens));
  return @{
    @"sensorID" : sensor,
    @"ModuleLensID" : sensor,
    @"ModuleActuatorID" : sensor,
    @"ModuleIntegratorID" : sensor,
    @"ModuleFocusID" : @1,
    @"ModuleIRFilterID" : @0
  };
}

static void log_unhandled_key(const char *op, CFStringRef k) {
  static pthread_mutex_t seenLock = PTHREAD_MUTEX_INITIALIZER;
  static NSMutableSet *seen = nil;
  if (!k) return;
  NSString *entry = [NSString stringWithFormat:@"%s:%@", op, (NSString *)k];
  pthread_mutex_lock(&seenLock);
  if (!seen) seen = [[NSMutableSet alloc] init];
  BOOL added = ![seen containsObject:entry];
  if (added) [seen addObject:entry];
  pthread_mutex_unlock(&seenLock);
  if (added) fprintf(stderr, "camera-provider %s\n", [entry UTF8String]);
}

static bool send_zoom_cmd(int fd, float zoom) {
  uint8_t pkt[5];
  pkt[0] = 2;
  memcpy(pkt + 1, &zoom, sizeof(zoom));
  ssize_t n;
  do {
    n = send(fd, pkt, sizeof(pkt), MSG_DONTWAIT);
  } while (n < 0 && errno == EINTR);
  return n == (ssize_t)sizeof(pkt);
}

static uint64_t torch_now_ns(void) {
  struct timespec ts;
  if (clock_gettime(CLOCK_MONOTONIC, &ts) != 0) return 0;
  return (uint64_t)ts.tv_sec * 1000000000ULL + (uint64_t)ts.tv_nsec;
}

static bool torch_read_status(int fd, struct TorchStatus *out) {
  bool got = false;
  for (;;) {
    struct TorchStatus st;
    ssize_t n;
    do {
      n = read(fd, &st, sizeof(st));
    } while (n < 0 && errno == EINTR);
    if (n != (ssize_t)sizeof(st)) break;
    if (st.magic == TORCH_STATUS_MAGIC) {
      if (out) *out = st;
      got = true;
    }
  }
  return got;
}

static void torch_reconcile_status_locked(struct StreamState *state,
                                          const struct TorchStatus *st,
                                          uint64_t now) {
  state->torchStatus = *st;
  state->torchStatusValid = true;
  const bool usable = (st->flags & TORCH_FLAG_HAS_FLASH) &&
                      (st->flags & TORCH_FLAG_AVAILABLE);
  if (!usable) {
    state->torchLevel = 0.0f;
    state->torchConfirmedOn = false;
    state->torchOnDeadlineNs = 0;
    return;
  }
  if (st->flags & TORCH_FLAG_ON) {
    if (state->torchLevel > 0.0f) state->torchConfirmedOn = true;
    return;
  }
  if (state->torchLevel > 0.0f &&
      (state->torchConfirmedOn || now >= state->torchOnDeadlineNs)) {
    state->torchLevel = 0.0f;
    state->torchConfirmedOn = false;
    state->torchOnDeadlineNs = 0;
  }
}

static void torch_drain_locked(struct StreamState *state, int fd) {
  const uint64_t now = torch_now_ns();
  for (;;) {
    struct TorchStatus st;
    ssize_t n;
    do {
      n = read(fd, &st, sizeof(st));
    } while (n < 0 && errno == EINTR);
    if (n == 0) {
      state->torchLevel = 0.0f;
      state->torchConfirmedOn = false;
      state->torchOnDeadlineNs = 0;
      break;
    }
    if (n != (ssize_t)sizeof(st)) break;
    if (st.magic == TORCH_STATUS_MAGIC)
      torch_reconcile_status_locked(state, &st, now);
  }
  if (state->torchLevel > 0.0f && !state->torchConfirmedOn &&
      state->torchStatusValid && !(state->torchStatus.flags & TORCH_FLAG_ON) &&
      now >= state->torchOnDeadlineNs) {
    state->torchLevel = 0.0f;
    state->torchOnDeadlineNs = 0;
  }
}

static bool torch_status_supports_flash(const struct TorchStatus *st) {
  // Once the host has reported hardware capability, follow TORCH_FLAG_HAS_FLASH.
  // Before the first Android report arrives, advertise TorchLevel only when the
  // host torch listener (--torch-socket) is actually active; suppress it when disabled.
  if (st->flags & TORCH_FLAG_KNOWN)
    return (st->flags & TORCH_FLAG_HAS_FLASH) != 0;
  return (st->flags & TORCH_FLAG_BRIDGE_ENABLED) != 0;
}

static bool torch_host_has_flash(struct StreamState *state) {
  if (state->lens != LENS_BACK || !state->lockInit) return false;
  pthread_mutex_lock(&state->lock);
  if (state->torchFd) {
    torch_drain_locked(state, state->torchFd - 1);
    if (state->torchStatusValid) {
      bool has = torch_status_supports_flash(&state->torchStatus);
      pthread_mutex_unlock(&state->lock);
      return has;
    }
  }
  pthread_mutex_unlock(&state->lock);

  int fd = open(TORCH_DEVICE, O_RDONLY | O_CLOEXEC | O_NONBLOCK);
  if (fd < 0) return false;
  struct pollfd pfd = {fd, POLLIN, 0};
  int pr;
  do {
    pr = poll(&pfd, 1, 20);
  } while (pr < 0 && errno == EINTR);
  struct TorchStatus st;
  bool ok = torch_read_status(fd, &st);
  close(fd);
  return ok && torch_status_supports_flash(&st);
}

static bool torch_send_request(int fd, uint32_t on, float level) {
  struct TorchRequest req = {TORCH_REQUEST_MAGIC, on, level};
  ssize_t n;
  do {
    n = send(fd, &req, sizeof(req), MSG_DONTWAIT);
  } while (n < 0 && errno == EINTR);
  return n == (ssize_t)sizeof(req);
}

static int torch_set_level(struct StreamState *state, CFTypeRef v) {
  if (state->lens != LENS_BACK) return -12784;
  if (!state->lockInit) return -12780;
  if (!v || ![(id)v isKindOfClass:[NSNumber class]]) return -12780;
  float level = [(NSNumber *)v floatValue];
  if (isnan(level) || isinf(level) || level < 0.0f || level > 1.0f) return -12780;

  if (level <= 0.0f) {
    int fd = -1;
    pthread_mutex_lock(&state->lock);
    state->torchGen++;
    if (state->torchFd) {
      fd = state->torchFd - 1;
      torch_drain_locked(state, fd);
      (void)torch_send_request(fd, TORCH_REQUEST_OFF, 0.0f);
      state->torchFd = 0;
    }
    state->torchLevel = 0.0f;
    state->torchConfirmedOn = false;
    state->torchOnDeadlineNs = 0;
    state->torchStatusValid = false;
    pthread_mutex_unlock(&state->lock);
    if (fd >= 0) {
      close(fd);
      return 0;
    }
    return torch_host_has_flash(state) ? 0 : -12784;
  }

  pthread_mutex_lock(&state->lock);
  int fd = state->torchFd ? state->torchFd - 1 : -1;
  uint64_t gen = state->torchGen;
  int closeFd = -1;
  if (fd < 0) {
    pthread_mutex_unlock(&state->lock);
    int openedFd = open(TORCH_DEVICE, O_RDWR | O_CLOEXEC | O_NONBLOCK);
    if (openedFd < 0) return -12780;
    struct pollfd pfd = {openedFd, POLLIN, 0};
    int pr;
    do {
      pr = poll(&pfd, 1, 20);
    } while (pr < 0 && errno == EINTR);
    struct TorchStatus openedStatus;
    bool openedStatusValid = torch_read_status(openedFd, &openedStatus);

    pthread_mutex_lock(&state->lock);
    if (state->torchGen != gen) {
      // A concurrent OFF or stream stop superseded this ON while opening.
      pthread_mutex_unlock(&state->lock);
      close(openedFd);
      return -12780;
    }
    if (state->torchFd) {
      fd = state->torchFd - 1;
      closeFd = openedFd;
    } else {
      fd = openedFd;
      state->torchFd = fd + 1;
      state->torchStatusValid = openedStatusValid;
      if (openedStatusValid) state->torchStatus = openedStatus;
    }
  }

  torch_drain_locked(state, fd);
  if (state->torchStatusValid &&
      (!(state->torchStatus.flags & TORCH_FLAG_HAS_FLASH) ||
       !(state->torchStatus.flags & TORCH_FLAG_AVAILABLE))) {
    int err = torch_status_supports_flash(&state->torchStatus) ? -12780 : -12784;
    state->torchFd = 0;
    state->torchLevel = 0.0f;
    state->torchConfirmedOn = false;
    state->torchOnDeadlineNs = 0;
    state->torchStatusValid = false;
    pthread_mutex_unlock(&state->lock);
    close(fd);
    if (closeFd >= 0) close(closeFd);
    return err;
  }
  bool ok = torch_send_request(fd, TORCH_REQUEST_ON, level);
  if (!ok) {
    state->torchFd = 0;
    state->torchLevel = 0.0f;
    state->torchConfirmedOn = false;
    state->torchOnDeadlineNs = 0;
    state->torchStatusValid = false;
    pthread_mutex_unlock(&state->lock);
    close(fd);
    if (closeFd >= 0) close(closeFd);
    return -12780;
  }
  state->torchLevel = level;
  state->torchConfirmedOn =
      state->torchStatusValid && (state->torchStatus.flags & TORCH_FLAG_ON) != 0;
  state->torchOnDeadlineNs = torch_now_ns() + 500000000ULL;
  pthread_mutex_unlock(&state->lock);
  if (closeFd >= 0) close(closeFd);
  return 0;
}

static NSDictionary *video_output_info(int width, int height) {
  return @{
    @"NativeWidth" : @(width),
    @"NativeHeight" : @(height),
    @"MaxDownscaleFactor" : @32,
    @"MaxScaleFactor" : @1,
    @"MinScaleFactor" : @(1.0 / 32.0),
    @"OutputWidthAlignmentRequirement" : @16,
    @"SupportedPixelFormats" : @[ @(PF_420V), @(PF_420F) ]
  };
}

static NSDictionary *raw_output_info(int width, int height) {
  return @{
    @"NativeWidth" : @(width),
    @"NativeHeight" : @(height),
    @"MaxDownscaleFactor" : @32,
    @"MaxScaleFactor" : @1,
    @"MinScaleFactor" : @(1.0 / 32.0),
    @"OutputWidthAlignmentRequirement" : @16,
    // These are graph-negotiation formats only. The Android camera supplies processed NV12,
    // not Bayer; raw outputs are passive and never receive fabricated sensor-raw frames.
    @"SupportedPixelFormats" : @[
      @(PF_BVC8), @(PF_BXC8), @(PF_BGG4), @(PF_RGG4),
      @(PF_GBR4), @(PF_GRB4), @(PF_BGP2), @(PF_BP16),
      @(PF_420F), @(PF_420V)
    ]
  };
}

static NSDictionary *metadata_feature_cap(int width, int height,
                                            uint32_t pixelFormat,
                                            BOOL postLTM) {
  NSMutableDictionary *cap = [@{
    @"MaxOutputDimensions" : @{ @"width" : @(width), @"height" : @(height) },
    @"SupportedPixelFormats" : @[ @(pixelFormat) ]
  } mutableCopy];
  if (postLTM)
    cap[@"PostLTMThumbnailSupported"] = @YES;
  return cap;
}

static NSDictionary *metadata_output_info(void) {
  NSMutableDictionary *metadata = [NSMutableDictionary dictionary];
  metadata[@"LTMThumbnail"] = metadata_feature_cap(512, 384, PF_420F, YES);
  metadata[@"PreLTMThumbnail"] = metadata_feature_cap(512, 384, PF_420F, NO);
  metadata[@"PostColorProcessingThumbnail"] =
      metadata_feature_cap(512, 384, PF_420F, NO);
  for (NSString *key in @[
    @"HumanFullBodiesMask", @"HumanHairMask", @"HumanSkinsMask", @"SkyMask",
    @"FocusSegmentationMask", @"LightSourceMask", @"WeightSegmentMap"
  ]) {
    metadata[key] = metadata_feature_cap(512, 384, PF_L008, NO);
  }
  metadata[@"DetectedObjectsInfo"] = @{};
  return metadata;
}

static NSDictionary *output_configuration(int width, int height,
                                           uint32_t pixelFormat) {
  return @{
    @"Width" : @(width),
    @"Height" : @(height),
    @"PixelFormat" : @(pixelFormat),
    @"BufferPoolBytesPerRowAlignmentRequirement" : @64,
    @"BufferPoolPlaneAlignmentRequirement" : @64
  };
}

static NSDictionary *default_metadata_configuration(void) {
  NSMutableDictionary *metadata = [NSMutableDictionary dictionary];
  for (NSString *key in @[
    @"LTMThumbnailConfiguration", @"PreLTMThumbnailConfiguration",
    @"PostColorProcessingThumbnailConfiguration"
  ]) {
    metadata[key] = output_configuration(512, 384, PF_420F);
  }
  for (NSString *key in @[
    @"HumanFullBodiesMaskConfiguration", @"HumanHairMaskConfiguration",
    @"HumanSkinsMaskConfiguration", @"SkyMaskConfiguration",
    @"FocusSegmentationMaskConfiguration", @"LightSourceMaskConfiguration",
    @"WeightSegmentMapConfiguration"
  ]) {
    metadata[key] = output_configuration(512, 384, PF_L008);
  }
  return metadata;
}

static NSDictionary *default_output_configurations(struct StreamState *state) {
  const int w = state->width, h = state->height;
  NSDictionary *video = output_configuration(w, h, PF_420V);
  NSDictionary *raw = output_configuration(w, h, PF_BVC8);
  NSDictionary *grey = output_configuration(w, h, PF_L008);
  return @{
    @"PrimaryScaler" : video,
    @"SecondaryScaler" : video,
    @"StillImage" : video,
    @"IntermediateTap" : video,
    @"StillImageIntermediateTap" : video,
    @"StillImageRaw" : raw,
    @"Raw" : raw,
    @"StillImageQuadra" : raw,
    @"HueMap" : grey,
    @"FrontEndPyramidScale0" : video,
    @"FrontEndPyramidScale1" : video,
    @"SecureSurfaces" : video,
    @"Depth" : video,
    @"Metadata" : default_metadata_configuration()
  };
}

static NSDictionary *default_output_enabled(void) {
  return @{
    @"PrimaryScaler" : @YES,
    @"SecondaryScaler" : @NO,
    @"StillImage" : @NO,
    @"IntermediateTap" : @NO,
    @"StillImageIntermediateTap" : @NO,
    @"StillImageRaw" : @NO,
    @"Raw" : @NO,
    @"StillImageQuadra" : @NO,
    @"HueMap" : @NO,
    @"FrontEndPyramidScale0" : @NO,
    @"FrontEndPyramidScale1" : @NO,
    @"SecureSurfaces" : @NO,
    @"Depth" : @NO,
    @"Metadata" : @NO
  };
}

static NSDictionary *default_output_handlers(void) {
  NSMutableDictionary *handlers = [NSMutableDictionary dictionary];
  for (NSString *name in @[
    @"PrimaryScaler", @"SecondaryScaler", @"StillImage", @"IntermediateTap",
    @"StillImageIntermediateTap", @"StillImageRaw", @"Raw", @"StillImageQuadra",
    @"HueMap", @"FrontEndPyramidScale0", @"FrontEndPyramidScale1",
    @"SecureSurfaces", @"Depth", @"Metadata"
  ]) {
    handlers[name] = @{};
  }
  return handlers;
}

static NSDictionary *raw_pool_requirements(struct StreamState *state) {
  NSMutableDictionary *requirements = [NSMutableDictionary dictionary];
  requirements[(__bridge NSString *)kCVPixelBufferPoolMinimumBufferCountKey] = @3;
  requirements[(__bridge NSString *)kCVPixelBufferWidthKey] = @(state->width);
  requirements[(__bridge NSString *)kCVPixelBufferHeightKey] = @(state->height);
  requirements[(__bridge NSString *)kCVPixelBufferBytesPerRowAlignmentKey] = @64;
  requirements[(__bridge NSString *)kCVPixelBufferPlaneAlignmentKey] = @64;
  requirements[(__bridge NSString *)kCVPixelBufferPixelFormatTypeKey] = @(PF_BVC8);
  requirements[(__bridge NSString *)kCVPixelBufferIOSurfacePropertiesKey] = @{};
  return requirements;
}

static NSDictionary *merged_output_property(struct StreamState *state,
                                              CFStringRef key) {
  NSDictionary *defaults = nil;
  if (CFEqual(key, CFSTR("VideoOutputConfigurations")))
    defaults = default_output_configurations(state);
  else if (CFEqual(key, CFSTR("VideoOutputsEnabled")))
    defaults = default_output_enabled();
  else
    defaults = default_output_handlers();

  NSMutableDictionary *result = [defaults mutableCopy];
  pthread_mutex_lock(&state->lock);
  id stored = state->properties[(NSString *)key];
  if ([stored isKindOfClass:[NSDictionary class]])
    [result addEntriesFromDictionary:stored];
  pthread_mutex_unlock(&state->lock);

  // Metadata feature dictionaries are read back individually after a partial update.
  if (CFEqual(key, CFSTR("VideoOutputConfigurations"))) {
    NSDictionary *baseMetadata = default_metadata_configuration();
    NSDictionary *storedMetadata = result[@"Metadata"];
    if ([storedMetadata isKindOfClass:[NSDictionary class]]) {
      NSMutableDictionary *mergedMetadata = [baseMetadata mutableCopy];
      [mergedMetadata addEntriesFromDictionary:storedMetadata];
      result[@"Metadata"] = mergedMetadata;
    }
  }
  return result;
}

static int stream_copy(CFTypeRef o, CFStringRef k, CFAllocatorRef a,
                       CFTypeRef *out) {
  (void)a;
  *out = NULL;
  struct StreamState *state = CMBaseObjectGetDerivedStorage(o);
  NSDictionary *empty = [NSDictionary dictionary];
  NSDictionary *videoInfo = video_output_info(state->width, state->height);
  NSDictionary *rawInfo = raw_output_info(state->width, state->height);
  NSDictionary *greyInfo = @{
    @"NativeWidth" : @(state->width),
    @"NativeHeight" : @(state->height),
    @"SupportedPixelFormats" : @[ @(PF_L008), @(PF_420F), @(PF_420V) ]
  };
  NSDictionary *metadataInfo = metadata_output_info();
  NSDictionary *values = @{
    @"VideoOutputsColorInfo" : @{
      @"PrimaryScaler" : empty, @"SecondaryScaler" : empty,
      @"StillImage" : empty, @"IntermediateTap" : empty,
      @"StillImageIntermediateTap" : empty, @"StillImageRaw" : empty,
      @"Raw" : empty, @"StillImageQuadra" : empty, @"HueMap" : empty,
      @"FrontEndPyramidScale0" : empty, @"FrontEndPyramidScale1" : empty,
      @"SecureSurfaces" : empty, @"Depth" : empty, @"Metadata" : empty
    },
    @"MultipleOutputSupportEnabled" : @YES,
    @"MinimumFrameRate" : @15,
    @"MaximumFrameRate" : @30,
    @"SupportedColorSpaces" : @[ @0 ],
    @"FormatIndex" : @0,
    @"PortType" : stream_port_type(state->lens),
    @"UniqueID" : stream_unique_id(state->lens),
    @"ModuleInfo" : stream_module_info(state->lens),
    @"WhiteBalanceGain" : @{
      @"RedGain" : @4096, @"GreenGain" : @4096, @"BlueGain" : @4096
    },
    @"Apply3AWindowSettings" : @YES,
    @"AEWindowParams" : empty,
    @"AFWindowParams" : @[],
    @"MaxZoomFactor" : state->lens == LENS_BACK ? @5.0 : @1.0,
    // Sensor-raw negotiation used by iOS 27 Photo mode. The actual image still travels
    // through StillImage as full-resolution processed YUV; no fake Bayer pixels are sent.
    @"SensorRawOutputBufferPoolRequirements" : empty,
    @"ActiveNondisruptiveSwitchingFormatsSensorRawOutputBufferPoolRequirements" : empty,
    @"SensorRawOutputBufferPools" : empty,
    @"SensorRawOutputRetainedBufferCount" : @0,
    @"SensorRawOutputRetainedBufferCounts" : empty,
    @"MaximumFrameRateForSensorRawOutputBufferPoolRequirements" : @30,
    @"SceneClassifierVersion" : @0,
    @"HasAutoFocusPositionSensor" : @NO,
    @"DeferAdditionOfAttachments" : @NO,
    @"LTMThumbnailMetadataEnabled" : @NO,
    @"DeliverLTMThumbnailMetadataOnStreamingOutputs" : @NO
  };

  if (CFEqual(k, CFSTR("VideoOutputConfigurations")) ||
      CFEqual(k, CFSTR("VideoOutputsEnabled")) ||
      CFEqual(k, CFSTR("VideoOutputHandlers"))) {
    *out = CFRetain((CFTypeRef)merged_output_property(state, k));
    return 0;
  }
  if (CFEqual(k, CFSTR("TorchLevel"))) {
    if (!torch_host_has_flash(state)) return -12784;
    pthread_mutex_lock(&state->lock);
    if (state->torchFd) torch_drain_locked(state, state->torchFd - 1);
    float level = state->torchLevel;
    pthread_mutex_unlock(&state->lock);
    *out = CFRetain((CFTypeRef) @(level));
    return 0;
  }
  if (CFEqual(k, CFSTR("VideoZoomFactor")) || CFEqual(k, CFSTR("ZoomFactor"))) {
    pthread_mutex_lock(&state->lock);
    float zoom = state->zoom > 0.0f ? state->zoom : 1.0f;
    pthread_mutex_unlock(&state->lock);
    *out = CFRetain((CFTypeRef) @(zoom));
    return 0;
  }
  if (CFEqual(k, CFSTR("SensorRawOutputBufferPoolRequirements"))) {
    *out = CFRetain((CFTypeRef)raw_pool_requirements(state));
    return 0;
  }
  if (CFEqual(k, CFSTR("ActiveNondisruptiveSwitchingFormatsSensorRawOutputBufferPoolRequirements"))) {
    NSDictionary *requirements = raw_pool_requirements(state);
    *out = CFRetain((CFTypeRef)@[requirements]);
    return 0;
  }
  if (CFEqual(k, CFSTR("SensorRawOutputBufferPool"))) {
    pthread_mutex_lock(&state->lock);
    id pool = [state->properties[(NSString *)k] retain];
    pthread_mutex_unlock(&state->lock);
    if (!pool) return -12784;
    *out = (CFTypeRef)pool;
    return 0;
  }
  if (CFEqual(k, CFSTR("SensorRawOutputRetainedBufferCount")) ||
      CFEqual(k, CFSTR("MaximumFrameRateForSensorRawOutputBufferPoolRequirements"))) {
    pthread_mutex_lock(&state->lock);
    id stored = [state->properties[(NSString *)k] retain];
    pthread_mutex_unlock(&state->lock);
    if (stored) {
      *out = (CFTypeRef)stored;
    } else {
      *out = CFRetain((CFTypeRef)(CFEqual(k, CFSTR("SensorRawOutputRetainedBufferCount")) ? @0 : @30));
    }
    return 0;
  }

  pthread_mutex_lock(&state->lock);
  id v = state->properties[(NSString *)k];
  if (v) {
    *out = CFRetain((CFTypeRef)v);
    pthread_mutex_unlock(&state->lock);
    return 0;
  }
  if (CFEqual(k, CFSTR("SupportedPropertiesDictionary"))) {
    NSMutableDictionary *props = [NSMutableDictionary dictionary];
    for (NSString *name in values)
      props[name] = [NSDictionary dictionary];
    for (NSString *name in @[@"PixelSize", @"FocalLength", @"LensFNumber"])
      if (state->properties[name]) props[name] = empty;
    // CMCapture writes these during graph configuration and then reads the merged
    // dictionaries back. They must be advertised as supported, not merely implemented.
    props[@"VideoOutputConfigurations"] = empty;
    props[@"VideoOutputsEnabled"] = empty;
    props[@"VideoOutputHandlers"] = empty;
    pthread_mutex_unlock(&state->lock);
    if (torch_host_has_flash(state))
      props[@"TorchLevel"] = empty;
    if (state->lens != LENS_FRONT) {
      props[@"VideoZoomFactor"] = empty;
      props[@"ZoomFactor"] = empty;
    }
    props[@"StillImageCaptureNow"] = empty;
    props[@"SupportedFormatsArray"] = empty;
    props[@"SensorRawOutputBufferPool"] = empty;
    *out = CFRetain((CFTypeRef)props);
    return 0;
  }
  pthread_mutex_unlock(&state->lock);

  v = values[(NSString *)k];
  if (v) {
    *out = CFRetain((CFTypeRef)v);
    return 0;
  }
  if (CFEqual(k, CFSTR("SupportedFormatsArray"))) {
    CMFormatDescriptionRef fmt = NULL;
    CMVideoFormatDescriptionCreate(NULL, PF_420V, state->width, state->height, NULL, &fmt);
    NSDictionary *outputs = @{
      @"PrimaryScaler" : videoInfo,
      @"SecondaryScaler" : videoInfo,
      @"StillImage" : videoInfo,
      @"IntermediateTap" : videoInfo,
      @"StillImageIntermediateTap" : videoInfo,
      @"StillImageRaw" : rawInfo,
      @"Raw" : rawInfo,
      @"StillImageQuadra" : rawInfo,
      @"HueMap" : greyInfo,
      @"FrontEndPyramidScale0" : videoInfo,
      @"FrontEndPyramidScale1" : videoInfo,
      @"SecureSurfaces" : videoInfo,
      @"Depth" : videoInfo,
      @"Metadata" : metadataInfo
    };
    if (fmt) {
      *out = CFRetain((CFTypeRef) @[ @{
        @"SupportedOutputs" : outputs,
        @"SensorWidth" : @(state->width),
        @"SensorHeight" : @(state->height),
        @"FormatDescription" : (id)fmt,
        @"VideoMaxFrameRate" : @30,
        @"VideoMinFrameRate" : @15,
        @"VideoIsBinned" : @NO,
        @"SIFREnabled" : @NO,
        @"OptimizedForMidFrameSynchronization" : @NO,
        @"SensorSigningEnabled" : @NO,
        @"SensorRawPixelFormat" : @(PF_BVC8),
        @"VideoBinningFactorHorizontal" : @1,
        @"VideoBinningFactorVertical" : @1,
        @"VideoRawBitDepth" : @10,
        @"VideoMaxWidth" : @(state->width),
        @"VideoMaxHeight" : @(state->height)
      } ]);
      CFRelease(fmt);
    }
  }
  if (!*out) {
    log_unhandled_key("copy", k);
    return -12784;
  }
  return 0;
}
static int set(CFTypeRef o, CFStringRef k, CFTypeRef v) {
  if (CFEqual(k, CFSTR("FormatIndex")))
    return [(NSNumber *)v intValue] == 0 ? 0 : -12784;
  struct StreamState *state = CMBaseObjectGetDerivedStorage(o);
  if (CFEqual(k, CFSTR("TorchLevel")))
    return torch_set_level(state, v);
  if (CFEqual(k, CFSTR("StillImageCaptureNow"))) {
    int err = -12780;
    pthread_mutex_lock(&state->lock);
    if (state->control && state->hasStillOutput) {
      const uint8_t shutter = 1;
      ssize_t n;
      do {
        n = send(state->control - 1, &shutter, 1, MSG_DONTWAIT);
      } while (n < 0 && errno == EINTR);
      if (n == 1) err = 0;
    }
    pthread_mutex_unlock(&state->lock);
    return err;
  }
  if ((CFEqual(k, CFSTR("VideoZoomFactor")) || CFEqual(k, CFSTR("ZoomFactor"))) &&
      v && [(id)v isKindOfClass:[NSNumber class]]) {
    float zoom = [(NSNumber *)v floatValue];
    if (!isnan(zoom) && !isinf(zoom) && zoom > 0.0f) {
      pthread_mutex_lock(&state->lock);
      state->zoom = zoom;
      if (state->lens == LENS_BACK && state->control)
        (void)send_zoom_cmd(state->control - 1, zoom);
      pthread_mutex_unlock(&state->lock);
      fprintf(stderr, "camera-provider zoom lens=%d key=%s value=%.4f\n",
              state->lens, CFEqual(k, CFSTR("ZoomFactor")) ? "ZoomFactor" : "VideoZoomFactor",
              zoom);
    }
  } else if (!CFEqual(k, CFSTR("VideoOutputsEnabled")) &&
             !CFEqual(k, CFSTR("VideoOutputHandlers")) &&
             !CFEqual(k, CFSTR("VideoOutputConfigurations")) &&
             !CFEqual(k, CFSTR("VideoOutputsColorInfo")) &&
             !CFEqual(k, CFSTR("Apply3AWindowSettings")) &&
             !CFEqual(k, CFSTR("AEWindowParams")) &&
             !CFEqual(k, CFSTR("AFWindowParams")) &&
             !CFEqual(k, CFSTR("SensorRawOutputBufferPool")) &&
             !CFEqual(k, CFSTR("SensorRawOutputBufferPools")) &&
             !CFEqual(k, CFSTR("SensorRawOutputRetainedBufferCount")) &&
             !CFEqual(k, CFSTR("SensorRawOutputRetainedBufferCounts")) &&
             !CFEqual(k, CFSTR("MaximumFrameRateForSensorRawOutputBufferPoolRequirements")) &&
             !CFEqual(k, CFSTR("SceneClassifierVersion"))) {
    log_unhandled_key("set", k);
  }
  id old = nil;
  pthread_mutex_lock(&state->lock);
  if (!state->properties)
    state->properties = [[NSMutableDictionary alloc] init];
  old = [state->properties[(NSString *)k] retain];
  if (v)
    state->properties[(NSString *)k] = (id)v;
  else
    [state->properties removeObjectForKey:(NSString *)k];
  pthread_mutex_unlock(&state->lock);
  [old release];
  return 0;
}
typedef void (^FrameHandler)(CVPixelBufferRef, CMTime);
static int stop_stream(CFTypeRef stream) {
  struct StreamState *state = CMBaseObjectGetDerivedStorage(stream);
  if (!state->lockInit) return 0;
  pthread_mutex_lock(&state->lock);
  state->session++;
  state->torchGen++;
  int fd = state->control ? state->control - 1 : -1;
  state->control = 0;
  // Close the torch descriptor without sending an explicit OFF so ikernel emits
  // ownership-aware RELEASE (preserving a flashlight turned back on from Android).
  int tfd = state->torchFd ? state->torchFd - 1 : -1;
  state->torchFd = 0;
  state->torchLevel = 0.0f;
  state->torchConfirmedOn = false;
  state->torchOnDeadlineNs = 0;
  state->torchStatusValid = false;
  state->hasStillOutput = false;
  pthread_mutex_unlock(&state->lock);
  if (tfd >= 0) close(tfd);
  if (fd >= 0) {
    shutdown(fd, SHUT_RDWR);
    close(fd);
  }
  pthread_mutex_lock(&state->lock);
  while (state->pumping &&
         !(state->hasPumpThread && pthread_equal(pthread_self(), state->pumpThread))) {
    pthread_cond_wait(&state->done, &state->lock);
  }
  pthread_mutex_unlock(&state->lock);
  return 0;
}
static bool fill_nv12(CVPixelBufferRef pixel, uint8_t *bytes, size_t width,
                      size_t height) {
  if (CVPixelBufferGetPlaneCount(pixel) != 2 || CVPixelBufferLockBaseAddress(pixel, 0))
    return false;
  const size_t dstWidth = CVPixelBufferGetWidthOfPlane(pixel, 0);
  const size_t dstHeight = CVPixelBufferGetHeightOfPlane(pixel, 0);
  size_t cropWidth = width, cropHeight = height;
  if (width * dstHeight > height * dstWidth)
    cropWidth = (height * dstWidth / dstHeight) & ~(size_t)1;
  else if (width * dstHeight < height * dstWidth)
    cropHeight = (width * dstHeight / dstWidth) & ~(size_t)1;
  // NV12 shares one CbCr pair among four luma samples. Use the same even origin for both planes.
  const size_t left = ((width - cropWidth) / 2) & ~(size_t)1;
  const size_t top = ((height - cropHeight) / 2) & ~(size_t)1;
  vImage_Error err = kvImageNoError;
  for (size_t p = 0; p < 2 && !err; ++p) {
    size_t subsample = p ? 2 : 1;
    uint8_t *plane = p ? bytes + width * height : bytes;
    uint8_t *start = plane + (top / subsample) * width + left;
    vImage_Buffer src = {start, cropHeight / subsample, cropWidth / subsample, width};
    vImage_Buffer dst = {CVPixelBufferGetBaseAddressOfPlane(pixel, p),
                         CVPixelBufferGetHeightOfPlane(pixel, p),
                         CVPixelBufferGetWidthOfPlane(pixel, p),
                         CVPixelBufferGetBytesPerRowOfPlane(pixel, p)};
    if (src.width == dst.width && src.height == dst.height) {
      for (size_t y = 0; y < src.height; ++y)
        memcpy((uint8_t *)dst.data + y * dst.rowBytes, start + y * width, cropWidth);
    } else {
      err = p ? vImageScale_CbCr8(&src, &dst, NULL, kvImageNoFlags)
              : vImageScale_Planar8(&src, &dst, NULL, kvImageNoFlags);
    }
  }
  CVPixelBufferUnlockBaseAddress(pixel, 0);
  return err == kvImageNoError;
}
static bool read_all(int fd, void *out, size_t length) {
  uint8_t *p = out;
  while (length) {
    ssize_t n = read(fd, p, length);
    if (n < 0 && errno == EINTR) continue;
    if (n <= 0) return false;
    p += n;
    length -= n;
  }
  return true;
}

struct FrameSize { uint32_t width, height; };

static bool supported_size(struct FrameSize size) {
  return size.width >= 2 && size.height >= 2 && !((size.width | size.height) & 1) &&
         (uint64_t)size.width * size.height <= 4096 * 3072;
}

static void pump(CFTypeRef stream, int fd, uint64_t session, NSArray *outputs, enum LensKind lens) {
  struct StreamState *state = CMBaseObjectGetDerivedStorage(stream);
  uint8_t *buf = NULL;
  int count = 0;
  bool active;
  pthread_mutex_lock(&state->lock);
  state->pumpThread = pthread_self();
  state->hasPumpThread = true;
  active = (state->session == session && state->control != 0);
  pthread_mutex_unlock(&state->lock);

  struct FrameSize sizes[2];
  if (active && read_all(fd, sizes, sizeof(sizes)) &&
      supported_size(sizes[0]) && supported_size(sizes[1])) {
    size_t capacity = MAX((size_t)sizes[0].width * sizes[0].height,
                          (size_t)sizes[1].width * sizes[1].height);
    buf = malloc(8 + capacity * 3 / 2);
    int64_t first = 0;
    CMTime base = kCMTimeInvalid;
    while (buf) {
      uint8_t tag = 0;
      if (!read_all(fd, &tag, 1) || tag > 1) break;
      int frameWidth = sizes[tag].width, frameHeight = sizes[tag].height;
      if (!read_all(fd, buf, 8 + (size_t)frameWidth * frameHeight * 3 / 2)) break;
      pthread_mutex_lock(&state->lock);
      active = (state->session == session && state->control != 0);
      pthread_mutex_unlock(&state->lock);
      if (!active) break;
      @autoreleasepool {
        for (NSDictionary *output in outputs) {
          BOOL still = [output[@"StillImage"] boolValue];
          if (still != (tag == 1))
            continue;
          CVPixelBufferPoolRef pool = (CVPixelBufferPoolRef)output[@"BufferPool"];
          FrameHandler emit = output[@"PixelBufferHandler"];
          CVPixelBufferRef pixel = NULL;
          if (CVPixelBufferPoolCreatePixelBuffer(NULL, pool, &pixel))
            break;
          if (!fill_nv12(pixel, buf + 8, frameWidth, frameHeight)) {
            CVPixelBufferRelease(pixel);
            continue;
          }
          int64_t ts;
          memcpy(&ts, buf, sizeof(ts));
          if (!first) {
            first = ts;
            base = CMClockGetTime(CMClockGetHostTimeClock());
          }
          CMTime pts = CMTimeAdd(base, CMTimeMake(ts - first, 1000000000));
          CVBufferSetAttachment(pixel, kCVImageBufferYCbCrMatrixKey,
                                kCVImageBufferYCbCrMatrix_ITU_R_601_4,
                                kCVAttachmentMode_ShouldPropagate);
          CVBufferSetAttachment(pixel, CFSTR("MetadataDictionary"),
                                (CFTypeRef) @{@"PortType" : stream_port_type(lens)},
                                kCVAttachmentMode_ShouldPropagate);
          emit(pixel, pts);
          if (output == outputs.firstObject)
            count++;
          CVPixelBufferRelease(pixel);
        }
      }
    }
  }
  free(buf);
  close(fd);
  int staleControl = -1;
  pthread_mutex_lock(&state->lock);
  if (state->session == session) {
    if (state->control) {
      staleControl = state->control - 1;
      state->control = 0;
    }
    state->hasStillOutput = false;
  }
  state->hasPumpThread = false;
  state->pumping = false;
  pthread_cond_broadcast(&state->done);
  pthread_mutex_unlock(&state->lock);
  if (staleControl >= 0) close(staleControl);
  fprintf(stderr, "camera-provider stopped after %d frames\n", count);
  CFRelease(stream);
}
static int start_stream(CFTypeRef stream) {
  struct StreamState *state = CMBaseObjectGetDerivedStorage(stream);
  pthread_mutex_lock(&state->lock);
  if (state->control) {
    pthread_mutex_unlock(&state->lock);
    return 0;
  }
  if (state->pumping && state->hasPumpThread &&
      pthread_equal(pthread_self(), state->pumpThread)) {
    pthread_mutex_unlock(&state->lock);
    return -12780;
  }
  while (state->pumping)
    pthread_cond_wait(&state->done, &state->lock);
  if (state->control) {
    pthread_mutex_unlock(&state->lock);
    return 0;
  }
  NSDictionary *props = state->properties ?: @{};
  NSMutableDictionary *enabled = [default_output_enabled() mutableCopy];
  NSMutableDictionary *configs = [default_output_configurations(state) mutableCopy];
  NSMutableDictionary *handlers = [default_output_handlers() mutableCopy];
  if ([props[@"VideoOutputsEnabled"] isKindOfClass:[NSDictionary class]])
    [enabled addEntriesFromDictionary:props[@"VideoOutputsEnabled"]];
  if ([props[@"VideoOutputConfigurations"] isKindOfClass:[NSDictionary class]])
    [configs addEntriesFromDictionary:props[@"VideoOutputConfigurations"]];
  if ([props[@"VideoOutputHandlers"] isKindOfClass:[NSDictionary class]])
    [handlers addEntriesFromDictionary:props[@"VideoOutputHandlers"]];
  NSMutableArray *outputs = [NSMutableArray array];
  BOOL hasStillOutput = NO;
  for (NSString *name in @[ @"PrimaryScaler", @"SecondaryScaler",
                            @"IntermediateTap", @"StillImage" ]) {
    if (![enabled[name] boolValue])
      continue;
    id block = handlers[name][@"PixelBufferHandler"];
    id pool = configs[name][@"BufferPool"];
    if (!block || block == [NSNull null] || !pool) {
      pthread_mutex_unlock(&state->lock);
      return -12780;
    }
    BOOL still = [name isEqualToString:@"StillImage"];
    hasStillOutput |= still;
    [outputs addObject:@{@"BufferPool" : pool, @"PixelBufferHandler" : block,
                         @"StillImage" : @(still)}];
  }
  if (!outputs.count) {
    pthread_mutex_unlock(&state->lock);
    return -12780;
  }
  enum LensKind lens = state->lens;
  uint64_t expectedSession = state->session;
  pthread_mutex_unlock(&state->lock);

  int fd = open(stream_device_path(lens), O_RDWR | O_CLOEXEC);
  if (fd < 0) {
    perror("camera-provider open");
    return -12780;
  }
  int control = fcntl(fd, F_DUPFD_CLOEXEC, 0);
  if (control < 0) {
    close(fd);
    return -12780;
  }

  pthread_mutex_lock(&state->lock);
  if (state->control || state->session != expectedSession) {
    int alreadyRunning = state->control != 0;
    pthread_mutex_unlock(&state->lock);
    close(control);
    close(fd);
    return alreadyRunning ? 0 : -12780;
  }
  while (state->pumping)
    pthread_cond_wait(&state->done, &state->lock);
  if (state->control || state->session != expectedSession) {
    int alreadyRunning = state->control != 0;
    pthread_mutex_unlock(&state->lock);
    close(control);
    close(fd);
    return alreadyRunning ? 0 : -12780;
  }
  uint64_t session = ++state->session;
  state->hasStillOutput = hasStillOutput;
  state->control = control + 1;
  if (lens == LENS_BACK && state->zoom > 0.0f && state->zoom != 1.0f)
    (void)send_zoom_cmd(control, state->zoom);
  state->pumping = true;
  state->hasPumpThread = false;
  CFRetain(stream);
  pthread_mutex_unlock(&state->lock);
  dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0),
                 ^{
                   pump(stream, fd, session, outputs, lens);
                 });
  return 0;
}

static void stream_dispose(CFTypeRef o) {
  stop_stream(o);
  struct StreamState *state = CMBaseObjectGetDerivedStorage(o);
  [state->properties release];
  state->properties = nil;
  if (state->lockInit) {
    pthread_cond_destroy(&state->done);
    pthread_mutex_destroy(&state->lock);
    state->lockInit = false;
  }
}
static int stop(CFTypeRef o) {
  (void)o;
  return 0;
}

struct StreamMethods {
  uintptr_t version;
  int (*start)(CFTypeRef);
  int (*stop)(CFTypeRef);
  void *reserved[21];
};
static const struct StreamMethods stream_methods = {
    1, start_stream, stop_stream, {0}};
static const struct Base stream_base = {.version = 1,
                                        .storage = sizeof(struct StreamState),
                                        .copy = stream_copy,
                                        .finalize = stream_dispose,
                                        .set = set,
                                        .invalidate = stop_stream};
static const struct Table stream_table = {NULL, &stream_base, &stream_methods};

/*
 * CMCapture expects SupportedSynchronizedStreamsGroups to contain real
 * OpaqueFigCaptureSynchronizedStreamsGroup objects. A list of port names or
 * dictionaries is not sufficient: BWFigCaptureSynchronizedStreamsGroup wraps
 * each object and reads SupportedStreams + SynchronizationMaster from its
 * CoreMedia base-object vtable.
 */
struct SyncGroupState {
  pthread_mutex_t lock;
  bool lockInit;
  CFArrayRef streams;
  CFArrayRef activeStreams;
  CFTypeRef synchronizationMaster;
  CFDictionaryRef supported;
  CFMutableDictionaryRef properties;
};

static int sync_group_invalidate(CFTypeRef o) {
  (void)o;
  return 0;
}

static void sync_group_dispose(CFTypeRef o) {
  struct SyncGroupState *state = CMBaseObjectGetDerivedStorage(o);
  if (state->streams) CFRelease(state->streams);
  if (state->activeStreams) CFRelease(state->activeStreams);
  if (state->synchronizationMaster) CFRelease(state->synchronizationMaster);
  if (state->supported) CFRelease(state->supported);
  if (state->properties) CFRelease(state->properties);
  if (state->lockInit) {
    pthread_mutex_destroy(&state->lock);
    state->lockInit = false;
  }
}

static int sync_group_copy(CFTypeRef o, CFStringRef k, CFAllocatorRef a,
                           CFTypeRef *out) {
  (void)a;
  *out = NULL;
  struct SyncGroupState *state = CMBaseObjectGetDerivedStorage(o);
  if (CFEqual(k, CFSTR("SupportedPropertiesDictionary"))) {
    *out = CFRetain(state->supported);
    return 0;
  }

  pthread_mutex_lock(&state->lock);
  CFTypeRef stored = state->properties ? CFDictionaryGetValue(state->properties, k) : NULL;
  if (stored) {
    *out = CFRetain(stored);
  } else if (CFEqual(k, CFSTR("SupportedStreams"))) {
    *out = CFRetain(state->streams);
  } else if (CFEqual(k, CFSTR("SynchronizationMaster"))) {
    *out = CFRetain(state->synchronizationMaster);
  } else if (CFEqual(k, CFSTR("ActiveStreams"))) {
    *out = CFRetain(state->activeStreams);
  } else if (CFEqual(k, CFSTR("MasterConfiguration"))) {
    *out = CFRetain((CFTypeRef)[NSDictionary dictionary]);
  }
  pthread_mutex_unlock(&state->lock);
  return *out ? 0 : -12784;
}

static int sync_group_set(CFTypeRef o, CFStringRef k, CFTypeRef v) {
  struct SyncGroupState *state = CMBaseObjectGetDerivedStorage(o);
  if (!CFEqual(k, CFSTR("ActiveStreams")) &&
      !CFEqual(k, CFSTR("MasterConfiguration")))
    return -12787;
  pthread_mutex_lock(&state->lock);
  if (v) {
    if (!state->properties)
      state->properties = CFDictionaryCreateMutable(
          NULL, 0, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    CFDictionarySetValue(state->properties, k, v);
  } else if (state->properties) {
    CFDictionaryRemoveValue(state->properties, k);
  }
  pthread_mutex_unlock(&state->lock);
  return 0;
}

static const uintptr_t sync_group_methods[24] = {1};
static const struct Base sync_group_base = {
    .version = 1,
    .storage = sizeof(struct SyncGroupState),
    .copy = sync_group_copy,
    .set = sync_group_set,
    .invalidate = sync_group_invalidate,
    .finalize = sync_group_dispose,
};
static const struct Table sync_group_table = {
    NULL, &sync_group_base, sync_group_methods};

static CFTypeRef sync_group_create(CFAllocatorRef alloc, CFArrayRef streams,
                                   CFTypeRef master, int *result) {
  CFTypeRef group = NULL;
  int err = CMDerivedObjectCreate(
      alloc, &sync_group_table, FigCaptureSynchronizedStreamsGroupGetClassID(),
      &group);
  if (err || !group) {
    if (group) CFRelease(group);
    if (result) *result = err ? err : -12780;
    return NULL;
  }

  struct SyncGroupState *state = CMBaseObjectGetDerivedStorage(group);
  memset(state, 0, sizeof(*state));
  pthread_mutex_init(&state->lock, NULL);
  state->lockInit = true;
  state->streams = CFRetain(streams);
  state->activeStreams = CFRetain(streams);
  state->synchronizationMaster = CFRetain(master);
  state->supported = CFRetain((CFTypeRef) @{
    @"SupportedStreams" : [NSDictionary dictionary],
    @"SynchronizationMaster" : [NSDictionary dictionary],
    @"ActiveStreams" : [NSDictionary dictionary],
    @"MasterConfiguration" : [NSDictionary dictionary],
  });
  state->properties = CFDictionaryCreateMutable(
      NULL, 0, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
  if (result) *result = 0;
  return group;
}

static NSDictionary *focal_length_characterization(struct StreamState *stream) {
  NSNumber *sensor = @(stream_sensor_id(stream->lens));
  NSNumber *focal = stream->properties[@"FocalLength"];
  if (![focal isKindOfClass:[NSNumber class]]) {
    switch (stream->lens) {
    case LENS_BACK_ULTRAWIDE: focal = @1.74; break;
    case LENS_FRONT: focal = @3.21; break;
    default: focal = @5.40; break;
    }
  }
  NSDictionary *coefficient = @{
    @"LensID" : sensor,
    @"LensCoefficient" : @[focal, @0.0]
  };
  return @{
    @"ModuleIDSchemeVersion" : @1,
    @"ModuleLensID" : sensor,
    @"ModuleActuatorID" : sensor,
    @"ModuleIntegratorID" : sensor,
    @"GravityFactor" : @1.0,
    @"LensCoefficients" : @[coefficient]
  };
}

struct DeviceState {
  CFArrayRef streams;
  CFArrayRef synchronizedGroups;
  CFDictionaryRef supported;
};

static int device_copy(CFTypeRef o, CFStringRef k, CFAllocatorRef a,
                       CFTypeRef *out) {
  (void)a;
  *out = NULL;
  struct DeviceState *state = CMBaseObjectGetDerivedStorage(o);
  if (CFEqual(k, CFSTR("SupportedPropertiesDictionary"))) {
    *out = CFRetain(state->supported);
  } else if (CFEqual(k, CFSTR("Clock"))) {
    *out = CFRetain(CMClockGetHostTimeClock());
  } else if (CFEqual(k, CFSTR("StreamArray"))) {
    *out = CFRetain(state->streams);
  } else if (CFEqual(k, CFSTR("SupportedSynchronizedStreamsGroups"))) {
    *out = CFRetain(state->synchronizedGroups);
  } else if (CFEqual(k, CFSTR("FocalLengthCharacterization"))) {
    NSMutableArray *all = [NSMutableArray array];
    for (CFIndex i = 0; i < CFArrayGetCount(state->streams); ++i) {
      CFTypeRef stream = CFArrayGetValueAtIndex(state->streams, i);
      struct StreamState *details = CMBaseObjectGetDerivedStorage(stream);
      [all addObject:focal_length_characterization(details)];
    }
    *out = CFRetain((CFTypeRef)all);
  }
  return *out ? 0 : -12784;
}

static void device_dispose(CFTypeRef dev) {
  struct DeviceState *state = CMBaseObjectGetDerivedStorage(dev);
  if (state->streams) CFRelease(state->streams);
  if (state->synchronizedGroups) CFRelease(state->synchronizedGroups);
  if (state->supported) CFRelease(state->supported);
}
static const uintptr_t device_methods[24] = {1};
static const struct Base dev_base = {
    .version = 1,
    .storage = sizeof(struct DeviceState),
    .copy = device_copy,
    .invalidate = stop,
    .finalize = device_dispose,
};
static const struct Table dev_table = {NULL, &dev_base, device_methods};

int ISPCaptureDeviceCreate(CFAllocatorRef alloc, CFTypeRef deviceID,
                           CFTypeRef *out) {
  (void)deviceID;
  *out = NULL;
  NSDictionary *profile = [NSDictionary dictionaryWithContentsOfFile:
      @"/System/Library/PrivateFrameworks/CMCapture.framework/D27/AVCaptureSession.plist"];
  NSMutableArray *streams = [NSMutableArray array];
  NSArray *devices = profile[@"AVCaptureDevices"];
  for (NSDictionary *device in devices) {
    NSString *name = device[@"uniqueName"];
    enum LensKind lens;
    if ([name isEqualToString:@"Front Camera"])
      lens = LENS_FRONT;
    else if ([name isEqualToString:@"Back Camera"])
      lens = LENS_BACK;
    else if ([name isEqualToString:@"Back Ultra Wide Camera"])
      lens = LENS_BACK_ULTRAWIDE;
    else
      continue;
    NSDictionary *formats = device[@"MultiStream"][@"FigCaptureStreamFormats"];
    // Prepared profiles have one physical stream format per wide-angle lens.
    NSDictionary *format = formats.count == 1 ? [formats allValues].firstObject : nil;
    if (!format) continue;
    CFTypeRef stream = NULL;
    int err = CMDerivedObjectCreate(alloc, &stream_table, FigCaptureStreamGetClassID(), &stream);
    if (err || !stream) {
      fprintf(stderr, "camera-provider: cannot create %s stream (%d)\n",
              [name UTF8String], err);
      if (stream) CFRelease(stream);
      continue;
    }
    struct StreamState *state = CMBaseObjectGetDerivedStorage(stream);
    memset(state, 0, sizeof(*state));
    pthread_mutex_init(&state->lock, NULL);
    pthread_cond_init(&state->done, NULL);
    state->lockInit = true;
    state->width = [format[@"SensorWidth"] intValue];
    state->height = [format[@"SensorHeight"] intValue];
    state->lens = lens;
    state->zoom = 1.0f;
    state->properties = [device[@"iDroidLensProperties"] mutableCopy];
    fprintf(stderr, "camera-provider stream name=%s port=%s sensor=0x%04x size=%dx%d\n",
            [name UTF8String], [stream_port_type(lens) UTF8String],
            stream_sensor_id(lens), state->width, state->height);
    [streams addObject:(id)stream];
    CFRelease(stream);
  }
  if (!streams.count) return -12780;

  CFTypeRef wideStream = NULL;
  CFTypeRef ultraWideStream = NULL;
  for (id object in streams) {
    struct StreamState *state = CMBaseObjectGetDerivedStorage((CFTypeRef)object);
    if (state->lens == LENS_BACK) wideStream = (CFTypeRef)object;
    if (state->lens == LENS_BACK_ULTRAWIDE) ultraWideStream = (CFTypeRef)object;
  }

  CFMutableArrayRef groups = CFArrayCreateMutable(
      alloc, 0, &kCFTypeArrayCallBacks);
  if (!groups) return -12780;
  if (wideStream && ultraWideStream) {
    const void *members[2] = {wideStream, ultraWideStream};
    CFArrayRef memberStreams = CFArrayCreate(
        alloc, members, 2, &kCFTypeArrayCallBacks);
    if (!memberStreams) {
      fprintf(stderr, "camera-provider: cannot allocate rear sync-group members\n");
    } else {
      int groupErr = 0;
      CFTypeRef group = sync_group_create(alloc, memberStreams, wideStream, &groupErr);
      CFRelease(memberStreams);
      if (group) {
        CFArrayAppendValue(groups, group);
        CFRelease(group);
        fprintf(stderr, "camera-provider: published synchronized rear group (Back + BackSuperWide)\n");
      } else {
        fprintf(stderr, "camera-provider: cannot create rear sync group (%d)\n", groupErr);
      }
    }
  } else {
    fprintf(stderr, "camera-provider: rear sync group skipped (wide=%d ultraWide=%d)\n",
            wideStream != NULL, ultraWideStream != NULL);
  }

  CFArrayRef streamArray = CFArrayCreateCopy(alloc, (CFArrayRef)streams);
  CFArrayRef groupArray = CFArrayCreateCopy(alloc, groups);
  CFRelease(groups);
  if (!streamArray || !groupArray) {
    if (streamArray) CFRelease(streamArray);
    if (groupArray) CFRelease(groupArray);
    return -12780;
  }

  int err = CMDerivedObjectCreate(alloc, &dev_table, FigCaptureDeviceGetClassID(), out);
  if (err || !*out) {
    if (streamArray) CFRelease(streamArray);
    if (groupArray) CFRelease(groupArray);
    return err ? err : -12780;
  }
  struct DeviceState *deviceState = CMBaseObjectGetDerivedStorage(*out);
  memset(deviceState, 0, sizeof(*deviceState));
  deviceState->streams = streamArray;
  deviceState->synchronizedGroups = groupArray;
  deviceState->supported = CFRetain((CFTypeRef) @{
    @"StreamArray" : [NSDictionary dictionary],
    @"Clock" : [NSDictionary dictionary],
    @"SupportedSynchronizedStreamsGroups" : [NSDictionary dictionary],
    @"FocalLengthCharacterization" : [NSDictionary dictionary],
  });

  fprintf(stderr, "camera-provider create %d (%ld streams, %ld sync groups)\n",
          err, (long)CFArrayGetCount(streamArray), (long)CFArrayGetCount(groupArray));
  return 0;
}
