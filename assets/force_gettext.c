#define _GNU_SOURCE
#include <dlfcn.h>
#include <errno.h>
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdarg.h>

static __thread int TLS_IN_HOOK = 0;

/* ------------ logging ------------ */
static int want_log(void){ const char* v=getenv("FORCE_LOG"); return v && strcmp(v,"1")==0; }
static void LOG2(const char* tag, const char* a, const char* b, const char* c){
  if(!want_log()) return;
  int saved=errno;
  const char* p=getenv("FORCE_LOG_PATH");
  if(!p||!*p) p="/data/data/com.termux/files/usr/var/tmp/force_gettext.log";
  FILE* f=fopen(p,"a"); if(!f){ errno=saved; return; }
  fprintf(f,"[%s] %s | %s | %s\n", tag, a?a:"", b?b:"", c?c:"");
  fclose(f);
  errno=saved;
}

/* ------------ normalize ------------ */
static unsigned char u8(const char* p,int i){ return (unsigned char)p[i]; }
static const char* ctx_tail(const char* s){ const char* d=strchr(s? s:"", '\004'); return d? d+1 : (s? s:""); }
static void normalize_into(const char* in_raw, char* out, size_t cap, int to_lower){
  const char* in = ctx_tail(in_raw); if(!in){ out[0]='\0'; return; }
  size_t o=0; int tag=0, ws=0;
  for(const char* p=in; *p; ){
    unsigned char c=*p;
    size_t width=1;
    if(c=='<'){ tag=1; p++; continue; }
    if(tag){ if(c=='>') tag=0; p++; continue; }
    if(c=='\n'||c=='\r'||c=='\t'||c==' '){ ws=1; p++; continue; }
    if(c=='_'){ p++; continue; }
    if(c==0xE2 && u8(p,1)==0x80 && (u8(p,2)==0x98 || u8(p,2)==0x99)){ c='\''; width=3; }
    else if(c==0xE2 && u8(p,1)==0x80 && (u8(p,2)==0x9C || u8(p,2)==0x9D)){ c='"'; width=3; }
    else if(c==0xE2 && u8(p,1)==0x80 && (u8(p,2)==0x93 || u8(p,2)==0x94)){ c='-'; width=3; }
    if(ws){ if(o+1<cap) out[o++]=' '; ws=0; }
    if(to_lower && c>='A'&&c<='Z') c=(char)(c-'A'+'a');
    if(o+1<cap) out[o++]=c;
    p+=width;
  }
  if(ws && o+1<cap) out[o++]=' ';
  out[o]='\0'; while(o>0 && out[o-1]==' ') out[--o]='\0';
  size_t a=0; while(out[a]==' ') a++; if(a) memmove(out, out+a, o-a+1);
}
static void normalize_key(const char* in, char* out, size_t cap){ normalize_into(in,out,cap,1); }

/* ===== fwd decls ===== */
static const char* try_all(const char* dom, const char* msgid);
static const char* hard_override_core(const char* raw);
void gtk_message_dialog_set_markup(void* dlg, const char* str);

/* ------------ allowlist ------------ */
static int override_allowed_for(const char* domain){
  const char* allow=getenv("FORCE_OVR_ALLOW");
  if(!allow||!*allow)
    allow="messages gtk30 glib20 libxfce4ui-2 xfce4-about mousepad xfdesktop thunar thunarx exo exo-2 garcon xfce4-terminal catfish";
  if(domain){
    if(strncmp(domain,"gimp",4)==0) return 0;
    if(strncmp(domain,"inkscape",8)==0) return 0;
    if(strcmp(domain,"messages")==0) return 1;
  }
  if(!domain||!*domain) return 1;
  size_t n=strlen(domain); const char* p=allow;
  while(*p){ while(*p==' ') p++; const char* s=p; while(*p&&*p!=' ') p++; size_t m=(size_t)(p-s);
    if(m==n && strncmp(s,domain,n)==0) return 1; }
  return 0;
}

/* ------------ hard overrides ------------ */
typedef struct { const char* k; const char* v; } KV;
static const char SAVE_CHANGES_MARKUP[] =
  "<span weight='bold' size='larger'>닫기 전에 변경 사항을 저장하시겠습니까?</span>";
static const KV EXACT[]={
  {"File","파일"},{"_File","파일(_F)"},{"Edit","편집"},{"_Edit","편집(_E)"},
  {"View","보기"},{"_View","보기(_V)"},{"Go","이동"},{"_Go","이동(_G)"},
  {"Bookmarks","북마크"},{"_Bookmarks","북마크(_B)"},
  {"Help","도움말"},{"_Help","도움말(_H)"},
  {"_Save","저장(_S)"},{"Save","저장"},{"Don't Save","저장 안 함"},{"Don’t Save","저장 안 함"},
  {"_Cancel","취소"},{"Cancel","취소"},
  {"Save Changes","변경 사항 저장"},

  /* Mousepad 헤드라인: 굵게+큰 글씨 */
  {"Do you want to save the changes before closing?", SAVE_CHANGES_MARKUP},
  {"If you don't save the document, all the changes will be lost.","문서를 저장하지 않으면 모든 변경 사항이 사라집니다."},

  {"Stock label|_Save","저장(_S)"},{"Stock label|Save","저장"},
  {"Stock label|Don't Save","저장 안 함"},{"Stock label|Don’t Save","저장 안 함"},
  {"Stock label|_Cancel","취소"},{"Stock label|Cancel","취소"},
  {"Stock label|Save Changes","변경 사항 저장"},

  /* 세션 복구 */
  {"It seems that the previous session did not end normally. Do you want to restore the available data?","이전 세션이 정상적으로 종료되지 않은 것 같습니다. 사용 가능한 데이터를 복구하시겠습니까?"},
  {"If not, all this data will be lost.","복구하지 않으면 이 데이터는 모두 손실됩니다."},
  {"It seems that the previous session did not end normally. Do you want to restore the available data? If not, all this data will be lost.","이전 세션이 정상적으로 종료되지 않은 것 같습니다. 사용 가능한 데이터를 복구하시겠습니까? 복구하지 않으면 이 데이터는 모두 손실됩니다."},

  /* 바탕화면 우클릭 3종 */
  {"Open Terminal Here","여기서 터미널 열기"},{"_Open Terminal Here","여기서 터미널 열기"},
  {"Find in this folder","이 폴더에서 찾기"},{"Find in This Folder","이 폴더에서 찾기"},
  {"Search in this folder","이 폴더에서 검색"},
  {"Scripts","스크립트"},

  /* 런처 라벨 */
  {"Attention","주의"},
  {"Untrusted application launcher","신뢰할 수 없는 프로그램 실행 아이콘"},
  {"Launch Anyway","어쨌든 실행"},{"_Launch Anyway","어쨌든 실행(_L)"},
  {"Mark As Secure And Launch","신뢰로 표시하고 실행"},{"_Mark As Secure And Launch","신뢰로 표시하고 실행(_M)"},

  /* Timeout 직일치 */
  {"Timeout was reached","시간 제한에 도달했습니다"},
  {"Operation timed out","시간 제한에 도달했습니다"},
  {"Timed out","시간 제한에 도달했습니다"},
  {"The connection timed out","시간 제한에 도달했습니다"},

  /* ===== xfce4-about ===== */
  /* 창 제목 */
  {"About the Xfce Desktop Environment","Xfce 데스크톱 환경 정보"},
  /* 탭 */
  {"System","시스템"},
  {"Information","정보"},{"Info","정보"},{"About","정보"},
  {"Credits","만든 사람"},{"Contributors","만든 사람"},
  {"Copyright","저작권"},
  /* 버튼 */
  {"_Close","닫기(_C)"},{"Close","닫기"},{"_Help","도움말(_H)"},
  /* 라벨(좌측 컬럼) */
  {"Device","장치"},
  {"OS Name","운영 체제명"},
  {"OS Type","운영 체제 형식"},
  {"Distributor","제공자"},
  {"Xfce Version","Xfce 버전"},
  {"GTK Version","GTK 버전"},
  {"Kernel Version","커널 버전"},
  {"Windowing System","창 관리 시스템"},
  {"Memory","메모리"},
};

/* ===== Launcher: 정확히 2줄 + 빈 줄 ===== */
static __thread int TLS_IS_LAUNCHER = 0;
static const char LAUNCHER_DETAIL_TEXT[] =
  "이 실행 아이콘은 안전하지 않은 위치에 있거나 신뢰/실행 가능한 파일로 표시되어 있지 않습니다. 이 프로그램을 신뢰하지 않으면 취소를 누르세요.\n\n";
/* Only Thunar's untrusted-launcher warning ("The desktop file %s is in an
   insecure location ..."); other texts that mention desktop files keep theirs. */
static const char* dyn_launcher_detail(const char* raw){
  if(!raw) return NULL;
  raw=ctx_tail(raw);
  if(strncmp(raw,"The desktop file ",17)==0 && strstr(raw," is in an insecure location")){
    TLS_IS_LAUNCHER = 1;
    return LAUNCHER_DETAIL_TEXT;
  }
  return NULL;
}

/* 일반 텍스트 setter(창 제목·일반 라벨)용 — 대소문자/밑줄/태그를 지우는 정규화 폴백을
   타지 않고, 허용 도메인에서 마크업이 아닌 정확 일치 문자열만 치환한다. */
static const char* hard_override_plain_exact(const char* raw){
  if(!raw || !*raw) return NULL;
  if(!override_allowed_for(NULL)) return NULL;
  const char* literal=ctx_tail(raw);
  for(size_t i=0;i<sizeof(EXACT)/sizeof(EXACT[0]); ++i){
    if(strcmp(literal,EXACT[i].k)==0){
      if(EXACT[i].v == SAVE_CHANGES_MARKUP) return NULL;
      return EXACT[i].v;
    }
  }
  return NULL;
}

/* 핵심 오버라이드 — 문자열 전체가 키와 같을 때만 바꾼다. GTK setter 훅은 창
   제목이나 파일 이름 같은 임의의 텍스트도 받으므로 부분 일치로 바꾸지 않는다. */
static const char* hard_override_core(const char* raw){
  if(!raw) return NULL;

  /* 런처 본문(2줄 고정) */
  const char* d = dyn_launcher_detail(raw); if(d) return d;

  /* Preserve mnemonic-bearing labels before normalization removes underscores. */
  const char* literal=ctx_tail(raw);
  for(size_t i=0;i<sizeof(EXACT)/sizeof(EXACT[0]); ++i){
    if(strcmp(literal,EXACT[i].k)==0) return EXACT[i].v;
  }

  /* Normalized fallback still handles punctuation and formatting variants. */
  char body[1024]; normalize_key(raw, body, sizeof(body));
  for(size_t i=0;i<sizeof(EXACT)/sizeof(EXACT[0]); ++i){
    char keyn[1024]; normalize_key(EXACT[i].k, keyn, sizeof(keyn));
    if(strcmp(body,keyn)==0) return EXACT[i].v;
  }
  return NULL;
}

/* ------------ .mo loader/cache ------------ */
typedef struct Entry{ char* key; char* val; struct Entry* next; } Entry;
typedef struct Dict{ Entry** b; size_t n; } Dict;
static uint32_t djb2(const char*s){ uint32_t h=5381; int c; while((c=*s++)) h=((h<<5)+h)+c; return h; }
static Dict* dict_new(size_t n){ Dict* d=calloc(1,sizeof(Dict)); d->n=n?n:1024; d->b=calloc(d->n,sizeof(Entry*)); return d; }
static void dict_put(Dict* d,const char*k,const char*v){ if(!d||!k||!v) return; uint32_t h=djb2(k)%d->n; Entry* e=malloc(sizeof(*e)); e->key=strdup(k); e->val=strdup(v); e->next=d->b[h]; d->b[h]=e; }
static const char* dict_get(Dict* d,const char*k){ if(!d||!k) return NULL; uint32_t h=djb2(k)%d->n; for(Entry* e=d->b[h]; e; e=e->next) if(strcmp(e->key,k)==0) return e->val; return NULL; }

static uint32_t sw(uint32_t x){ return (x>>24)|((x>>8)&0xFF00)|((x<<8)&0xFF0000)|(x<<24); }
typedef struct { Dict* d; char* blob; size_t len; int be; } Cat;
static int rf(const char* p,char**o,size_t*L){
  FILE* f=fopen(p,"rb"); if(!f) return -1; fseek(f,0,2); long n=ftell(f);
  if(n<=0||n>50*1024*1024){ fclose(f); return -1; }
  fseek(f,0,0); char* b=malloc((size_t)n); if(!b){ fclose(f); return -1; }
  if(fread(b,1,(size_t)n,f)!=(size_t)n){ fclose(f); free(b); return -1; }
  fclose(f); *o=b; *L=(size_t)n; return 0;
}
static uint32_t rd32(const char*p,int be){ uint32_t v; memcpy(&v,p,sizeof(v)); return be?sw(v):v; }
static Cat* loadmo(const char* path){
  char* b=NULL; size_t L=0; if(rf(path,&b,&L)!=0) return NULL;
  if(L<28){ free(b); return NULL; }
  uint32_t magic=rd32(b,0); int be=0;
  if(magic==0x950412de) be=0; else if(magic==0xde120495) be=1; else { free(b); return NULL; }
  uint32_t n=rd32(b+8,be), oo=rd32(b+12,be), ot=rd32(b+16,be);
  if(n>1000000||oo>L||ot>L||n>(L-oo)/8||n>(L-ot)/8){ free(b); return NULL; }
  Dict* d=dict_new(n*2+1);
  for(uint32_t i=0;i<n;i++){
    uint32_t olen=rd32(b+(size_t)oo+(size_t)i*8,be), ooff=rd32(b+(size_t)oo+(size_t)i*8+4,be);
    uint32_t tlen=rd32(b+(size_t)ot+(size_t)i*8,be), toff=rd32(b+(size_t)ot+(size_t)i*8+4,be);
    /* Length excludes the final NUL, but may include plural-form separators.
       Subtract before comparing so corrupt 32-bit lengths cannot wrap. */
    if(ooff>=L||toff>=L||olen>=L-ooff||tlen>=L-toff) continue;
    if(b[(size_t)ooff+olen]!='\0'||b[(size_t)toff+tlen]!='\0') continue;
    dict_put(d, b+ooff, b+toff);
  }
  free(b);
  Cat* c=calloc(1,sizeof(Cat)); if(!c) return NULL;
  c->d=d; c->blob=NULL; c->len=L; c->be=be; return c;
}

/* ------------ domain helpers ------------ */
typedef struct Dom{ char* name; Cat* c; struct Dom* next; } Dom;
static Dom* g=NULL; static pthread_mutex_t g_lock=PTHREAD_MUTEX_INITIALIZER;
static const char* envd(const char* k,const char* def){ const char* v=getenv(k); return (v&&*v)?v:def; }
static Cat* loaddom_locked(const char* dom){
  for(Dom* d=g; d; d=d->next) if(strcmp(d->name,dom)==0) return d->c;
  const char* root=envd("FORCE_TEXTDOMAINDIR", envd("TEXTDOMAINDIR","/data/data/com.termux/files/usr/share/locale"));
  const char* lang=envd("FORCE_LANGUAGE","ko");
  const char* langs[3]={0}; if(lang && strchr(lang,'_')){ langs[0]=lang; langs[1]="ko"; } else { langs[0]=lang?lang:"ko"; }
  char path[512]; Cat* c=NULL;
  for(int i=0; langs[i]; i++){ snprintf(path,sizeof(path),"%s/%s/LC_MESSAGES/%s.mo", root, langs[i], dom); c=loadmo(path); if(c) break; }
  Dom* nd=calloc(1,sizeof(Dom)); nd->name=strdup(dom); nd->c=c; nd->next=g; g=nd; return c;
}
static Cat* loaddom(const char* dom){ if(!dom||!*dom) return NULL; pthread_mutex_lock(&g_lock); Cat* c=loaddom_locked(dom); pthread_mutex_unlock(&g_lock); return c; }

static const char* dom_of(const char* d){ if(d&&*d) return d; const char* td=getenv("TEXTDOMAIN"); return (td&&*td)?td:"messages"; }
static const char* lookup(const char* dom,const char* key){ if(!dom||!key||!*key) return NULL; Cat* c=loaddom(dom); return c?dict_get(c->d,key):NULL; }
static const char* fallback(const char* key){
  const char* list=getenv("FALLBACK_DOMAINS"); if(!list||!key||!*key) return NULL;
  const char* p=list; while(*p){
    while(*p==' ') p++;
    const char* s=p;
    while(*p && *p!=' ') p++;
    size_t n=(size_t)(p-s); if(!n) break; char dom[128];
    if(n>=sizeof(dom)) n=sizeof(dom)-1;
    memcpy(dom,s,n);
    dom[n]='\0';
    const char* t=lookup(dom,key); if(t) return t;
  } return NULL;
}
static char* join_ctx(const char* ctx,const char* msg){
  size_t a=strlen(ctx?ctx:""), b=strlen(msg); char* k=malloc(a+1+b+1); if(!k) return NULL;
  memcpy(k,ctx?ctx:"",a); k[a]='\004'; memcpy(k+a+1,msg,b+1); return k;
}
static const char* const CTXS[]={
  "Menu","Action","Stock label","Stock item",
  "ThunarActions","ThunarStandardView","ThunarLauncher",
  "ThunarxMenuProvider","ThunarxAction","Question","Dialog","Message","Title", NULL
};

/* ------------ lookup core ------------ */
static const char* try_all(const char* dom,const char* msgid){
  if(!msgid||!*msgid) return NULL;
  if(override_allowed_for(dom)){ const char* hv=hard_override_core(msgid); if(hv) return hv; }
  const char* t=lookup(dom,msgid); if(t) return t;

  const char* d=strchr(msgid,'\004');
  if(d){ const char* m=d+1; if(*m){ if(!t) t=lookup(dom,m); if(!t && m[0]=='_' && m[1]!='\0') t=lookup(dom,m+1); } }
  else if(!t && msgid[0]=='_' && msgid[1]!='\0') t=lookup(dom,msgid+1);
  if(t) return t;

  const char* base = d ? (d+1) : msgid;
  if(*base){
    for(const char* const* C=CTXS; *C; ++C){
      char* k=join_ctx(*C, base); if(!k) continue;
      t=lookup(dom,k); free(k); if(t) return t;
    }
  }

  if(!t) t=fallback(msgid);
  if(!t && d){ const char* m=d+1; if(*m){ t=fallback(m); if(!t && m[0]=='_' && m[1]!='\0') t=fallback(m+1); } }
  else if(!t && msgid[0]=='_' && msgid[1]!='\0') t=fallback(msgid+1);
  return t;
}

/* ------------ GTK size helper (launcher 전용) ------------ */
static void widen_if_launcher(void *dlg){
  if(!TLS_IS_LAUNCHER || !dlg) return;
  TLS_IS_LAUNCHER = 0;
  static void (*p_gtk_window_set_default_size)(void*,int,int) = NULL;
  static void (*p_gtk_widget_set_size_request)(void*,int,int) = NULL;
  if(!p_gtk_window_set_default_size)
    p_gtk_window_set_default_size = (void(*)(void*,int,int)) dlsym(RTLD_NEXT, "gtk_window_set_default_size");
  if(!p_gtk_widget_set_size_request)
    p_gtk_widget_set_size_request = (void(*)(void*,int,int)) dlsym(RTLD_NEXT, "gtk_widget_set_size_request");
  if(p_gtk_widget_set_size_request) p_gtk_widget_set_size_request(dlg, 680, -1);
  if(p_gtk_window_set_default_size) p_gtk_window_set_default_size(dlg, 680, -1);
}

/* ------------ real symbols ------------ */
static const char* (*rgd)(const char*,const char*)=NULL;
static const char* (*rgdc)(const char*,const char*,int)=NULL;
static const char* (*rgdp2)(const char*,const char*,const char*)=NULL;
static const char* (*r_gettext)(const char*)=NULL;
static const char* (*r_dgettext)(const char*,const char*)=NULL;
static const char* (*r_dcgettext)(const char*,const char*,int)=NULL;
static const char* (*r_ngettext)(const char*,const char*,unsigned long)=NULL;
static const char* (*r_dngettext)(const char*,const char*,const char*,unsigned long)=NULL;
static const char* (*r_dcngettext)(const char*,const char*,const char*,unsigned long,int)=NULL;

/* GTK message dialog constructors */
static void* (*real_gtk_message_dialog_new)(void*,int,int,int,const char*,...)=NULL;
static void* (*real_gtk_message_dialog_new_with_markup)(void*,int,int,int,const char*,...)=NULL;
/* GLib escapes the arguments of gtk_message_dialog_new_with_markup the same way. */
static char* (*r_markup_vprintf_escaped)(const char*,va_list)=NULL;
static void (*r_g_free)(void*)=NULL;

static void ensure_syms(void){
  if(!rgd)   rgd   = dlsym(RTLD_NEXT,"g_dgettext");
  if(!rgdc)  rgdc  = dlsym(RTLD_NEXT,"g_dcgettext");
  if(!rgdp2) rgdp2 = dlsym(RTLD_NEXT,"g_dpgettext2");
  if(!r_gettext)    r_gettext    = dlsym(RTLD_NEXT,"gettext");
  if(!r_dgettext)   r_dgettext   = dlsym(RTLD_NEXT,"dgettext");
  if(!r_dcgettext)  r_dcgettext  = dlsym(RTLD_NEXT,"dcgettext");
  if(!r_ngettext)   r_ngettext   = dlsym(RTLD_NEXT,"ngettext");
  if(!r_dngettext)  r_dngettext  = dlsym(RTLD_NEXT,"dngettext");
  if(!r_dcngettext) r_dcngettext = dlsym(RTLD_NEXT,"dcngettext");
  if(!real_gtk_message_dialog_new)
    real_gtk_message_dialog_new=(void*(*)(void*,int,int,int,const char*,...))dlsym(RTLD_NEXT,"gtk_message_dialog_new");
  if(!real_gtk_message_dialog_new_with_markup)
    real_gtk_message_dialog_new_with_markup=(void*(*)(void*,int,int,int,const char*,...))dlsym(RTLD_NEXT,"gtk_message_dialog_new_with_markup");
  if(!r_markup_vprintf_escaped)
    r_markup_vprintf_escaped=(char*(*)(const char*,va_list))dlsym(RTLD_DEFAULT,"g_markup_vprintf_escaped");
  if(!r_g_free) r_g_free=(void(*)(void*))dlsym(RTLD_DEFAULT,"g_free");
}

/* Format without a fixed limit so long text is neither cut short nor split
   inside a UTF-8 character. NULL only when memory runs out. */
static char* format_alloc(const char* fmt, va_list ap){
  va_list cp; va_copy(cp,ap);
  int n=vsnprintf(NULL,0,fmt,cp); va_end(cp);
  if(n<0) return NULL;
  char* s=malloc((size_t)n+1);
  if(s) vsnprintf(s,(size_t)n+1,fmt,ap);
  return s;
}

static char* escape_percent_alloc(const char* s){
  if(!s) return NULL;
  size_t extra=0, len=0;
  for(const char* p=s; *p; ++p){ ++len; if(*p=='%') ++extra; }
  char* out=malloc(len+extra+1);
  if(!out) return NULL;
  char* o=out;
  for(const char* p=s; *p; ++p){
    *o++=*p;
    if(*p=='%') *o++='%';
  }
  *o='\0';
  return out;
}

/* ------------ gettext hooks ------------ */
const char* g_dgettext(const char* domain,const char* msgid){
  int saved=errno;
  ensure_syms();
  if(!msgid || !*msgid || TLS_IN_HOOK){ errno=saved; return (msgid && rgd)?rgd(domain,msgid):msgid; }
  TLS_IN_HOOK=1;
  const char* D=dom_of(domain);
  const char* t=try_all(D,msgid);
  if(!t) LOG2("MISS",D,NULL,msgid);
  TLS_IN_HOOK=0;
  if(t){ errno=saved; return t; }
  const char* res=rgd?rgd(domain,msgid):msgid;
  errno=saved;
  return res;
}
const char* g_dcgettext(const char* domain,const char* msgid,int category){
  int saved=errno;
  ensure_syms(); (void)category;
  if(!msgid || !*msgid || TLS_IN_HOOK){ errno=saved; return (msgid && rgdc)?rgdc(domain,msgid,category):msgid; }
  TLS_IN_HOOK=1;
  const char* D=dom_of(domain);
  const char* t=try_all(D,msgid);
  if(!t) LOG2("MISS",D,NULL,msgid);
  TLS_IN_HOOK=0;
  if(t){ errno=saved; return t; }
  const char* res=rgdc?rgdc(domain,msgid,category):msgid;
  errno=saved;
  return res;
}
const char* g_dpgettext2(const char* domain,const char* context,const char* msgid){
  int saved=errno;
  ensure_syms();
  if(!msgid || !*msgid || TLS_IN_HOOK){ errno=saved; return (msgid && rgdp2)?rgdp2(domain,context,msgid):msgid; }
  TLS_IN_HOOK=1;
  const char* t=NULL;
  if(override_allowed_for(domain)){
    /* Hard overrides match the message body; context belongs to catalog lookup. */
    t=hard_override_core(msgid);
  }
  if(!t){
    const char* D=dom_of(domain);
    if(context&&*context){
      char* k=join_ctx(context,msgid);
      if(k){ t=lookup(D,k); if(!t) t=fallback(k); free(k); }
    }
    if(!t) t=lookup(D,msgid);
    if(!t&&msgid[0]=='_'&&msgid[1]!='\0') t=lookup(D,msgid+1);
    if(!t) t=fallback(msgid);
    if(!t&&msgid[0]=='_'&&msgid[1]!='\0') t=fallback(msgid+1);
  }
  TLS_IN_HOOK=0;
  if(t){ errno=saved; return t; }
  const char* res=rgdp2?rgdp2(domain,context,msgid):msgid;
  errno=saved;
  return res;
}

const char* gettext(const char* m){
  int saved=errno;
  ensure_syms();
  if(!m || !*m || TLS_IN_HOOK){ errno=saved; return (m && r_gettext)?r_gettext(m):m; }
  TLS_IN_HOOK=1;
  const char* D=dom_of(NULL);
  const char* t=try_all(D,m);
  TLS_IN_HOOK=0;
  if(t){ errno=saved; return t; }
  const char* res=r_gettext? r_gettext(m):m;
  errno=saved;
  return res;
}
const char* dgettext(const char* d,const char* m){
  int saved=errno;
  ensure_syms();
  if(!m || !*m || TLS_IN_HOOK){ errno=saved; return (m && r_dgettext)?r_dgettext(d,m):m; }
  TLS_IN_HOOK=1;
  const char* D=dom_of(d);
  const char* t=try_all(D,m);
  TLS_IN_HOOK=0;
  if(t){ errno=saved; return t; }
  const char* res=r_dgettext? r_dgettext(d,m):m;
  errno=saved;
  return res;
}
const char* dcgettext(const char* d,const char* m,int c){
  int saved=errno;
  ensure_syms(); (void)c;
  if(!m || !*m || TLS_IN_HOOK){ errno=saved; return (m && r_dcgettext)?r_dcgettext(d,m,c):m; }
  TLS_IN_HOOK=1;
  const char* D=dom_of(d);
  const char* t=try_all(D,m);
  TLS_IN_HOOK=0;
  if(t){ errno=saved; return t; }
  const char* res=r_dcgettext? r_dcgettext(d,m,c):m;
  errno=saved;
  return res;
}
const char* ngettext(const char* s,const char* p,unsigned long n){
  int saved=errno;
  ensure_syms();
  if(!s || !*s || TLS_IN_HOOK){ errno=saved; return (s && r_ngettext)? r_ngettext(s,p,n):(n==1?s:p); }
  TLS_IN_HOOK=1;
  const char* D=dom_of(NULL);
  const char* t=try_all(D,s);
  TLS_IN_HOOK=0;
  if(t){ errno=saved; return t; }
  const char* res=r_ngettext? r_ngettext(s,p,n):(n==1?s:p);
  errno=saved;
  return res;
}
const char* dngettext(const char* d,const char* s,const char* p,unsigned long n){
  int saved=errno;
  ensure_syms();
  if(!s || !*s || TLS_IN_HOOK){ errno=saved; return (s && r_dngettext)? r_dngettext(d,s,p,n):(n==1?s:p); }
  TLS_IN_HOOK=1;
  const char* D=dom_of(d);
  const char* t=try_all(D,s);
  TLS_IN_HOOK=0;
  if(t){ errno=saved; return t; }
  const char* res=r_dngettext? r_dngettext(d,s,p,n):(n==1?s:p);
  errno=saved;
  return res;
}
const char* dcngettext(const char* d,const char* s,const char* p,unsigned long n,int c){
  int saved=errno;
  ensure_syms(); (void)c;
  if(!s || !*s || TLS_IN_HOOK){ errno=saved; return (s && r_dcngettext)? r_dcngettext(d,s,p,n,c):(n==1?s:p); }
  TLS_IN_HOOK=1;
  const char* D=dom_of(d);
  const char* t=try_all(D,s);
  TLS_IN_HOOK=0;
  if(t){ errno=saved; return t; }
  const char* res=r_dcngettext? r_dcngettext(d,s,p,n,c):(n==1?s:p);
  errno=saved;
  return res;
}

/* ------------ GTK hooks ------------ */
static void (*real_gtk_window_set_title)(void*,const char*)=NULL;
void gtk_window_set_title(void* win,const char* title){
  if(!real_gtk_window_set_title) real_gtk_window_set_title=(void(*)(void*,const char*))dlsym(RTLD_NEXT,"gtk_window_set_title");
  if(!real_gtk_window_set_title) return;
  const char* out=title; const char* hv=hard_override_plain_exact(title); if(hv) out=hv;
  real_gtk_window_set_title(win,out);
}

/* Plain dialogs retain literal text; only our known headline opts into markup. */
void* gtk_message_dialog_new(void* parent,int flags,int type,int buttons,const char* fmt,...){
  ensure_syms();
  if(!real_gtk_message_dialog_new) return NULL;
  if(!fmt) return real_gtk_message_dialog_new(parent,flags,type,buttons,NULL);
  va_list ap; va_start(ap,fmt); char* buf=format_alloc(fmt,ap); va_end(ap);
  const char* out=buf?buf:"";
  const char* hv=override_allowed_for(NULL)?hard_override_core(out):NULL; if(hv) out=hv;

  void* dlg = real_gtk_message_dialog_new(parent,flags,type,buttons,"%s",out);

  /* gettext may already have supplied this controlled translation to the caller. */
  if (strcmp(out,SAVE_CHANGES_MARKUP)==0) {
    gtk_message_dialog_set_markup(dlg, out);
  }
  widen_if_launcher(dlg);
  free(buf);
  return dlg;
}

void* gtk_message_dialog_new_with_markup(void* parent,int flags,int type,int buttons,const char* fmt,...){
  ensure_syms();
  if(!fmt) return real_gtk_message_dialog_new_with_markup ? real_gtk_message_dialog_new_with_markup(parent,flags,type,buttons,NULL) : NULL;
  if(!real_gtk_message_dialog_new) return NULL;
  /* Arguments are escaped like GTK does, so a file name holding '<' or '&'
     stays text instead of breaking the markup. */
  int escaped=r_markup_vprintf_escaped!=NULL;
  va_list ap; va_start(ap,fmt);
  char* buf=escaped? r_markup_vprintf_escaped(fmt,ap) : format_alloc(fmt,ap);
  va_end(ap);
  const char* out=buf?buf:"";
  const char* hv=override_allowed_for(NULL)?hard_override_core(out):NULL; if(hv) out=hv;

  void* dlg = real_gtk_message_dialog_new(parent,flags,type,buttons,"%s",out);
  gtk_message_dialog_set_markup(dlg, out);

  widen_if_launcher(dlg);
  if(escaped && r_g_free) r_g_free(buf); else free(buf);
  return dlg;
}

static void (*real_gtk_message_dialog_set_markup)(void*,const char*)=NULL;
void gtk_message_dialog_set_markup(void* dlg,const char* str){
  if(!real_gtk_message_dialog_set_markup)
    real_gtk_message_dialog_set_markup=(void(*)(void*,const char*))dlsym(RTLD_NEXT,"gtk_message_dialog_set_markup");
  if(!real_gtk_message_dialog_set_markup) return;
  const char* out=str; const char* hv=override_allowed_for(NULL)?hard_override_core(str):NULL; if(hv) out=hv;
  real_gtk_message_dialog_set_markup(dlg,out);
}
static void (*real_gtk_message_dialog_format_secondary_text)(void*,const char*,...)=NULL;
void gtk_message_dialog_format_secondary_text(void* dlg,const char* fmt,...){
  if(!real_gtk_message_dialog_format_secondary_text)
    real_gtk_message_dialog_format_secondary_text=(void(*)(void*,const char*,...))dlsym(RTLD_NEXT,"gtk_message_dialog_format_secondary_text");
  if(!real_gtk_message_dialog_format_secondary_text) return;
  if(!fmt){ real_gtk_message_dialog_format_secondary_text(dlg,NULL); return; }
  va_list ap; va_start(ap,fmt); char* buf=format_alloc(fmt,ap); va_end(ap);
  const char* out=buf?buf:""; const char* hv=override_allowed_for(NULL)?hard_override_core(out):NULL; if(hv) out=hv;
  real_gtk_message_dialog_format_secondary_text(dlg,"%s",out);
  free(buf);
}
static void (*real_gtk_message_dialog_format_secondary_markup)(void*,const char*,...)=NULL;
void gtk_message_dialog_format_secondary_markup(void* dlg,const char* fmt,...){
  ensure_syms();
  if(!real_gtk_message_dialog_format_secondary_markup)
    real_gtk_message_dialog_format_secondary_markup=(void(*)(void*,const char*,...))dlsym(RTLD_NEXT,"gtk_message_dialog_format_secondary_markup");
  if(!real_gtk_message_dialog_format_secondary_markup) return;
  if(!fmt){ real_gtk_message_dialog_format_secondary_markup(dlg,NULL); return; }
  /* GTK3's gtk_message_dialog_format_secondary_markup calls g_markup_vprintf_escaped
     internally, which HTML-escapes %s arguments while preserving markup in the format
     string itself. Format with g_markup_vprintf_escaped once, then pass as a %%-escaped
     format string so legitimate markup tags (<b>, <span>) are not double-escaped. */
  int escaped=r_markup_vprintf_escaped!=NULL;
  va_list ap; va_start(ap,fmt);
  char* buf=escaped? r_markup_vprintf_escaped(fmt,ap) : format_alloc(fmt,ap);
  va_end(ap);
  const char* out=buf?buf:""; const char* hv=override_allowed_for(NULL)?hard_override_core(out):NULL; if(hv) out=hv;
  char* safe_fmt=escape_percent_alloc(out);
  if(safe_fmt){
    real_gtk_message_dialog_format_secondary_markup(dlg,safe_fmt);
    free(safe_fmt);
  }
  if(escaped && r_g_free) r_g_free(buf); else free(buf);
}

/* dialog buttons & labels/menus */
static void* (*real_gtk_dialog_add_button)(void*,const char*,int)=NULL;
void* gtk_dialog_add_button(void* dlg,const char* text,int response){
  if(!real_gtk_dialog_add_button)
    real_gtk_dialog_add_button=(void*(*)(void*,const char*,int))dlsym(RTLD_NEXT,"gtk_dialog_add_button");
  if(!real_gtk_dialog_add_button) return NULL;
  const char* out=text; const char* hv=override_allowed_for(NULL)?hard_override_core(text):NULL; if(hv) out=hv;
  return real_gtk_dialog_add_button(dlg,out,response);
}
static void (*real_gtk_dialog_add_buttons)(void*,const char*,...)=NULL;
void gtk_dialog_add_buttons(void* dlg,const char* first,...){
  if(!real_gtk_dialog_add_buttons)
    real_gtk_dialog_add_buttons=(void(*)(void*,const char*,...))dlsym(RTLD_NEXT,"gtk_dialog_add_buttons");
  if(!real_gtk_dialog_add_button)
    real_gtk_dialog_add_button=(void*(*)(void*,const char*,int))dlsym(RTLD_NEXT,"gtk_dialog_add_button");
  if(!real_gtk_dialog_add_button) return;
  va_list ap; va_start(ap,first);
  const char* texts[16]; int resps[16]; int n=0; const char* t=first;
  while(t && n<16){ int r=va_arg(ap,int); texts[n]=t; resps[n]=r; n++; t=va_arg(ap,const char*); }
  va_end(ap);
  for(int i=0;i<n;i++){
    const char* out=texts[i]; const char* hv=override_allowed_for(NULL)?hard_override_core(texts[i]):NULL; if(hv) out=hv;
    real_gtk_dialog_add_button(dlg,out,resps[i]);
  }
}

static void* (*real_gtk_button_new_with_label)(const char*)=NULL;
void* gtk_button_new_with_label(const char* label){
  if(!real_gtk_button_new_with_label)
    real_gtk_button_new_with_label=(void*(*)(const char*))dlsym(RTLD_NEXT,"gtk_button_new_with_label");
  if(!real_gtk_button_new_with_label) return NULL;
  const char* out=label; const char* hv=override_allowed_for(NULL)?hard_override_core(label):NULL; if(hv) out=hv;
  return real_gtk_button_new_with_label(out);
}
static void* (*real_gtk_button_new_with_mnemonic)(const char*)=NULL;
void* gtk_button_new_with_mnemonic(const char* label){
  if(!real_gtk_button_new_with_mnemonic)
    real_gtk_button_new_with_mnemonic=(void*(*)(const char*))dlsym(RTLD_NEXT,"gtk_button_new_with_mnemonic");
  if(!real_gtk_button_new_with_mnemonic) return NULL;
  const char* out=label; const char* hv=override_allowed_for(NULL)?hard_override_core(label):NULL; if(hv) out=hv;
  return real_gtk_button_new_with_mnemonic(out);
}
static void (*real_gtk_button_set_label)(void*,const char*)=NULL;
void gtk_button_set_label(void* btn,const char* label){
  if(!real_gtk_button_set_label)
    real_gtk_button_set_label=(void(*)(void*,const char*))dlsym(RTLD_NEXT,"gtk_button_set_label");
  if(!real_gtk_button_set_label) return;
  const char* out=label; const char* hv=override_allowed_for(NULL)?hard_override_core(label):NULL; if(hv) out=hv;
  real_gtk_button_set_label(btn,out);
}
static void* (*real_gtk_label_new)(const char*)=NULL;
void* gtk_label_new(const char* str){
  if(!real_gtk_label_new) real_gtk_label_new=(void*(*)(const char*))dlsym(RTLD_NEXT,"gtk_label_new");
  if(!real_gtk_label_new) return NULL;
  const char* out=str; const char* hv=hard_override_plain_exact(str); if(hv) out=hv;
  return real_gtk_label_new(out);
}
static void* (*real_gtk_label_new_with_mnemonic)(const char*)=NULL;
void* gtk_label_new_with_mnemonic(const char* str){
  if(!real_gtk_label_new_with_mnemonic)
    real_gtk_label_new_with_mnemonic=(void*(*)(const char*))dlsym(RTLD_NEXT,"gtk_label_new_with_mnemonic");
  if(!real_gtk_label_new_with_mnemonic) return NULL;
  const char* out=str; const char* hv=override_allowed_for(NULL)?hard_override_core(str):NULL; if(hv) out=hv;
  return real_gtk_label_new_with_mnemonic(out);
}
static void* (*real_gtk_menu_item_new_with_label)(const char*)=NULL;
void* gtk_menu_item_new_with_label(const char* label){
  if(!real_gtk_menu_item_new_with_label)
    real_gtk_menu_item_new_with_label=(void*(*)(const char*))dlsym(RTLD_NEXT,"gtk_menu_item_new_with_label");
  if(!real_gtk_menu_item_new_with_label) return NULL;
  const char* out=label; const char* hv=override_allowed_for(NULL)?hard_override_core(label):NULL; if(hv) out=hv;
  return real_gtk_menu_item_new_with_label(out);
}
static void* (*real_gtk_menu_item_new_with_mnemonic)(const char*)=NULL;
void* gtk_menu_item_new_with_mnemonic(const char* label){
  if(!real_gtk_menu_item_new_with_mnemonic)
    real_gtk_menu_item_new_with_mnemonic=(void*(*)(const char*))dlsym(RTLD_NEXT,"gtk_menu_item_new_with_mnemonic");
  if(!real_gtk_menu_item_new_with_mnemonic) return NULL;
  const char* out=label; const char* hv=override_allowed_for(NULL)?hard_override_core(label):NULL; if(hv) out=hv;
  return real_gtk_menu_item_new_with_mnemonic(out);
}
static void (*real_gtk_menu_item_set_label)(void*,const char*)=NULL;
void gtk_menu_item_set_label(void* mi,const char* label){
  if(!real_gtk_menu_item_set_label)
    real_gtk_menu_item_set_label=(void(*)(void*,const char*))dlsym(RTLD_NEXT,"gtk_menu_item_set_label");
  if(!real_gtk_menu_item_set_label) return;
  const char* out=label; const char* hv=override_allowed_for(NULL)?hard_override_core(label):NULL; if(hv) out=hv;
  real_gtk_menu_item_set_label(mi,out);
}
static void (*real_gtk_label_set_text)(void*,const char*)=NULL;
void gtk_label_set_text(void* lbl,const char* str){
  if(!real_gtk_label_set_text)
    real_gtk_label_set_text=(void(*)(void*,const char*))dlsym(RTLD_NEXT,"gtk_label_set_text");
  if(!real_gtk_label_set_text) return;
  const char* out=str; const char* hv=hard_override_plain_exact(str); if(hv) out=hv;
  real_gtk_label_set_text(lbl,out);
}
static void (*real_gtk_label_set_markup)(void*,const char*)=NULL;
void gtk_label_set_markup(void* lbl,const char* str){
  if(!real_gtk_label_set_markup)
    real_gtk_label_set_markup=(void(*)(void*,const char*))dlsym(RTLD_NEXT,"gtk_label_set_markup");
  if(!real_gtk_label_set_markup) return;
  const char* out=str; const char* hv=override_allowed_for(NULL)?hard_override_core(str):NULL; if(hv) out=hv;
  real_gtk_label_set_markup(lbl,out);
}
