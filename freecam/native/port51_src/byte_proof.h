/* Byte proof for native mod code: the C twin of lua/byte_proof.lua. Header only, C89/C++, no allocation.
 *
 * A row is { rva, bytes, mask, len, field_at, field_end }:
 *   mask       NULL = compare every byte; otherwise mask[i] == 0 ignores byte i (a RIP displacement or a branch
 *              target the builder masked, see prooflib.relocation_mask)
 *   field_at   >= 0: the row's value is the RVA its RIP displacement at that byte points to, the instruction
 *              ending at field_end; < 0: none
 * read(ctx, address, out, n) returns nonzero only when all n bytes were read (cold pages are unreadable).
 *
 * bp_locate: the row in place, or moved by one of the hint deltas, or the unique match within +-near of its
 * old RVA, or (section_hi > section_lo) the unique match in [section_lo, section_hi). Never a guess:
 *   BP_PROVEN    *out_rva = where the row is now
 *   BP_WAITING   a page that could hold it is unreadable, try again later
 *   BP_ABSENT    every page was read, no match
 *   BP_AMBIGUOUS more than one match
 */
#ifndef HD2_BYTE_PROOF_H
#define HD2_BYTE_PROOF_H
#include <stddef.h>
#include <stdint.h>
#include <string.h>

#define BP_PROVEN 0
#define BP_WAITING 1
#define BP_ABSENT 2
#define BP_AMBIGUOUS 3
#define BP_MAX_ROW 64

typedef int (*bp_read_fn)(void *ctx, uintptr_t address, void *out, size_t n);

typedef struct bp_row {
    uint32_t rva;
    const unsigned char *bytes;
    const unsigned char *mask;
    unsigned len;
    int field_at;
    int field_end;
} bp_row;

static int bp_match(const unsigned char *got, const bp_row *row)
{
    unsigned i;
    for (i = 0; i < row->len; i++)
        if ((!row->mask || row->mask[i]) && got[i] != row->bytes[i]) return 0;
    return 1;
}

static int bp_at(bp_read_fn read, void *ctx, uintptr_t base, const bp_row *row, uint32_t rva, int *unread)
{
    unsigned char got[BP_MAX_ROW];
    if (row->len == 0 || row->len > BP_MAX_ROW) return 0;
    if (!read(ctx, base + rva, got, row->len)) { if (unread) *unread = 1; return 0; }
    return bp_match(got, row);
}

/* Scan [lo, hi) page by page (pages overlap by len-1). Returns hits found (0, 1, or 2 = more than one). */
static int bp_scan(bp_read_fn read, void *ctx, uintptr_t base, const bp_row *row, uint32_t lo, uint32_t hi,
                   uint32_t *hit, int *unread)
{
    unsigned char buf[0x1000 + BP_MAX_ROW];
    uint32_t start;
    int hits = 0;
    if (row->len == 0 || row->len > BP_MAX_ROW || hi <= lo) return 0;
    for (start = lo & ~0xFFFu; start < hi; start += 0x1000) {
        uint32_t want = 0x1000 + row->len - 1, i;
        if (start + want > hi) want = hi - start;
        if (want < row->len) break;
        if (!read(ctx, base + start, buf, want)) { *unread = 1; continue; }
        for (i = 0; i + row->len <= want; i++) {
            uint32_t rva = start + i;
            if (rva < lo || rva + row->len > hi) continue;
            if (buf[i] != row->bytes[0] && (!row->mask || row->mask[0])) continue;
            if (bp_match(buf + i, row)) {
                if (hits && *hit == rva) continue;
                if (++hits > 1) return 2;
                *hit = rva;
            }
        }
    }
    return hits;
}

static int bp_locate(bp_read_fn read, void *ctx, uintptr_t base, const bp_row *row, const int32_t *hints,
                     int hint_count, uint32_t near_window, uint32_t section_lo, uint32_t section_hi, uint32_t *out_rva)
{
    int unread = 0, n, i;
    uint32_t hit = 0, lo, hi;
    if (bp_at(read, ctx, base, row, row->rva, &unread)) { *out_rva = row->rva; return BP_PROVEN; }
    for (i = 0; i < hint_count; i++) {
        uint32_t rva = row->rva + (uint32_t)hints[i];
        if (hints[i] && bp_at(read, ctx, base, row, rva, NULL)) { *out_rva = rva; return BP_PROVEN; }
    }
    lo = row->rva > near_window ? row->rva - near_window : 0;
    hi = row->rva + near_window + row->len;
    {
        /* Exact bytes first: code moved as a block keeps its relative branches, which tells look-alike
           functions apart; the masked row only when no exact copy is there. */
        bp_row exact = *row;
        const bp_row *passes[2];
        int count = 0, pass;
        exact.mask = NULL;
        if (row->mask) passes[count++] = &exact;
        passes[count++] = row;
        for (pass = 0; pass < count; pass++) {
            unread = 0;
            n = bp_scan(read, ctx, base, passes[pass], lo, hi, &hit, &unread);
            if (n > 1) return BP_AMBIGUOUS;
            if (unread) return BP_WAITING;
            if (n == 1) { *out_rva = hit; return BP_PROVEN; }
        }
        if (section_hi <= section_lo) return BP_ABSENT;
        for (pass = 0; pass < count; pass++) {
            unread = 0;
            n = bp_scan(read, ctx, base, passes[pass], section_lo, section_hi, &hit, &unread);
            if (n > 1) return BP_AMBIGUOUS;
            if (unread) return BP_WAITING;
            if (n == 1) { *out_rva = hit; return BP_PROVEN; }
        }
    }
    return BP_ABSENT;
}

/* The RVA a located row's RIP field points to; got = the row's bytes at rva. */
static uint32_t bp_target(const bp_row *row, uint32_t rva, const unsigned char *got)
{
    int32_t disp;
    memcpy(&disp, got + row->field_at, 4);
    return (uint32_t)((int64_t)rva + row->field_end + disp);
}

#endif
