#include "Bridge.h"
#include <ctype.h>
#include <fcntl.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

typedef struct archive Archive;
typedef struct archive_entry FileEntry;
extern Archive *archive_read_new(void);
extern int archive_read_support_format_zip(Archive *),
    archive_read_open_filename(Archive *, const char *, size_t);
extern int archive_read_next_header(Archive *, FileEntry **),
    archive_read_free(Archive *);
extern const char *archive_entry_pathname(FileEntry *);
extern unsigned int archive_entry_filetype(FileEntry *);
extern const char *archive_entry_symlink(FileEntry *),
    *archive_entry_hardlink(FileEntry *);
extern ssize_t archive_read_data(Archive *, void *, size_t);
int ib_extract(const char *source, const char *folder) {
  Archive *a = archive_read_new();
  if (!a)
    return 1;
  int out = 1, dir = -1, rc, count = 0;
  uint64_t total = 0;
  archive_read_support_format_zip(a);
  if (archive_read_open_filename(a, source, 65536) != 0)
    goto done;
  dir = open(folder, O_RDONLY | O_DIRECTORY);
  if (dir < 0)
    goto done;
  FileEntry *entry;
  while ((rc = archive_read_next_header(a, &entry)) == 0) {
    const char *n = archive_entry_pathname(entry);
    if (!n || ++count > 100000 || archive_entry_filetype(entry) != S_IFREG ||
        archive_entry_symlink(entry) || archive_entry_hardlink(entry))
      goto done;
    if (strcmp(n, "manifest.json") != 0 &&
        (strlen(n) != 64 || strspn(n, "0123456789abcdef") != 64))
      goto done;
    int fd = openat(dir, n, O_CREAT | O_EXCL | O_NOFOLLOW | O_WRONLY, 0600);
    if (fd < 0)
      goto done;
    char buf[65536];
    ssize_t len;
    int bad = 0;
    while ((len = archive_read_data(a, buf, sizeof(buf))) > 0) {
      total += (uint64_t)len;
      if (total > ((uint64_t)8 << 30) || write(fd, buf, len) != len) {
        bad = 1;
        break;
      }
    }
    close(fd);
    if (bad || len < 0)
      goto done;
  }
  if (rc == 1)
    out = 0;
done:
  if (dir >= 0)
    close(dir);
  archive_read_free(a);
  return out;
}
extern void cmark_gfm_core_extensions_ensure_registered(void),
    *cmark_parser_new(int), *cmark_find_syntax_extension(const char *);
extern int cmark_parser_attach_syntax_extension(void *, void *);
extern void cmark_parser_feed(void *, const char *, size_t),
    *cmark_parser_finish(void *), *cmark_parser_get_syntax_extensions(void *);
extern char *cmark_render_html(void *, int, void *);
extern void cmark_node_free(void *), cmark_parser_free(void *);
char *ib_markdown(const char *text) {
  cmark_gfm_core_extensions_ensure_registered();
  void *p = cmark_parser_new(0);
  if (!p)
    return NULL;
  const char *exts[] = {"table", "strikethrough", "tasklist", "autolink"};
  for (int i = 0; i < 4; i++) {
    void *ext = cmark_find_syntax_extension(exts[i]);
    if (ext)
      cmark_parser_attach_syntax_extension(p, ext);
  }
  cmark_parser_feed(p, text, strlen(text));
  void *root = cmark_parser_finish(p);
  char *s = cmark_render_html(root, 0, cmark_parser_get_syntax_extensions(p));
  cmark_node_free(root);
  cmark_parser_free(p);
  return s;
}
