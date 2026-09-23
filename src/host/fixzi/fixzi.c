/*
 * fixzi: stamp aif_ZeroInitSize on an AIF image.
 *
 * armlink emits an honest zero-init size (0 for images with no zero-init
 * data), but boot fails with the honest value -- misc_code dies with
 * "Illegal Instruction task=0 addr=fffffffc" at ZI=0 and boots from 0x40
 * up -- while modbin stamps a synthetic value (the 2026 build: file tail
 * past RW end + a fixed 0x52c slack; the 1995 tool: tail + its own
 * slack).  The synthetic value is the only reason the build pipeline ran
 * --compress/--decompress; the compressor itself is irrelevant and
 * untrustworthy (it can emit an in-image decompressor whose parameters
 * do not fit its own payload).
 *
 * fixzi computes the field from the image itself instead of going
 * through the compressor:
 *
 *     aif_ZeroInitSize = max(linked ZI, file tail past RW end, 0x40)
 *
 * Tail coverage keeps the self-relocation table DRAM-resident under the
 * live-size arithmetic the loaders use; 0x40 is the observed boot floor.
 * fixzi runs BEFORE the modbin header/sign step so signatures cover the
 * stamped value.
 *
 * Usage: fixzi <input.aif> <output.aif>
 * The output differs from the input in the ZeroInitSize word only.
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdint.h>

#define AIF_ZI_WORD   0x20	/* ZeroInitSize word offset in the header */
#define AIF_RO_END    0x14	/* ImageROsize word: end of RO (incl. header) */
#define AIF_RW_SIZE   0x18	/* ImageRWsize word */
#define ZI_FLOOR      0x40

static uint32_t
be32(const unsigned char *p)
{
	return ((uint32_t)p[0] << 24) | ((uint32_t)p[1] << 16) |
	       ((uint32_t)p[2] << 8) | (uint32_t)p[3];
}

int
main(int argc, char **argv)
{
	FILE *f;
	unsigned char *buf;
	long len;
	uint32_t ro_end, rw, zi, tail, newzi;

	if (argc != 3) {
		fprintf(stderr, "usage: %s <input.aif> <output.aif>\n",
		    argv[0]);
		return 2;
	}

	f = fopen(argv[1], "rb");
	if (f == NULL) {
		perror(argv[1]);
		return 1;
	}
	if (fseek(f, 0, SEEK_END) != 0 || (len = ftell(f)) < 0 ||
	    fseek(f, 0, SEEK_SET) != 0) {
		perror("size");
		fclose(f);
		return 1;
	}
	if ((size_t)len < AIF_ZI_WORD + 4) {
		fprintf(stderr, "%s: too small for an AIF header\n", argv[1]);
		fclose(f);
		return 1;
	}
	buf = malloc((size_t)len);
	if (buf == NULL || fread(buf, 1, (size_t)len, f) != (size_t)len) {
		fprintf(stderr, "%s: read failed\n", argv[1]);
		free(buf);
		fclose(f);
		return 1;
	}
	fclose(f);

	ro_end = be32(buf + AIF_RO_END) & 0xffffff;	/* RO end (incl hdr) */
	rw = be32(buf + AIF_RW_SIZE);
	zi = be32(buf + AIF_ZI_WORD);
	if (ro_end < 0x100 || rw > (uint32_t)len || ro_end > (uint32_t)len) {
		fprintf(stderr, "%s: implausible section extents "
		    "(ro_end=%#x rw=%#x len=%#lx)\n",
		    argv[1], ro_end, rw, len);
		free(buf);
		return 1;
	}

	tail = (uint32_t)len - (ro_end + rw);
	newzi = zi;
	if (tail > newzi)
		newzi = tail;
	if (newzi < ZI_FLOOR)
		newzi = ZI_FLOOR;

	if (newzi != zi) {
		buf[AIF_ZI_WORD + 0] = (unsigned char)(newzi >> 24);
		buf[AIF_ZI_WORD + 1] = (unsigned char)(newzi >> 16);
		buf[AIF_ZI_WORD + 2] = (unsigned char)(newzi >> 8);
		buf[AIF_ZI_WORD + 3] = (unsigned char)newzi;
	}

	f = fopen(argv[2], "wb");
	if (f == NULL) {
		perror(argv[2]);
		free(buf);
		return 1;
	}
	if (fwrite(buf, 1, (size_t)len, f) != (size_t)len) {
		fprintf(stderr, "%s: write failed\n", argv[2]);
		fclose(f);
		free(buf);
		return 1;
	}
	if (fclose(f) != 0) {
		perror(argv[2]);
		free(buf);
		return 1;
	}
	free(buf);
	return 0;
}