/* $Id: romify.c,v 1.5 1994/02/09 01:22:45 limes Exp $ */
/* Linux host port: serialize the target PodROM layout, not a native struct. */
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

/* podrom.h supplies the checksum constant. AIF types are not host layouts. */
#define AIF_H
#define __swi(foo)
typedef uint32_t uint32;
struct AIFHeader { uint32_t words[32]; };
#include "../../include/input/podrom.h"

enum { POD_HEADER_BYTES = 32, AIF_HEADER_BYTES = 128, MAX_IMAGE_BYTES = 65536 };

static uint32_t Checksum(const uint8_t *what, size_t howMany)
{
  uint32_t ck = 0;
  while (howMany-- != 0)
    ck += *what++;
  return ck ^ PODROM_CHECKSUM_MAGIC_BITS;
}

static void WriteBE32(uint8_t *where, uint32_t value)
{
  where[0] = (uint8_t)(value >> 24);
  where[1] = (uint8_t)(value >> 16);
  where[2] = (uint8_t)(value >> 8);
  where[3] = (uint8_t)value;
}

int main(int argc, char **argv)
{
  uint8_t *buffer;
  size_t got;
  size_t total;
  int extra;
  (void)argv;
  if (argc != 1) {
    fprintf(stderr, "usage: romify < signed.aif > driver.rom\n");
    return 1;
  }
  buffer = calloc(1, POD_HEADER_BYTES + MAX_IMAGE_BYTES);
  if (buffer == NULL) {
    fprintf(stderr, "romify: cannot allocate image buffer\n");
    return 1;
  }
  got = fread(buffer + POD_HEADER_BYTES, 1, MAX_IMAGE_BYTES, stdin);
  extra = fgetc(stdin);
  if (ferror(stdin) || extra != EOF || got < AIF_HEADER_BYTES) {
    fprintf(stderr, "romify: input must be a complete AIF of 128..65536 bytes\n");
    free(buffer);
    return 1;
  }
  total = POD_HEADER_BYTES + got;
  WriteBE32(buffer + 4, (uint32_t)total);
  WriteBE32(buffer + 16, Checksum(buffer + POD_HEADER_BYTES, got));
  /* Historical coverage includes the following 128-byte AIF header. */
  WriteBE32(buffer, Checksum(buffer + 4, POD_HEADER_BYTES + AIF_HEADER_BYTES - 4));
  if (fwrite(buffer, 1, total, stdout) != total || fflush(stdout) != 0) {
    fprintf(stderr, "romify: output write failed\n");
    free(buffer);
    return 1;
  }
  free(buffer);
  return 0;
}
