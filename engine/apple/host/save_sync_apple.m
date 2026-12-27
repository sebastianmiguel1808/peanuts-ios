// Cloud saves on iOS: NSFileCoordinator wrapper around the plain file copies
// of Peanuts' save_sync.c weak defaults (peanuts/host/save_sync.h, ABI de 2
// argumentos). Adaptado en la tanda 17 desde el save_sync_apple.m de
// nxnative, cuya ABI de 3 argumentos (ss_cloud_id/ss_fetch_copy/
// ss_store_conditional/SS_STORE_ERR) no existe en el núcleo de Peanuts:
// declarar esos tipos solo habría movido el fallo al enlace, y el símbolo
// front_save_sync_fetch con otra aridad habría pisado el default débil
// leyendo un tercer argumento basura. Se conserva lo de plataforma:
// descargar el item de iCloud listado pero no materializado antes de leer y
// coordinar lectura/escritura con bird/fileproviderd; la copia en sí es la
// misma semántica que los defaults débiles de Peanuts (fetch: 1 copiado,
// 0 no hay, -1 fallo; store: .nosync junto al destino + rename, 1 hecho).
#import <Foundation/Foundation.h>
#include <TargetConditionals.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <stdio.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>
#include "save_sync.h"

#define MATERIALIZE_S 60   // the longest a fetch waits for a listed iCloud item to download; the host stops waiting sooner at the mount (FETCH_MS in save_sync.c)

static int copy_fd(int in, int out) {
    char buf[65536];
    for (;;) {
        ssize_t n = read(in, buf, sizeof buf);
        if (n < 0) { if (errno == EINTR) continue; return -1; }
        if (!n) return 0;
        for (ssize_t done = 0; done < n;) {
            ssize_t w = write(out, buf + done, (size_t)(n - done));
            if (w < 0) { if (errno == EINTR) continue; return -1; }
            done += w;
        }
    }
}

// Plain copy, same answers as Peanuts' weak default.
static int fetch_copy(const char *cloud, const char *local) {
    int in = open(cloud, O_RDONLY); if (in < 0) return errno == ENOENT ? 0 : -1;
    int out = open(local, O_WRONLY | O_CREAT | O_TRUNC, 0644); if (out < 0) { close(in); return -1; }
    int r = copy_fd(in, out); close(in);
    if (close(out)) r = -1;
    if (r) unlink(local);
    return r ? -1 : 1;
}

// Written beside the cloud file under a .nosync name (iCloud Drive does not upload those) and renamed over it: iCloud sees one whole new file.
static int store_copy(const char *local, const char *cloud) {
    char part[PATH_MAX]; snprintf(part, sizeof part, "%s.%d.nosync", cloud, (int)getpid());
    int in = open(local, O_RDONLY); if (in < 0) return 0;
    int out = open(part, O_WRONLY | O_CREAT | O_TRUNC, 0644); if (out < 0) { close(in); return 0; }
    int r = copy_fd(in, out);
    if (!r && fsync(out)) r = -1;
    close(in);
    if (close(out)) r = -1;
    if (!r && rename(part, cloud)) r = -1;
    if (r) unlink(part);
    return !r;
}

int front_save_sync_fetch(const char *cloud, const char *local) {
    @autoreleasepool {
        NSFileManager *fm = [NSFileManager new];
        NSURL *src = [NSURL fileURLWithPath:@(cloud)];
        // Not there, not even as the placeholder iCloud lists for a file it has not downloaded (.<name>.icloud): no save in the cloud yet
        NSString *placeholder = [src.URLByDeletingLastPathComponent URLByAppendingPathComponent:[NSString stringWithFormat:@".%@.icloud", src.lastPathComponent]].path;
        struct stat st;
        if (lstat(cloud, &st) != 0) {
            if (errno != ENOENT) return -1;
            if (lstat(placeholder.fileSystemRepresentation, &st) != 0) return errno == ENOENT ? 0 : -1;
            // Listed but not on this device: asked for, and waited for until the file is here or iCloud says the download failed (offline, say), so a fetch with no
            // network ends at once instead of at the caller's time limit.
            NSDate *start = [NSDate date];
            NSError *ask = nil;
            BOOL asked = [fm startDownloadingUbiquitousItemAtURL:src error:&ask];   // refused: no wait here, the coordinated read is left to download it, as before
            if (!asked) fprintf(stderr, "[dm] save sync: iCloud did not take the download request (%s); reading the cloud's save as it is\n", ask.localizedDescription.UTF8String ?: "no reason given");
            NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:MATERIALIZE_S];
            while (asked && lstat(cloud, &st) != 0) {
                if (errno != ENOENT) return -1;
                NSError *failed = nil;
                [src removeAllCachedResourceValues];
                [src getResourceValue:&failed forKey:NSURLUbiquitousItemDownloadingErrorKey error:nil];
                if (failed || [deadline timeIntervalSinceNow] <= 0) {
                    fprintf(stderr, "[dm] save sync: the cloud's save did not download in %.0f s%s%s\n", -[start timeIntervalSinceNow],
                            failed ? ": " : "", failed ? (failed.localizedDescription.UTF8String ?: "no reason given") : "");
                    return -1;
                }
                usleep(150 * 1000);
            }
            if (asked) fprintf(stderr, "[dm] save sync: the cloud's save downloaded in %.1f s\n", -[start timeIntervalSinceNow]);
        }
        __block int r = -1;
        __block int saved_errno = 0;
        NSError *error = nil;
        [[[NSFileCoordinator alloc] initWithFilePresenter:nil] coordinateReadingItemAtURL:src options:0 error:&error byAccessor:^(NSURL *u) {
            r = fetch_copy(u.fileSystemRepresentation, local);
            if (r < 0) saved_errno = errno;
        }];
        if (error) {
            fprintf(stderr, "[dm] [RED] save sync: reading %s from the cloud failed: %s\n", cloud, error.localizedDescription.UTF8String ?: "no reason given");
            errno = EIO;
            return -1;
        }
        if (r < 0 && saved_errno) errno = saved_errno;
        return r;
    }
}

int front_save_sync_store(const char *local, const char *cloud) {
    @autoreleasepool {
        NSURL *dst = [NSURL fileURLWithPath:@(cloud)];
        __block int r = 0;
        __block int saved_errno = 0;
        NSError *error = nil;
        [[[NSFileCoordinator alloc] initWithFilePresenter:nil] coordinateWritingItemAtURL:dst options:NSFileCoordinatorWritingForReplacing error:&error byAccessor:^(NSURL *u) {
            r = store_copy(local, u.fileSystemRepresentation);
            if (!r) saved_errno = errno;
        }];
        if (error) {
            fprintf(stderr, "[dm] [RED] save sync: writing %s to the cloud failed: %s\n", cloud, error.localizedDescription.UTF8String ?: "no reason given");
            errno = EIO;
            return 0;
        }
        if (!r && saved_errno) errno = saved_errno;
        return r;
    }
}

void front_save_backup_exclude(const char *dir) {
#if !TARGET_OS_OSX
    @autoreleasepool {
        NSURL *u = [NSURL fileURLWithPath:@(dir) isDirectory:YES];
        NSError *e = nil;
        if (![u setResourceValue:@YES forKey:NSURLIsExcludedFromBackupKey error:&e])
            fprintf(stderr, "[dm] save backup: %s could not be excluded from device backup: %s\n",
                    dir, e.localizedDescription.UTF8String ?: "no reason given");
    }
#else
    (void)dir;
#endif
}
