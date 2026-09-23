/*
 * makeboot: compose a one- or three-member 3DO boot container.
 *
 * os_code and misc_code are assembled by the build itself rather than by
 * the disc tools: misc_code is one member (misc at 0x14000); os_code is
 * three (sherry at 0x18000, operator at 0x28000, fs at 0x38000).  The
 * emitted format is the observed makeboot layout:
 *
 *     BE32 0x00040000
 *     BE32 byte offset of the final signature
 *     per member: BE32 load address, BE32 payload size, raw bytes
 *     zero terminator records (one for one member, two for three)
 *     a final 64-byte signature blob (zeros; sign-file replaces it)
 *
 * Usage: makeboot -o <output> --segment <address>=<file> [--segment ...]
 *
 * One or three segments are accepted, in member order.  Addresses are
 * base 0 (decimal, 0x hexadecimal, leading-zero octal).  The output must
 * not alias an input; composition does not sign, encrypt, or modify the
 * member payloads.
 */
#define _POSIX_C_SOURCE 200809L

#include <errno.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>

#define HEADER_WORD0	0x00040000U
#define SIGNATURE_SIZE	64

struct segment
{
	const char *path;
	uint32_t address;
	uint32_t size;
};

static void
usage(const char *name)
{
	fprintf(stderr, "usage: %s -o <output> --segment <address>=<file> "
	    "[--segment <address>=<file> ...]\n", name);
}

static int
put_be32(FILE *out, uint32_t value)
{
	unsigned char bytes[4];

	bytes[0] = (unsigned char)(value >> 24);
	bytes[1] = (unsigned char)(value >> 16);
	bytes[2] = (unsigned char)(value >> 8);
	bytes[3] = (unsigned char)value;
	if (fwrite(bytes, 1, sizeof(bytes), out) != sizeof(bytes)) {
		fprintf(stderr, "makeboot: write failed: %s\n", strerror(errno));
		return -1;
	}
	return 0;
}

static int
copy_segment(FILE *out, const struct segment *segment)
{
	unsigned char buffer[16384];
	uint32_t remaining = segment->size;
	FILE *in;

	in = fopen(segment->path, "rb");
	if (in == NULL) {
		fprintf(stderr, "makeboot: %s: %s\n", segment->path, strerror(errno));
		return -1;
	}
	while (remaining > 0) {
		size_t chunk = (remaining < sizeof(buffer)) ? remaining : sizeof(buffer);
		size_t got = fread(buffer, 1, chunk, in);

		if (got != chunk) {
			fprintf(stderr, "makeboot: %s: short read\n", segment->path);
			fclose(in);
			return -1;
		}
		if (fwrite(buffer, 1, got, out) != got) {
			fprintf(stderr, "makeboot: write failed: %s\n", strerror(errno));
			fclose(in);
			return -1;
		}
		remaining -= (uint32_t)got;
	}
	if (fgetc(in) != EOF || ferror(in)) {
		fprintf(stderr, "makeboot: %s: segment grew while reading\n", segment->path);
		fclose(in);
		return -1;
	}
	if (fclose(in) != 0) {
		fprintf(stderr, "makeboot: %s: %s\n", segment->path, strerror(errno));
		return -1;
	}
	return 0;
}

static int
check_output(const char *path, const struct segment *segments, int count)
{
	struct stat out_st, in_st;
	int i;

	if (lstat(path, &out_st) != 0) {
		if (errno == ENOENT)
			return 0;
		fprintf(stderr, "makeboot: %s: %s\n", path, strerror(errno));
		return -1;
	}
	if (S_ISLNK(out_st.st_mode)) {
		fprintf(stderr, "makeboot: %s: output must not be a symlink\n", path);
		return -1;
	}
	if (!S_ISREG(out_st.st_mode)) {
		fprintf(stderr, "makeboot: %s: output is not a regular file\n", path);
		return -1;
	}
	for (i = 0; i < count; i++) {
		if (stat(segments[i].path, &in_st) != 0) {
			fprintf(stderr, "makeboot: %s: %s\n", segments[i].path,
			    strerror(errno));
			return -1;
		}
		if (out_st.st_dev == in_st.st_dev && out_st.st_ino == in_st.st_ino) {
			fprintf(stderr, "makeboot: %s: output aliases segment %s\n",
			    path, segments[i].path);
			return -1;
		}
	}
	return 0;
}

int
main(int argc, char **argv)
{
	struct segment segments[3];
	const char *output = NULL;
	uint64_t signature_offset;
	FILE *out;
	int terminators;
	int count = 0;
	int i;

	for (i = 1; i < argc; i++) {
		const char *arg = argv[i];

		if (strcmp(arg, "-o") == 0) {
			if (++i == argc) {
				usage(argv[0]);
				return 2;
			}
			output = argv[i];
		} else if (strcmp(arg, "--segment") == 0) {
			const char *eq;
			char *end;
			unsigned long long address;
			struct stat st;

			if (++i == argc) {
				usage(argv[0]);
				return 2;
			}
			if (count == 3) {
				fprintf(stderr, "makeboot: too many segments\n");
				return 2;
			}
			eq = strchr(argv[i], '=');
			if (eq == NULL || eq == argv[i] || eq[1] == '\0') {
				fprintf(stderr,
				    "makeboot: expected --segment <address>=<file>: %s\n",
				    argv[i]);
				return 1;
			}
			errno = 0;
			address = strtoull(argv[i], &end, 0);
			if (errno != 0 || end != eq || argv[i][0] < '0' ||
			    argv[i][0] > '9' || address > 0xffffffffULL) {
				fprintf(stderr, "makeboot: invalid segment address: %.*s\n",
				    (int)(eq - argv[i]), argv[i]);
				return 1;
			}
			segments[count].path = eq + 1;
			segments[count].address = (uint32_t)address;
			if (stat(segments[count].path, &st) != 0) {
				fprintf(stderr, "makeboot: %s: %s\n",
				    segments[count].path, strerror(errno));
				return 1;
			}
			if (!S_ISREG(st.st_mode)) {
				fprintf(stderr, "makeboot: %s: not a regular file\n",
				    segments[count].path);
				return 1;
			}
			if (st.st_size <= 0 || (uint64_t)st.st_size > 0xffffffffULL) {
				fprintf(stderr,
				    "makeboot: %s: empty or exceeds 32-bit size\n",
				    segments[count].path);
				return 1;
			}
			segments[count].size = (uint32_t)st.st_size;
			if (segments[count].size >
			    0xffffffffU - segments[count].address) {
				fprintf(stderr,
				    "makeboot: %s: address plus size overflows 32 bits\n",
				    segments[count].path);
				return 1;
			}
			count++;
		} else {
			usage(argv[0]);
			return 2;
		}
	}

	if (output == NULL || (count != 1 && count != 3)) {
		usage(argv[0]);
		return 2;
	}

	terminators = (count == 1) ? 1 : 2;
	signature_offset = 8 + (uint64_t)terminators * 8;
	for (i = 0; i < count; i++)
		signature_offset += 8 + (uint64_t)segments[i].size;
	if (signature_offset > 0xffffffffULL) {
		fprintf(stderr, "makeboot: signature offset exceeds 32 bits\n");
		return 1;
	}

	if (check_output(output, segments, count) != 0)
		return 1;

	out = fopen(output, "wb");
	if (out == NULL) {
		fprintf(stderr, "makeboot: %s: %s\n", output, strerror(errno));
		return 1;
	}
	if (put_be32(out, HEADER_WORD0) != 0 ||
	    put_be32(out, (uint32_t)signature_offset) != 0)
		goto fail;
	for (i = 0; i < count; i++) {
		if (put_be32(out, segments[i].address) != 0 ||
		    put_be32(out, segments[i].size) != 0)
			goto fail;
		if (copy_segment(out, &segments[i]) != 0)
			goto fail;
	}
	for (i = 0; i < terminators; i++) {
		if (put_be32(out, 0) != 0 || put_be32(out, 0) != 0)
			goto fail;
	}
	{
		static const unsigned char zeros[SIGNATURE_SIZE];

		if (fwrite(zeros, 1, SIGNATURE_SIZE, out) != SIGNATURE_SIZE) {
			fprintf(stderr, "makeboot: write failed: %s\n",
			    strerror(errno));
			goto fail;
		}
	}
	if (fflush(out) != 0) {
		fprintf(stderr, "makeboot: %s: %s\n", output, strerror(errno));
		goto fail;
	}
	if (fseek(out, 0, SEEK_END) != 0 ||
	    ftell(out) != (long)(signature_offset + SIGNATURE_SIZE)) {
		fprintf(stderr, "makeboot: %s: output size mismatch\n", output);
		goto fail;
	}
	if (fclose(out) != 0) {
		fprintf(stderr, "makeboot: %s: %s\n", output, strerror(errno));
		return 1;
	}
	return 0;

fail:
	fclose(out);
	return 1;
}
