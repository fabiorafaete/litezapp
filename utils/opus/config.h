/* config.h minimo para compilar o libopus (somente decodificador) embutido */
#ifndef ZAP_OPUS_CONFIG_H
#define ZAP_OPUS_CONFIG_H
#define OPUS_BUILD 1
#define USE_ALLOCA 1
#define HAVE_LRINT 1
#define HAVE_LRINTF 1
#define PACKAGE_VERSION "1.5.2"
#if defined(_WIN32) || defined(__MINGW32__)
# include <malloc.h>
#else
# define HAVE_ALLOCA_H 1
#endif
#endif
