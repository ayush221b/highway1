"""Keep the LM01 collision outlines available before street tiles load."""
import json
from pathlib import Path
import struct


def street_index(directory):
    index = bytearray()
    for name in json.loads((directory/'sites.json').read_text()):
        data = (directory/f'{name}0.bin').read_bytes()
        end = 36
        for _ in range(struct.unpack_from('<I', data, 28)[0]):
            end += 9 + data[end]*8
        key = name.encode('ascii')
        index.extend(struct.pack('<BI', len(key), end))
        index.extend(key)
        index.extend(data[:end])
    return index


def write_index(directory):
    (directory/'streets.idx').write_bytes(street_index(directory))


if __name__ == '__main__':
    write_index(Path('assets/world/landmarks'))
