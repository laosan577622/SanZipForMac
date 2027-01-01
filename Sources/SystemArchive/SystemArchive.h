#pragma once
// The macOS SDK ships libarchive.tbd without a public module map.
#include <stdint.h>
#include <sys/types.h>
struct archive;
struct archive_entry;
struct archive *archive_read_new(void);
int archive_read_support_filter_lzip(struct archive *);
int archive_read_support_format_raw(struct archive *);
int archive_read_open_filenames(struct archive *, const char **, size_t);
int archive_read_next_header(struct archive *, struct archive_entry **);
int archive_filter_code(struct archive *, int);
int64_t archive_filter_bytes(struct archive *, int);
ssize_t archive_read_data(struct archive *, void *, size_t);
int archive_read_free(struct archive *);
#define ARCHIVE_FILTER_LZIP 9
