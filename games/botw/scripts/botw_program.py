"""Select a combined card's update by verified ExeFS hashes, never its order or size."""
import hashlib
import io
import struct

from cryptography.hazmat.primitives.ciphers import modes
from extract_exefs import decrypt, nca_ctr_key, partition_entries, read_at, record_offset, require

TITLE = '01007EF00011E000'


def verified_exefs(f, record, hdr, keys, tickets):
    ctr_key = nca_ctr_key(hdr, keys, tickets)
    for i in range(4):
        start, end = struct.unpack_from('<II', hdr, 0x240 + 16 * i)
        if not start:
            continue
        fs = hdr[0x400 + 512 * i:0x600 + 512 * i]
        require(hashlib.sha256(fs).digest() == hdr[0x280 + 32 * i:0x2A0 + 32 * i], 'FS header hash mismatch')
        if fs[2:4] != b'\x01\x02':
            continue
        require(fs[4] == 3, 'Only AES-CTR ExeFS is supported')
        blocksize, levels = struct.unpack_from('<II', fs, 0x28)
        hashoff, hashsize, pfsoff, pfssize = struct.unpack_from('<QQQQ', fs, 0x30)
        secstart, secsize = start * 512, (end - start) * 512
        require(levels == 2 and blocksize > 0 and pfssize <= 512 * 1024 * 1024, 'Unsupported ExeFS hash layout')

        def section_read(relative, size):
            require(relative >= 0 and relative + size <= secsize, 'Section read out of bounds')
            absolute = secstart + relative
            aligned = absolute & ~15
            iv = fs[0x140:0x148][::-1] + (aligned // 16).to_bytes(8, 'big')
            data = read_at(f, record_offset(record) + aligned, size + absolute - aligned)
            return decrypt(ctr_key, modes.CTR(iv), data)[absolute - aligned:]

        hashes = section_read(hashoff, hashsize)
        require(hashlib.sha256(hashes).digest() == fs[8:40], 'ExeFS hash-table mismatch')
        pfs = section_read(pfsoff, pfssize)
        for index, pos in enumerate(range(0, pfssize, blocksize)):
            require(hashlib.sha256(pfs[pos:pos + blocksize]).digest() == hashes[index * 32:(index + 1) * 32],
                    f'ExeFS block hash mismatch: {index}')
        files = [(name, pfs[off:off + size]) for name, off, size in partition_entries(io.BytesIO(pfs), 0, len(pfs))]
        require(any(name == 'main.npdm' for name, _ in files), 'PFS0 is not ExeFS')
        return i, files
    raise ValueError('No ExeFS section found')


def update_program(records, f=None, keys=None, tickets=None, expected=None):
    found = [(r, h) for r, h in records if r['content_type'] == 0 and r['title_id'] == TITLE
             and any(h[0x400 + i * 512 + 4] == 4 for i in range(4))]
    if len(found) == 1:
        return found[0]
    require(found, f'Expected one update Program NCA of {TITLE} (the one with a BKTR section)')
    candidates = expected if isinstance(expected, list) else [expected]
    require(candidates and all(e and e.get('exefs_sha256') for e in candidates) and f is not None,
            'Multiple update Program NCAs; --expected must select the supported version by ExeFS hashes')
    matches = []
    for record, hdr in found:
        _, files = verified_exefs(f, record, hdr, keys, tickets or {})
        hashes = {name: hashlib.sha256(data).hexdigest() for name, data in files}
        if any(all(hashes.get(name) == digest for name, digest in e['exefs_sha256'].items()) for e in candidates):
            matches.append((record, hdr))
    require(len(matches) == 1, f'Expected exactly one update matching the expected ExeFS hashes; found {len(matches)}')
    return matches[0]
