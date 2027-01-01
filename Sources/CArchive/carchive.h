// The part of libarchive's stable C API this app uses. macOS ships the library, the SDK leaves out the header.
#ifndef EASYANONYMIZER_CARCHIVE_H
#define EASYANONYMIZER_CARCHIVE_H
#include <stddef.h>
#include <stdint.h>
#include <sys/types.h>

struct archive;
struct archive_entry;

#define EA_ARCHIVE_EOF 1
#define EA_ARCHIVE_OK 0
#define EA_ARCHIVE_WARN (-20)

struct archive *archive_read_new(void);
int archive_read_support_filter_all(struct archive *);
int archive_read_support_format_all(struct archive *);
int archive_read_support_format_raw(struct archive *);
int archive_read_open_memory(struct archive *, const void *buff, size_t size);
int archive_read_next_header(struct archive *, struct archive_entry **);
ssize_t archive_read_data(struct archive *, void *buff, size_t size);
int archive_read_free(struct archive *);
const char *archive_error_string(struct archive *);
int archive_format(struct archive *);
const char *archive_format_name(struct archive *);
int archive_read_has_encrypted_entries(struct archive *);

const char *archive_entry_pathname(struct archive_entry *);
const char *archive_entry_pathname_utf8(struct archive_entry *);
unsigned short archive_entry_filetype(struct archive_entry *);
unsigned short archive_entry_perm(struct archive_entry *);
int64_t archive_entry_size(struct archive_entry *);
int archive_entry_is_encrypted(struct archive_entry *);
struct archive_entry *archive_entry_new(void);
void archive_entry_free(struct archive_entry *);
void archive_entry_set_pathname_utf8(struct archive_entry *, const char *);
void archive_entry_set_size(struct archive_entry *, int64_t);
void archive_entry_set_filetype(struct archive_entry *, unsigned int);
void archive_entry_set_perm(struct archive_entry *, unsigned short);
void archive_entry_set_mtime(struct archive_entry *, time_t, long);

struct archive *archive_write_new(void);
int archive_write_add_filter_by_name(struct archive *, const char *name);
int archive_write_set_format_by_name(struct archive *, const char *name);
int archive_write_open_memory(struct archive *, void *buffer, size_t buffSize, size_t *used);
int archive_write_header(struct archive *, struct archive_entry *);
ssize_t archive_write_data(struct archive *, const void *, size_t);
int archive_write_close(struct archive *);
int archive_write_free(struct archive *);

// Swift can't call functions with "...": this lets a copy of a database have its CREATE statements changed.
#include <sqlite3.h>
static inline int unlock_schema(sqlite3 *db) { return sqlite3_db_config(db, SQLITE_DBCONFIG_DEFENSIVE, 0, (int *)0); }
// zlib as tight as it gets: a changed part has to fit where the old one was. Apple's Compression framework has only one level. 0: no room.
#include <zlib.h>
static inline size_t pack_tightly(const unsigned char *in, size_t size, unsigned char *out, size_t room, int window) {
    z_stream z = {0}; if (deflateInit2(&z, 9, Z_DEFLATED, window, 9, Z_DEFAULT_STRATEGY) != Z_OK) return 0;
    z.next_in = (unsigned char *)in; z.avail_in = (unsigned int)size; z.next_out = out; z.avail_out = (unsigned int)room;
    int done = deflate(&z, Z_FINISH); size_t n = z.total_out; deflateEnd(&z); return done == Z_STREAM_END ? n : 0;
}
#endif
