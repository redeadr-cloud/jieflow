// Keep the child tied to this GUI session, even if the GUI crashes.
#include <errno.h>
#include <signal.h>
#include <stdlib.h>
#include <sys/wait.h>
#include <unistd.h>
#include <mach-o/dyld.h>
#include <limits.h>
#include <string.h>

static volatile sig_atomic_t stopped = 0;
static void stop(int signalNumber) { stopped=1; }

int main(int argc, char **argv) {
    if (argc != 3 || strcmp(argv[1], "-d")) return 64;
    pid_t owner=getppid();
    if (owner <= 1) return 1;
    char path[PATH_MAX];
    uint32_t len=sizeof(path);
    if (_NSGetExecutablePath(path,&len)) return 1;
    char *slash=strrchr(path,'/');
    if (!slash || (slash-path)+sizeof("/mihomo")>sizeof(path)) return 1;
    strcpy(slash, "/mihomo");
    signal(SIGINT,stop);
    signal(SIGTERM,stop);
    signal(SIGHUP,stop);
    pid_t core=fork();
    if (core<0) return 1;
    if (core==0) {
        execl(path,path,"-d",argv[2],(char *)NULL);
        _exit(127);
    }
    int status=0;
    while(!stopped && getppid()==owner) {
        pid_t ret=waitpid(core,&status,WNOHANG);
        if (ret==core) return WIFEXITED(status) ? WEXITSTATUS(status) : 1;
        if (ret<0 && errno!=EINTR) return 1;
        usleep(100000);
    }
    kill(core,SIGTERM);
    for (int i=0;i<60;i++) {
        if(waitpid(core,&status,WNOHANG)==core) return 0;
        usleep(10000);
    }
    kill(core,SIGKILL);
    waitpid(core,&status,0);
    return 0;
}
