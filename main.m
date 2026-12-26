#import <Cocoa/Cocoa.h>
#import <CoreAudio/AudioHardwareTapping.h>
#import <CoreAudio/CATapDescription.h>
#import <CoreAudio/CoreAudio.h>
#include <fcntl.h>
#include <stdatomic.h>
#include <unistd.h>
static atomic_int audible;
static int fd = -1;
static OSStatus capture(AudioObjectID d, const AudioTimeStamp *t,
                        const AudioBufferList *b, const AudioTimeStamp *i,
                        AudioBufferList *out, const AudioTimeStamp *ot,
                        void *ctx) {
  if (!b || !b->mNumberBuffers)
    return 0;
  AudioBuffer a = b->mBuffers[0];
  float *p = a.mData;
  if (!p)
    return 0;
  float buf[8192];
  unsigned n = a.mDataByteSize / 4;
  if (a.mNumberChannels == 1 && b->mNumberBuffers == 2 && n <= 4096) {
    float *r = b->mBuffers[1].mData;
    if (!r)
      return 0;
    for (unsigned j = 0; j < n; j++) {
      buf[2 * j] = p[j];
      buf[2 * j + 1] = r[j];
    }
    p = buf;
    n *= 2;
  } else if (a.mNumberChannels != 2)
    return 0;
  for (unsigned j = 0; j < n; j++)
    if (fabsf(p[j]) > .0001) {
      atomic_store(&audible, 1);
      break;
    }
  if (fd >= 0)
    write(fd, p, n * 4);
  return 0;
}
@interface Cast : NSObject <NSApplicationDelegate, NSMenuDelegate> {
  NSStatusItem *item;
  NSMenu *sources;
  NSMenuItem *picker;
  NSString *selected;
  NSMenuItem *status, *end, *refresh;
  NSMutableArray *speakers;
  AudioObjectID tap, dev;
  AudioDeviceIOProcID proc;
  NSTask *task;
  NSPipe *input;
  NSTimer *timer;
  int quiet;
  NSString *target, *phase;
  NSRunningApplication *source;
}
@end
@implementation Cast
- (void)show:(NSString *)msg {
  status.title = msg;
}
- (void)menuNeedsUpdate:(NSMenu *)menu {
  if (menu != sources)
    return;
  [sources removeAllItems];
  NSArray *apps = [NSWorkspace.sharedWorkspace.runningApplications
      sortedArrayUsingComparator:^NSComparisonResult(NSRunningApplication *a,
                                                     NSRunningApplication *b) {
        return [a.localizedName localizedStandardCompare:b.localizedName];
      }];
  NSMutableSet *seen = [NSMutableSet set];
  for (NSRunningApplication *app in apps) {
    NSString *key = app.bundleIdentifier;
    if (!key.length ||
        app.activationPolicy != NSApplicationActivationPolicyRegular ||
        app.processIdentifier == getpid() || [seen containsObject:key])
      continue;
    [seen addObject:key];
    NSMenuItem *m = [sources addItemWithTitle:app.localizedName ?: key
                                       action:@selector(selectSource:)
                                keyEquivalent:@""];
    m.target = self;
    m.representedObject = key;
    m.state = [key isEqual:selected];
    m.enabled = !task;
    NSImage *icon = [app.icon copy];
    icon.size = NSMakeSize(16, 16);
    m.image = icon;
  }
  if (!sources.numberOfItems)
    [sources addItemWithTitle:@"请先打开播放器" action:nil keyEquivalent:@""]
        .enabled = NO;
}
- (void)selectSource:(NSMenuItem *)m {
  if (task)
    return;
  selected = m.representedObject;
  [NSUserDefaults.standardUserDefaults setObject:selected forKey:@"source"];
  picker.title = [@"音频来源 · " stringByAppendingString:m.title];
  [self show:@"请播放音频，再选择音箱"];
}
- (NSURL *)relayURL {
  return [NSBundle.mainBundle.executableURL.URLByDeletingLastPathComponent
      URLByAppendingPathComponent:@"Relay"];
}
- (void)applicationDidFinishLaunching:(NSNotification *)n {
  signal(SIGPIPE, SIG_IGN);
  item = [NSStatusBar.systemStatusBar
      statusItemWithLength:NSVariableStatusItemLength];
  item.button.title = @"小爱";
  NSMenu *menu = [NSMenu new];
  menu.autoenablesItems = NO;
  status = [menu addItemWithTitle:@"未投放" action:nil keyEquivalent:@""];
  status.enabled = NO;
  [menu addItem:NSMenuItem.separatorItem];
  selected = [NSUserDefaults.standardUserDefaults stringForKey:@"source"]
                 ?: @"com.migu.migumobilemusic";
  NSString *label =
      [NSRunningApplication runningApplicationsWithBundleIdentifier:selected]
          .firstObject.localizedName;
  picker = [menu
      addItemWithTitle:label ? [@"音频来源 · " stringByAppendingString:label]
                             : @"选择音频来源"
                action:nil
         keyEquivalent:@""];
  sources = [NSMenu new];
  sources.delegate = self;
  sources.autoenablesItems = NO;
  picker.submenu = sources;
  [menu addItem:NSMenuItem.separatorItem];
  speakers = [NSMutableArray new];
  refresh = [menu addItemWithTitle:@"重新搜索音箱"
                            action:@selector(scan:)
                     keyEquivalent:@"r"];
  refresh.target = self;
  end = [menu addItemWithTitle:@"停止投放"
                        action:@selector(stop:)
                 keyEquivalent:@""];
  end.target = self;
  end.enabled = NO;
  [menu addItem:NSMenuItem.separatorItem];
  [menu addItemWithTitle:@"退出小爱投音"
                  action:@selector(terminate:)
           keyEquivalent:@"q"];
  item.menu = menu;
  [self scan:nil];
}
- (void)scan:(id)sender {
  if (task || !refresh.enabled)
    return;
  refresh.enabled = NO;
  for (NSMenuItem *m in speakers)
    [item.menu removeItem:m];
  [speakers removeAllObjects];
  [self show:@"正在查找小爱音箱…"];
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
    NSTask *scan = [NSTask new];
    NSPipe *pipe = [NSPipe pipe];
    scan.executableURL = [self relayURL];
    scan.arguments = @[ @"--menu" ];
    scan.standardOutput = pipe;
    NSArray *list = nil;
    if ([scan launchAndReturnError:NULL]) {
      NSData *data = [pipe.fileHandleForReading readDataToEndOfFile];
      list = [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL];
    }
    dispatch_async(dispatch_get_main_queue(), ^{
      self->refresh.enabled = YES;
      for (NSDictionary *d in list) {
        NSMenuItem *m =
            [self->item.menu insertItemWithTitle:d[@"name"]
                                          action:@selector(start:)
                                   keyEquivalent:@""
                                         atIndex:4 + self->speakers.count];
        m.target = self;
        m.representedObject = d;
        [self->speakers addObject:m];
      }
      [self show:!list        ? @"请检查本地网络权限"
                 : list.count ? @"选择音箱"
                              : @"未找到 S12，请检查本地网络权限"];
    });
  });
}
- (void)finish:(NSString *)message {
  [timer invalidate];
  timer = nil;
  if (proc) {
    AudioDeviceStop(dev, proc);
    AudioDeviceDestroyIOProcID(dev, proc);
    proc = NULL;
  }
  if (dev) {
    AudioHardwareDestroyAggregateDevice(dev);
    dev = 0;
  }
  if (tap) {
    AudioHardwareDestroyProcessTap(tap);
    tap = 0;
  }
  fd = -1;
  [input.fileHandleForWriting closeFile];
  input = nil;
  task = nil;
  item.button.title = @"小爱";
  end.enabled = NO;
  picker.enabled = YES;
  refresh.enabled = YES;
  for (NSMenuItem *m in speakers) {
    m.enabled = YES;
    m.state = 0;
  }
  [self show:message];
}
- (void)stop:(id)sender {
  [self finish:@"已停止"];
}
- (void)applicationWillTerminate:(NSNotification *)n {
  [self stop:nil];
}
- (void)tick:(NSTimer *)t {
  if (source.terminated) {
    [self finish:@"来源应用已退出"];
    return;
  }
  if (atomic_exchange(&audible, 0)) {
    if (quiet || ![item.button.title hasPrefix:@"♫"]) {
      [self show:[NSString stringWithFormat:@"%@ · %@", target, phase]];
      item.button.title = @"♫ 小爱";
    }
    quiet = 0;
  } else if (++quiet == 4) {
    item.button.title = @"小爱 …";
    [self show:@"未检测到声音，请检查所选应用"];
  } else if (quiet >= 90)
    [self finish:@"持续无声，已停止 · 检查录音权限"];
}
- (void)start:(NSMenuItem *)sender {
  if (task)
    return;
  source =
      [NSRunningApplication runningApplicationsWithBundleIdentifier:selected]
          .firstObject;
  if (!source) {
    [self show:@"请打开播放器并选择音频来源"];
    return;
  }
  picker.title =
      [@"音频来源 · " stringByAppendingString:source.localizedName ?: selected];
  pid_t pid = source.processIdentifier;
  AudioObjectPropertyAddress addr = {
      kAudioHardwarePropertyTranslatePIDToProcessObject,
      kAudioObjectPropertyScopeGlobal, 0};
  AudioObjectID obj = 0;
  UInt32 size = sizeof(obj);
  if (AudioObjectGetPropertyData(1, &addr, sizeof(pid), &pid, &size, &obj) ||
      !obj) {
    [self show:@"请让所选应用先播放音频"];
    return;
  }
  CATapDescription *desc =
      [[CATapDescription alloc] initStereoMixdownOfProcesses:@[ @(obj) ]];
  desc.privateTap = YES;
  desc.muteBehavior = CATapMutedWhenTapped;
  desc.name = @"小爱投音";
  OSStatus err = AudioHardwareCreateProcessTap(desc, &tap);
  if (err) {
    [self
        finish:[NSString stringWithFormat:@"请检查系统音频录制权限 (%d)", err]];
    return;
  }
  AudioStreamBasicDescription fmt = {0};
  size = sizeof(fmt);
  addr.mSelector = kAudioTapPropertyFormat;
  if (AudioObjectGetPropertyData(tap, &addr, 0, NULL, &size, &fmt) ||
      fmt.mBitsPerChannel != 32 ||
      !(fmt.mFormatFlags & kAudioFormatFlagIsFloat) ||
      fmt.mChannelsPerFrame != 2) {
    [self finish:@"不支持当前音频格式"];
    return;
  }
  NSDictionary *cfg = @{
    @kAudioAggregateDeviceNameKey : @"小爱投音",
    @kAudioAggregateDeviceUIDKey : NSUUID.UUID.UUIDString,
    @kAudioAggregateDeviceIsPrivateKey : @YES,
    @kAudioAggregateDeviceTapAutoStartKey : @YES,
    @kAudioAggregateDeviceTapListKey : @[ @{
      @kAudioSubTapUIDKey : desc.UUID.UUIDString,
      @kAudioSubTapDriftCompensationKey : @YES
    } ]
  };
  err = AudioHardwareCreateAggregateDevice((__bridge CFDictionaryRef)cfg, &dev);
  if (!err)
    err = AudioDeviceCreateIOProcID(dev, capture, NULL, &proc);
  if (err) {
    [self finish:[NSString stringWithFormat:@"音频设备错误 %d", err]];
    return;
  }
  input = [NSPipe pipe];
  fd = input.fileHandleForWriting.fileDescriptor;
  fcntl(fd, F_SETFL, O_NONBLOCK);
  quiet = 0;
  atomic_store(&audible, 0);
  err = AudioDeviceStart(dev, proc);
  if (err) {
    [self finish:[NSString stringWithFormat:@"请允许系统音频录制 (%d)", err]];
    return;
  }
  target = sender.title;
  phase = @"正在连接";
  [self show:phase];
  item.button.title = @"小爱 …";
  task = [NSTask new];
  task.executableURL = [self relayURL];
  task.arguments = @[ @((int)fmt.mSampleRate).stringValue ];
  NSMutableDictionary *env =
      [NSProcessInfo.processInfo.environment mutableCopy];
  env[@"CAST_DEVICE"] = [[NSString alloc]
      initWithData:[NSJSONSerialization
                       dataWithJSONObject:sender.representedObject
                                  options:0
                                    error:NULL]
          encoding:NSUTF8StringEncoding];
  task.environment = env;
  task.standardInput = input;
  NSPipe *result = [NSPipe pipe];
  task.standardOutput = result;
  __weak NSTask *current = task;
  result.fileHandleForReading.readabilityHandler = ^(NSFileHandle *h) {
    NSData *data = h.availableData;
    if (!data.length) {
      h.readabilityHandler = nil;
      return;
    }
    NSString *msg = [[[NSString alloc] initWithData:data
                                           encoding:NSUTF8StringEncoding]
        stringByTrimmingCharactersInSet:NSCharacterSet
                                            .whitespaceAndNewlineCharacterSet];
    dispatch_async(dispatch_get_main_queue(), ^{
      if (self->task && self->task == current) {
        self->phase = msg;
        [self show:msg];
      }
    });
  };
  __weak Cast *owner = self;
  task.terminationHandler = ^(NSTask *t) {
    dispatch_async(dispatch_get_main_queue(), ^{
      Cast *self = owner;
      if (self && self->task == t)
        [self finish:t.terminationStatus ? @"连接中断" : self->phase];
    });
  };
  NSError *error = nil;
  if (![task launchAndReturnError:&error]) {
    [self finish:error.localizedDescription];
    return;
  }
  for (NSMenuItem *m in speakers)
    m.enabled = NO;
  picker.enabled = NO;
  sender.state = 1;
  end.enabled = YES;
  refresh.enabled = NO;
  timer = [NSTimer timerWithTimeInterval:1
                                  target:self
                                selector:@selector(tick:)
                                userInfo:nil
                                 repeats:YES];
  [NSRunLoop.mainRunLoop addTimer:timer forMode:NSRunLoopCommonModes];
}
@end
int main() {
  @autoreleasepool {
    NSApplication *a = NSApplication.sharedApplication;
    Cast *c = [Cast new];
    a.delegate = c;
    [a run];
  }
  return 0;
}
