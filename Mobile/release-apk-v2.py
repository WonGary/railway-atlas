"""Split APK v2 signing between the CI artifact and the publisher's local key.

Android minSdk is 26. CI must also run Google's apksigner on the final APK and
compare the public certificate with the previous distributed APK.
"""
import argparse
import base64
import hashlib
import json
from pathlib import Path
import struct
import subprocess

MAGIC = b"APK Sig Block 42"
ALG = 0x0103  # RSA PKCS#1 v1.5 / SHA-256
MAX_CHUNK = 1024 * 1024


def u32(x):
    return struct.pack("<I", x)


def u64(x):
    return struct.pack("<Q", x)


def lp(data):
    return u32(len(data)) + data


def sha(data):
    return hashlib.sha256(data).digest()


def split(data):
    for i in range(len(data)-22, max(-1, len(data)-65558), -1):
        if data[i:i+4] == b"PK\x05\x06" and i+22+int.from_bytes(data[i+20:i+22], "little") == len(data):
            break
    else:
        raise ValueError("ZIP end record missing")
    disk, cd_disk, entries_here, entries, cd_size, cd = struct.unpack_from("<4H2I", data, i+4)
    if disk or cd_disk or entries_here != entries or not entries or cd+cd_size != i or data[cd:cd+4] != b"PK\x01\x02" or data[cd-16:cd] == MAGIC:
        raise ValueError("expect single-disk, unsigned, non-ZIP64 APK")
    return memoryview(data)[:cd], memoryview(data)[cd:i], memoryview(data)[i:]


def content_digest(parts):
    leaves = []
    for part in parts:
        for i in range(0, len(part), MAX_CHUNK):
            chunk = part[i:i+MAX_CHUNK]
            h = hashlib.sha256(b"\xa5" + u32(len(chunk)))
            h.update(chunk)
            leaves.append(h.digest())
    return sha(b"\x5a" + u32(len(leaves)) + b"".join(leaves))


def signing_data(digest, cert):
    if len(digest) != 32 or not cert or len(cert) > 8192:
        raise ValueError("invalid SHA-256 or DER cert")
    return lp(lp(u32(ALG) + lp(digest))) + lp(lp(cert)) + lp(b"")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("operation", choices=["receipt","assemble"])
    parser.add_argument("apk", type=Path)
    parser.add_argument("out", type=Path)
    parser.add_argument("--source", required=True)
    parser.add_argument("--cert-fingerprint", required=True)
    parser.add_argument("--response", type=Path)
    args = parser.parse_args()
    data = args.apk.read_bytes()
    parts = split(data)
    digest = content_digest(parts)
    receipt = {"source":args.source, "unsignedSHA256":sha(data).hex(), "v2ContentSHA256":digest.hex(),
               "previousSigner":args.cert_fingerprint.lower().replace(":",""), "scheme":"v2-rsa-pkcs1-sha256"}
    if args.operation == "receipt":
        args.out.write_text(json.dumps(receipt, sort_keys=True)+"\n")
        return
    response = json.loads(args.response.read_bytes())
    if response["receipt"] != receipt:
        raise ValueError("signing response belongs to another release or file")
    cert, signature = (base64.b64decode(response[k], validate=True) for k in ("cert","signature"))
    if sha(cert).hex() != receipt["previousSigner"]:
        raise ValueError("old release certificate differs")
    public = subprocess.check_output(["openssl","x509","-inform","DER","-pubkey","-noout"],input=cert)
    spki = subprocess.check_output(["openssl","pkey","-pubin","-outform","DER"],input=public)
    signer = lp(signing_data(digest, cert)) + lp(lp(u32(ALG) + lp(signature))) + lp(spki)
    value = lp(lp(signer))
    pair = u64(4+len(value)) + u32(0x7109871a) + value
    size = u64(len(pair)+24)
    block = size + pair + size + MAGIC
    eocd = bytearray(parts[2])
    eocd[16:20] = u32(len(parts[0])+len(block))
    with args.out.open("xb") as out:
        for buf in (parts[0], block, parts[1], eocd):
            out.write(buf)


if __name__ == "__main__":
    main()
