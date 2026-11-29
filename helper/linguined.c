// linguined - root helper daemon for Linguine.
// Listens on a unix socket, exposes a WHITELISTED set of SMC operations plus
// per-process energy sampling. Writes are restricted to charge-control keys
// and the MagSafe light.
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <errno.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <sys/stat.h>
#include <IOKit/IOKitLib.h>

#define SOCK_PATH "/var/run/linguine.sock"
#define KERNEL_INDEX_SMC 2

typedef struct { char major, minor, build, reserved; UInt16 release; } vers_t;
typedef struct { UInt16 version, length; UInt32 a,b,c; } plimit_t;
typedef struct { UInt32 dataSize; UInt32 dataType; char dataAttributes; } keyinfo_t;
typedef struct { UInt32 key; vers_t v; plimit_t p; keyinfo_t keyInfo;
                 char result, status, data8; UInt32 data32; unsigned char bytes[32]; } K;

static io_connect_t conn = 0;

// Only these keys may be written. Everything else is read-only, so a
// compromised local process can't reach the rest of the power chip.
// Both generations of charge-control keys: CHTE/CHIE on M3 and later,
// CH0B/CH0C/CH0I on M1 and M2. Nothing else on the chip is writable.
// ACLC is the MagSafe light. It is writable too, but only with the four
// colours the app uses (see led_ok), never anything else.
static const char *WRITABLE[] = { "CHTE", "CHIE", "CH0B", "CH0C", "CH0I", "ACLC", NULL };

static UInt32 s2k(const char *s){ return ((UInt32)s[0]<<24)|((UInt32)s[1]<<16)|((UInt32)s[2]<<8)|(UInt32)s[3]; }

static int writable(const char *key){
    for(int i=0; WRITABLE[i]; i++) if(!strncmp(key, WRITABLE[i], 4)) return 1;
    return 0;
}

// 00 hands the light back to macOS, 01 off, 03 green, 04 amber.
static int led_ok(const unsigned char *b, UInt32 len){
    return len == 1 && (b[0] == 0x00 || b[0] == 0x01 || b[0] == 0x03 || b[0] == 0x04);
}

static int smc_open(void){
    io_service_t svc = IOServiceGetMatchingService(0, IOServiceMatching("AppleSMC"));
    if(!svc) return -1;
    int r = IOServiceOpen(svc, mach_task_self(), 0, &conn);
    IOObjectRelease(svc);
    return r == KERN_SUCCESS ? 0 : -1;
}

static int smc_keyinfo(const char *key, keyinfo_t *ki){
    K in={0}, out={0}; size_t sz=sizeof(K);
    in.key = s2k(key); in.data8 = 9;
    if(IOConnectCallStructMethod(conn, KERNEL_INDEX_SMC, &in, sz, &out, &sz)) return -1;
    if(out.result) return -1;
    *ki = out.keyInfo; return 0;
}

static int smc_read(const char *key, unsigned char *buf, UInt32 *len, UInt32 *type){
    keyinfo_t ki;
    if(smc_keyinfo(key,&ki)) return -1;
    K in={0}, out={0}; size_t sz=sizeof(K);
    in.key=s2k(key); in.keyInfo.dataSize=ki.dataSize; in.data8=5;
    if(IOConnectCallStructMethod(conn, KERNEL_INDEX_SMC, &in, sz, &out, &sz)) return -1;
    if(out.result) return -1;
    memcpy(buf, out.bytes, ki.dataSize);
    *len = ki.dataSize; *type = ki.dataType;
    return 0;
}

static int smc_write(const char *key, unsigned char *buf, UInt32 len){
    keyinfo_t ki;
    if(smc_keyinfo(key,&ki)) return -1;
    if(len != ki.dataSize) return -2;
    K in={0}, out={0}; size_t sz=sizeof(K);
    in.key=s2k(key); in.keyInfo.dataSize=ki.dataSize; in.data8=6;
    memcpy(in.bytes, buf, len);
    if(IOConnectCallStructMethod(conn, KERNEL_INDEX_SMC, &in, sz, &out, &sz)) return -1;
    if(out.result) return -1;
    return 0;
}

static void reply(int fd, const char *s){ write(fd, s, strlen(s)); }

static void handle(int fd, char *line){
    char cmd[32]={0}, key[16]={0}, hex[80]={0};
    int n = sscanf(line, "%31s %15s %79s", cmd, key, hex);

    if(n>=2 && !strcmp(cmd,"read")){
        if(strlen(key)!=4){ reply(fd,"err badkey\n"); return; }
        unsigned char b[32]={0}; UInt32 len=0, type=0;
        if(smc_read(key,b,&len,&type)){ reply(fd,"err noread\n"); return; }
        char t[5]={0}; t[0]=(type>>24)&0xff;t[1]=(type>>16)&0xff;t[2]=(type>>8)&0xff;t[3]=type&0xff;
        char out[128]; int o = snprintf(out,sizeof out,"ok %s %u ",t,len);
        for(UInt32 i=0;i<len && o < (int)sizeof(out)-3;i++) o += snprintf(out+o,sizeof(out)-o,"%02x",b[i]);
        snprintf(out+o,sizeof(out)-o,"\n");
        reply(fd,out); return;
    }

    if(n>=3 && !strcmp(cmd,"write")){
        if(strlen(key)!=4){ reply(fd,"err badkey\n"); return; }
        if(!writable(key)){ reply(fd,"err forbidden\n"); return; }
        unsigned char b[32]={0}; UInt32 len=0;
        size_t hl = strlen(hex);
        if(hl%2 || hl/2>32){ reply(fd,"err badhex\n"); return; }
        for(size_t i=0;i<hl;i+=2){ unsigned v; if(sscanf(hex+i,"%2x",&v)!=1){ reply(fd,"err badhex\n"); return; } b[len++]=(unsigned char)v; }
        if(!strncmp(key,"ACLC",4) && !led_ok(b,len)){ reply(fd,"err forbidden\n"); return; }
        int r = smc_write(key,b,len);
        reply(fd, r==0 ? "ok\n" : (r==-2 ? "err badsize\n" : "err nowrite\n"));
        return;
    }

    if(!strcmp(cmd,"tasks")){
        FILE *p = popen("/usr/bin/powermetrics --samplers tasks --show-process-energy "
                        "-n 1 -i 400 2>/dev/null", "r");
        if(!p){ reply(fd,"err nopower\n"); return; }
        reply(fd,"ok begin\n");
        char buf[1024];
        while(fgets(buf,sizeof buf,p)) write(fd,buf,strlen(buf));
        pclose(p);
        reply(fd,"\nok end\n");
        return;
    }

    if(!strcmp(cmd,"ping")){ reply(fd,"ok pong\n"); return; }
    reply(fd,"err badcmd\n");
}

int main(int argc, char **argv){
    if(smc_open()){ fprintf(stderr,"cannot open AppleSMC\n"); return 1; }

    unlink(SOCK_PATH);
    int s = socket(AF_UNIX, SOCK_STREAM, 0);
    if(s < 0){ perror("socket"); return 1; }
    struct sockaddr_un a = {0};
    a.sun_family = AF_UNIX;
    strncpy(a.sun_path, SOCK_PATH, sizeof(a.sun_path)-1);
    if(bind(s,(struct sockaddr*)&a,sizeof a)){ perror("bind"); return 1; }
    // Only the owning user may talk to the daemon.
    if(argc > 1){ uid_t u = (uid_t)strtoul(argv[1], NULL, 10); chown(SOCK_PATH, u, (gid_t)-1); }
    chmod(SOCK_PATH, 0600);
    listen(s, 8);

    for(;;){
        int c = accept(s,NULL,NULL);
        if(c < 0){ if(errno==EINTR) continue; break; }
        char line[512]={0};
        ssize_t n = read(c, line, sizeof(line)-1);
        if(n > 0){
            line[n]=0;
            char *nl = strpbrk(line,"\r\n"); if(nl) *nl=0;
            handle(c, line);
        }
        close(c);
    }
    return 0;
}
