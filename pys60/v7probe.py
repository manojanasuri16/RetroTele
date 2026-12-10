# Day-1 probe for Telegram call library "7.0.0" (docs/CALL-V7-SPEC.md sec. 2.1, P1).
# Decrypts the peer's signalling packet so the log shows its plain JSON:
#   wire = msgKey[16] | AES-256-CTR(seq u32 BE | JSON), same KDF as 2.7.7 with x = 128 + 0/8.
# No media: the call is expected to drop after ~20 s.

import struct
import tgcrypto

ZERO_IV = "\0" * 32


def _block(key, b):
    # one-block IGE with an all-zero IV is plain AES-256 ECB
    return tgcrypto.ige_encrypt(b, key, ZERO_IV)


def _ctr(key, iv, data):
    out = []
    ctr = map(ord, iv)
    i = 0
    while i < len(data):
        ks = _block(key, "".join(map(chr, ctr)))
        chunk = data[i:i + 16]
        out.append("".join([chr(ord(chunk[j]) ^ ord(ks[j])) for j in range(len(chunk))]))
        k = 15
        while k >= 0:
            ctr[k] = (ctr[k] + 1) & 255
            if ctr[k]:
                break
            k = k - 1
        i = i + 16
    return "".join(out)


def _kdf(K, x, mk):
    a = tgcrypto.sha256(mk + K[x:x + 36])
    b = tgcrypto.sha256(K[40 + x:76 + x] + mk)
    key = a[0:8] + b[8:24] + a[24:32]
    iv = b[0:4] + a[8:16] + b[24:28]
    return key, iv


def open_signal(K, data):
    """Returns (x, seq, payload) or None if neither x verifies."""
    if len(data) < 21:
        return None
    mk = data[:16]
    ct = data[16:]
    for x in (128, 136):
        key, iv = _kdf(K, x, mk)
        pt = _ctr(key, iv, ct)
        if tgcrypto.sha256(K[88 + x:120 + x] + pt)[8:24] == mk:
            return x, struct.unpack(">I", pt[:4])[0], pt[4:]
    return None


def describe(K, data):
    r = open_signal(K, data)
    if r is None:
        return "v7 signal %d bytes: no key/x verifies" % len(data)
    x, seq, body = r
    if body[:2] == "\x1f\x8b":
        return "v7 signal x=%d seq=%d GZIP %d bytes (V3 framing? re-plan)" % (x, seq, len(body))
    return "v7 signal x=%d seq=%d json %s" % (x, seq, body)
