#define main relayMain
#include "relay.m"
#undef main
#include <assert.h>
int main(void){
 @autoreleasepool{
 assert(local(endpoint("10.0.0.1",1).sin_addr));
 assert(!local(endpoint("127.0.0.1",1).sin_addr));
 assert(!local(endpoint("203.0.113.1",1).sin_addr));
 assert(!describe(@"file:///"));
 NSXMLDocument *doc=[[NSXMLDocument alloc]initWithXMLString:@"<root xmlns='urn:test'><friendlyName>Test</friendlyName></root>" options:0 error:NULL];
 assert([field(doc,@"friendlyName") isEqual:@"Test"]);
 lame_t encoder=lame_init();
 assert(encoder);
 lame_set_in_samplerate(encoder,48000);lame_set_out_samplerate(encoder,44100);lame_set_brate(encoder,192);
 assert(lame_init_params(encoder)==0);
 unsigned char buf[16384];float pcm[4096]={0};
 int total=0;
 for(int i=0;i<25;i++) total+=lame_encode_buffer_interleaved_ieee_float(encoder,pcm,2048,buf,sizeof(buf));
 assert(total>16000);lame_close(encoder);
 puts("Address, XML and encoder checks passed");
 }
 return 0;
}
