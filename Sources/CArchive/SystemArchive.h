#ifndef INSTALLER_SHELF_SYSTEM_ARCHIVE_H
#define INSTALLER_SHELF_SYSTEM_ARCHIVE_H

#include <stdint.h>
#include <sys/types.h>
#include <zlib.h>

/* The macOS SDK exports libarchive but omits its C headers.
 * These declarations cover the public reader API used by InstallerShelf. */
struct archive;
struct archive_entry;

#define ARCHIVE_EOF 1
#define ARCHIVE_OK 0
#define ARCHIVE_WARN (-20)
#define ARCHIVE_FATAL (-30)

typedef int ShelfArchiveLifecycle(struct archive *, void *);
typedef ssize_t ShelfArchiveRead(struct archive *, void *, const void **);
typedef int64_t ShelfArchiveSkip(struct archive *, void *, int64_t);
typedef int64_t ShelfArchiveSeek(struct archive *, void *, int64_t, int);

struct archive *archive_read_new(void);
int archive_read_support_filter_none(struct archive *);
int archive_read_support_format_rar(struct archive *);
int archive_read_support_format_rar5(struct archive *);
int archive_read_support_format_7zip(struct archive *);
int archive_read_support_format_xar(struct archive *);
int archive_read_support_format_zip_seekable(struct archive *);
int archive_read_set_seek_callback(struct archive *, ShelfArchiveSeek *);
int archive_read_open2(struct archive *, void *, ShelfArchiveLifecycle *,
                       ShelfArchiveRead *, ShelfArchiveSkip *, ShelfArchiveLifecycle *);
int archive_read_next_header(struct archive *, struct archive_entry **);
ssize_t archive_read_data(struct archive *, void *, size_t);
int archive_read_free(struct archive *);

int archive_entry_is_encrypted(struct archive_entry *);
mode_t archive_entry_filetype(struct archive_entry *);
int64_t archive_entry_size(struct archive_entry *);
const char *archive_entry_hardlink(struct archive_entry *);
const char *archive_entry_pathname(struct archive_entry *);
const char *archive_entry_pathname_utf8(struct archive_entry *);

#endif
