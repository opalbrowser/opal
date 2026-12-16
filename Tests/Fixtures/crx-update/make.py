#!/usr/bin/env python3
"""Create synthetic update packages with one ephemeral publisher key."""
import hashlib
import io
import json
from pathlib import Path
import struct
import subprocess
import tempfile
import zipfile


def varint(value):
    out = bytearray()
    while value > 127:
        out.append((value & 127) | 128)
        value >>= 7
    return bytes(out) + bytes([value])


def field(number, value):
    return varint(number << 3 | 2) + varint(len(value)) + value


def make(destination):
    with tempfile.TemporaryDirectory() as temp:
        root = Path(temp)
        key, public, message, signature = [root / name for name in ['key.pem', 'key.der', 'message', 'signature']]
        subprocess.run(['openssl', 'genrsa', '-out', str(key), '2048'], check=True, capture_output=True)
        subprocess.run(['openssl', 'rsa', '-in', str(key), '-pubout', '-outform', 'DER', '-out', str(public)], check=True, capture_output=True)
        identity = hashlib.sha256(public.read_bytes()).digest()[:16]
        signed = field(1, identity)
        for version, permissions, name, scripts in [
            ('1.0', [], 'before', None), ('2.0', [], 'after', None), ('3.0', ['history'], 'more', None),
            ('1.0', [], 'runtime-before', 1), ('2.0', [], 'runtime-after', 257),
        ]:
            archive = io.BytesIO()
            with zipfile.ZipFile(archive, 'w') as package:
                manifest = {'manifest_version': 3, 'name': 'Synthetic update',
                            'version': version, 'permissions': permissions}
                if scripts is not None:
                    manifest['action'] = {}
                    manifest['content_scripts'] = [{'matches': ['https://example.invalid/*'], 'js': ['script.js'] * scripts}]
                    package.writestr(zipfile.ZipInfo('script.js', (2026, 1, 1, 0, 0, 0)), 'void 0;')
                package.writestr(zipfile.ZipInfo('manifest.json', (2026, 1, 1, 0, 0, 0)), json.dumps(manifest))
            message.write_bytes(b'CRX3 SignedData\0' + struct.pack('<I', len(signed)) + signed + archive.getvalue())
            subprocess.run(['openssl', 'dgst', '-sha256', '-sign', str(key), '-out', str(signature), str(message)], check=True)
            header = field(2, field(1, public.read_bytes()) + field(2, signature.read_bytes())) + field(10000, signed)
            (destination / (name + '.crx')).write_bytes(b'Cr24' + struct.pack('<II', 3, len(header)) + header + archive.getvalue())
        print(''.join(chr(97 + int(n, 16)) for n in identity.hex()))


if __name__ == '__main__':
    make(Path(__file__).resolve().parent)
