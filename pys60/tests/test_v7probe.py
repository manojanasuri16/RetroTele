# v7probe.open_signal against an independent seal (openssl AES-256-CTR).
import os, sys, struct, subprocess, binascii, hashlib
sys.path.insert(0, os.path.join(os.path.dirname(__file__), ".."))
import v7probe

def seal(K, x, pt):
    mk = hashlib.sha256(K[88 + x:120 + x] + pt).digest()[8:24]
    a = hashlib.sha256(mk + K[x:x + 36]).digest()
    b = hashlib.sha256(K[40 + x:76 + x] + mk).digest()
    key = a[0:8] + b[8:24] + a[24:32]
    iv = b[0:4] + a[8:16] + b[24:28]
    p = subprocess.Popen(["openssl", "enc", "-aes-256-ctr", "-nosalt", "-K", binascii.hexlify(key),
                          "-iv", binascii.hexlify(iv)], stdin=subprocess.PIPE, stdout=subprocess.PIPE)
    ct = p.communicate(pt)[0]
    return mk + ct

K = os.urandom(256)
js = '{"@type":"InitialSetup","ufrag":"abcd","pwd":"' + "p" * 40 + '"}'
for x in (128, 136):
    r = v7probe.open_signal(K, seal(K, x, struct.pack(">I", 7) + js))
    assert r == (x, 7, js), r
assert v7probe.open_signal(K, "\0" * 40) is None
print("v7probe OK")
