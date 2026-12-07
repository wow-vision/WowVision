"""Compresses texts for tools/bumps/pack.lua: zlib (level 9), then Base64, which the game unpacks with its own
C_EncodingUtil (DecodeBase64, DecompressString with the Zlib method). LuaJIT has no zlib, so the pack hands its
texts over in a file and reads the results back.

  py tools/bumps/deflate.py <in file> <out file>

The in file holds the texts one after the other, each as "<byte count>\n<bytes>"; the out file the Base64 results,
one to a line, in the same order.
"""
import base64
import sys
import zlib


def main(src, dst):
    with open(src, "rb") as f:
        data = f.read()
    out = []
    pos = 0
    while pos < len(data):
        nl = data.index(b"\n", pos)
        n = int(data[pos:nl])
        text = data[nl + 1:nl + 1 + n]
        pos = nl + 1 + n
        packed = zlib.compress(text, 9)
        assert zlib.decompress(packed) == text
        out.append(base64.b64encode(packed))
    with open(dst, "wb") as f:
        f.write(b"\n".join(out) + b"\n")


if __name__ == "__main__":
    main(sys.argv[1], sys.argv[2])
