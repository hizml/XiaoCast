// Local SSDP discovery, UPnP control and a single-client MP3 stream.
#include "lame.h"
#import <Foundation/Foundation.h>
#include <arpa/inet.h>
#include <ifaddrs.h>
#include <poll.h>
#include <unistd.h>
static double now(void) { return NSProcessInfo.processInfo.systemUptime; }
static BOOL local(struct in_addr a) {
  unsigned v = ntohl(a.s_addr);
  return v >> 24 == 10 || v >> 20 == 0xac1 || v >> 16 == 0xc0a8;
}
@interface NoRedirect : NSObject <NSURLSessionTaskDelegate>
@end
@implementation NoRedirect
- (void)URLSession:(NSURLSession *)s
                          task:(NSURLSessionTask *)t
    willPerformHTTPRedirection:(NSHTTPURLResponse *)r
                    newRequest:(NSURLRequest *)q
             completionHandler:(void (^)(NSURLRequest *))done {
  done(nil);
}
@end
static NSXMLDocument *fetch(NSURL *url, NSString *action, NSString *body) {
  if (!url)
    return nil;
  static NSURLSession *session;
  if (!session) {
    NSURLSessionConfiguration *cfg =
        NSURLSessionConfiguration.ephemeralSessionConfiguration;
    cfg.connectionProxyDictionary = @{};
    cfg.timeoutIntervalForResource = 4;
    session = [NSURLSession sessionWithConfiguration:cfg
                                            delegate:[NoRedirect new]
                                       delegateQueue:nil];
  }
  NSMutableURLRequest *r = [NSMutableURLRequest requestWithURL:url];
  if (action) {
    r.HTTPMethod = @"POST";
    [r setValue:action forHTTPHeaderField:@"SOAPAction"];
    [r setValue:@"text/xml; charset=utf-8" forHTTPHeaderField:@"Content-Type"];
    r.HTTPBody = [body dataUsingEncoding:NSUTF8StringEncoding];
  }
  dispatch_semaphore_t sem = dispatch_semaphore_create(0);
  __block NSData *data = nil;
  [[session dataTaskWithRequest:r
              completionHandler:^(NSData *d, NSURLResponse *res, NSError *err) {
                if (!err && [(NSHTTPURLResponse *)res statusCode] == 200 &&
                    d.length < 262144)
                  data = d;
                dispatch_semaphore_signal(sem);
              }] resume];
  dispatch_semaphore_wait(sem, DISPATCH_TIME_FOREVER);
  if (!data)
    return nil;
  return [[NSXMLDocument alloc] initWithData:data
                                     options:NSXMLNodeLoadExternalEntitiesNever
                                       error:NULL];
}
static NSString *field(NSXMLNode *d, NSString *name) {
  return [d nodesForXPath:[NSString
                              stringWithFormat:@".//*[local-name()='%@']", name]
                    error:NULL]
      .firstObject.stringValue;
}
static NSDictionary *describe(NSString *address) {
  NSURL *url = [NSURL URLWithString:address];
  struct in_addr addr;
  if (![url.scheme isEqual:@"http"] || url.port.intValue != 9999 || url.user ||
      url.password || !url.host ||
      inet_pton(AF_INET, url.host.UTF8String, &addr) != 1 || !local(addr))
    return nil;
  NSXMLDocument *doc = fetch(url, nil, nil);
  NSString *name = field(doc, @"friendlyName");
  if (![field(doc, @"manufacturer") isEqual:@"Mi, Inc."] ||
      ![field(doc, @"modelName") isEqual:@"S12"] || !name.length ||
      name.length > 96)
    return nil;
  NSMutableDictionary *info =
      [@{@"name" : name, @"url" : address, @"ip" : url.host} mutableCopy];
  for (NSXMLNode *n in [doc nodesForXPath:@"//*[local-name()='service']"
                                    error:NULL]) {
    NSString *type = field(n, @"serviceType"), *path = field(n, @"controlURL");
    if (!path.length)
      continue;
    for (NSString *kind in @[ @"AVTransport", @"RenderingControl" ]) {
      if (![type
              isEqual:[NSString
                          stringWithFormat:@"urn:schemas-upnp-org:service:%@:1",
                                           kind]])
        continue;
      NSURL *u = [NSURL URLWithString:path relativeToURL:url].absoluteURL;
      if ([u.host isEqual:url.host] && [u.scheme isEqual:@"http"] &&
          u.port.intValue == 9999 && !u.user && !u.password)
        info[kind] = u.absoluteString;
    }
  }
  return info[@"AVTransport"] && info[@"RenderingControl"] ? info : nil;
}
static struct sockaddr_in endpoint(const char *ip, int port) {
  struct sockaddr_in a = {
      .sin_len = sizeof(a), .sin_family = AF_INET, .sin_port = htons(port)};
  inet_pton(AF_INET, ip, &a.sin_addr);
  return a;
}
static NSArray *discover(void) {
  NSMutableSet *urls = [NSMutableSet set];
  int fd = socket(AF_INET, SOCK_DGRAM, 0);
  struct sockaddr_in group = endpoint("239.255.255.250", 1900);
  const char *q = "M-SEARCH * HTTP/1.1\r\nHOST: 239.255.255.250:1900\r\nMAN: "
                  "\"ssdp:discover\"\r\nMX: 1\r\nST: "
                  "urn:schemas-upnp-org:device:MediaRenderer:1\r\n\r\n";
  for (int i = 0; i < 2; i++)
    sendto(fd, q, strlen(q), 0, (void *)&group, sizeof(group));
  double end = now() + 3;
  while (now() < end && urls.count < 12) {
    struct pollfd p = {fd, POLLIN, 0};
    if (poll(&p, 1, 200) <= 0)
      continue;
    char buf[8192];
    struct sockaddr_in a = {0};
    socklen_t len = sizeof(a);
    ssize_t bytes = recvfrom(fd, buf, sizeof(buf), 0, (void *)&a, &len);
    if (bytes < 1 || !local(a.sin_addr))
      continue;
    NSString *msg = [[NSString alloc] initWithBytes:buf
                                             length:bytes
                                           encoding:NSUTF8StringEncoding];
    for (NSString *line in [msg componentsSeparatedByString:@"\r\n"]) {
      if (![line.lowercaseString hasPrefix:@"location:"])
        continue;
      NSString *value = [[line substringFromIndex:9]
          stringByTrimmingCharactersInSet:NSCharacterSet
                                              .whitespaceCharacterSet];
      if ([[NSURL URLWithString:value].host isEqual:@(inet_ntoa(a.sin_addr))])
        [urls addObject:value];
    }
  }
  close(fd);
  NSMutableArray *list = [NSMutableArray array];
  for (NSString *u in urls) {
    NSDictionary *s = describe(u);
    if (s)
      [list addObject:s];
  }
  return list;
}
static NSXMLDocument *call(NSDictionary *s, NSString *action, NSString *args) {
  NSString *kind =
      [action isEqual:@"GetMute"] ? @"RenderingControl" : @"AVTransport";
  NSString *ns =
      [@"urn:schemas-upnp-org:service:" stringByAppendingFormat:@"%@:1", kind];
  NSString *body = [NSString
      stringWithFormat:
          @"<s:Envelope xmlns:s=\"http://schemas.xmlsoap.org/soap/envelope/\" "
          @"s:encodingStyle=\"http://schemas.xmlsoap.org/soap/encoding/"
          @"\"><s:Body><u:%@ "
          @"xmlns:u=\"%@\"><InstanceID>0</InstanceID>%@</u:%@></s:Body></"
          @"s:Envelope>",
          action, ns, args, action];
  return fetch([NSURL URLWithString:s[kind]],
               [NSString stringWithFormat:@"\"%@#%@\"", ns, action], body);
}
static BOOL idle(NSDictionary *s) {
  NSString *state =
      field(call(s, @"GetTransportInfo", @""), @"CurrentTransportState");
  return [state isEqual:@"STOPPED"] || [state isEqual:@"NO_MEDIA_PRESENT"];
}
static BOOL sendAll(int fd, const void *data, size_t n) {
  while (n) {
    ssize_t k = send(fd, data, n, 0);
    if (k <= 0)
      return NO;
    n -= k;
    data = (const char *)data + k;
  }
  return YES;
}
static int acceptPlayer(int listener, NSDictionary *s, NSString *path) {
  struct sockaddr_in peer = {0};
  socklen_t len = sizeof(peer);
  int fd = accept(listener, (void *)&peer, &len);
  if (fd < 0)
    return -1;
  struct timeval timeout = {2, 0};
  setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, sizeof(timeout));
  setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, sizeof(timeout));
  char req[4096] = {0};
  size_t used = 0;
  if ([s[@"ip"] isEqual:@(inet_ntoa(peer.sin_addr))]) {
    while (used < sizeof(req) - 1 && !strstr(req, "\r\n")) {
      ssize_t n = recv(fd, req + used, sizeof(req) - 1 - used, 0);
      if (n <= 0)
        break;
      used += n;
    }
    NSString *line = [NSString stringWithUTF8String:req];
    BOOL get =
        [line hasPrefix:[NSString stringWithFormat:@"GET %@ HTTP/", path]];
    if (get ||
        [line hasPrefix:[NSString stringWithFormat:@"HEAD %@ HTTP/", path]]) {
      const char *ok = "HTTP/1.0 200 OK\r\nContent-Type: "
                       "audio/mpeg\r\nConnection: close\r\n\r\n";
      if (sendAll(fd, ok, strlen(ok)) && get)
        return fd;
    }
  }
  close(fd);
  return -1;
}
static void stream(int listener, NSDictionary *s, NSString *path, int rate) {
  lame_t enc = lame_init();
  lame_set_num_channels(enc, 2);
  lame_set_in_samplerate(enc, rate);
  lame_set_out_samplerate(enc, 44100);
  lame_set_brate(enc, 192);
  lame_set_bWriteVbrTag(enc, 0);
  if (lame_init_params(enc) < 0) {
    puts("编码器初始化失败");
    lame_close(enc);
    return;
  }
  double deadline = now() + 15;
  int client = -1;
  float samples[4096];
  unsigned char mp3[16384];
  while (client >= 0 || now() < deadline) {
    struct pollfd polls[] = {{0, POLLIN, 0}, {listener, POLLIN, 0}};
    int ready = poll(polls, 2, 50);
    if (ready < 0)
      break;
    if (polls[1].revents & POLLIN) {
      int next = acceptPlayer(listener, s, path);
      if (next >= 0) {
        if (client >= 0)
          close(client);
        client = next;
        puts("音箱已连接");
      }
    }
    ssize_t n;
    if (polls[0].revents) {
      n = read(0, samples, sizeof(samples));
      if (n <= 0)
        break;
    } else if (!ready) {
      memset(samples, 0, sizeof(samples));
      n = sizeof(samples);
    } else
      continue;
    if (client < 0)
      continue;
    int count = lame_encode_buffer_interleaved_ieee_float(
        enc, samples, (int)n / 8, mp3, sizeof(mp3));
    if (count < 0)
      break;
    if (count && !sendAll(client, mp3, count)) {
      close(client);
      client = -1;
      deadline = now() + 5;
    }
  }
  if (client >= 0)
    close(client);
  else
    puts("音箱已断开或连接超时");
  lame_close(enc);
}
static void run(int rate) {
  NSData *data = [NSProcessInfo.processInfo.environment[@"CAST_DEVICE"]
      dataUsingEncoding:NSUTF8StringEncoding];
  if (!data)
    return;
  NSDictionary *old = [NSJSONSerialization JSONObjectWithData:data
                                                      options:0
                                                        error:NULL];
  NSDictionary *s = describe(old[@"url"]);
  if (!s || ![old isEqual:s]) {
    puts("设备变化，请重新搜索");
    return;
  }
  if (!idle(s)) {
    puts("音箱忙或不可达");
    return;
  }
  if ([field(call(s, @"GetMute", @"<Channel>Master</Channel>"), @"CurrentMute")
          isEqual:@"1"]) {
    puts("请先解除音箱静音");
    return;
  }
  int sock = socket(AF_INET, SOCK_DGRAM, 0);
  struct sockaddr_in peer = endpoint([s[@"ip"] UTF8String], 9999), addr = {0};
  socklen_t len = sizeof(addr);
  if (connect(sock, (void *)&peer, sizeof(peer)) ||
      getsockname(sock, (void *)&addr, &len)) {
    puts("检查局域网连接");
    return;
  }
  close(sock);
  addr.sin_port = 0;
  int listener = socket(AF_INET, SOCK_STREAM, 0);
  if (bind(listener, (void *)&addr, len) || listen(listener, 4) ||
      getsockname(listener, (void *)&addr, &len)) {
    puts("无法建立音频服务");
    return;
  }
  NSString *path =
      [NSString stringWithFormat:@"/%@.mp3", NSUUID.UUID.UUIDString];
  NSString *url =
      [NSString stringWithFormat:@"http://%s:%d%@", inet_ntoa(addr.sin_addr),
                                 ntohs(addr.sin_port), path];
  NSString *args = [NSString
      stringWithFormat:@"<CurrentURI>%@</CurrentURI><CurrentURIMetaData/>",
                       url];
  struct pollfd input = {0, POLLIN, 0};
  poll(&input, 1, 0);
  if ((input.revents & POLLHUP) || !idle(s))
    return;
  if (!call(s, @"SetAVTransportURI", args) ||
      !call(s, @"Play", @"<Speed>1</Speed>")) {
    puts("投放请求失败");
    return;
  }
  puts("等待音箱连接");
  stream(listener, s, path, rate);
  close(listener);
  if ([field(call(s, @"GetMediaInfo", @""), @"CurrentURI") isEqual:url])
    call(s, @"Stop", @"");
}
int main(int argc, char **argv) {
  @autoreleasepool {
    signal(SIGPIPE, SIG_IGN);
    setbuf(stdout, NULL);
    if (argc != 2)
      return 1;
    if (!strcmp(argv[1], "--menu")) {
      NSData *data = [NSJSONSerialization dataWithJSONObject:discover()
                                                     options:0
                                                       error:NULL];
      fwrite(data.bytes, 1, data.length, stdout);
    } else
      run(atoi(argv[1]));
    return 0;
  }
}
