"""Read with an independent operator role. No database or production writes."""
import hashlib
import json
import os
from pathlib import Path
import re
import sys


def restore(read, dest, prefix, tag, sha):
    if not re.fullmatch(r'production_V[0-9]+(?:\.[0-9]+){1,2}',tag) or not re.fullmatch('[a-f0-9]{40}',sha):
        raise ValueError('invalid release')
    if not re.fullmatch(re.escape(f'release-snapshots/{tag}/{sha}/')+'[0-9a-f]{16}/',prefix):
        raise ValueError('wrong prefix')
    meta = json.loads(read(prefix+'READY.json'))
    if meta['tag']!=tag or meta['commit']!=sha:
        raise ValueError('release mismatch')
    dest.mkdir(mode=0o700,exist_ok=False)
    for name in ['config.tgz','rails.tar.gz']:
        data = read(prefix+name)
        if hashlib.sha256(data).hexdigest()!=meta[name]:
            raise ValueError('digest mismatch')
        (dest/name).write_bytes(data)
    (dest/'VERIFIED.json').write_text(json.dumps(meta,indent=2))
    print('Verified',tag,sha,meta['image'])


if __name__=='__main__':
    import boto3
    from cryptography.hazmat.primitives.ciphers.aead import AESGCM
    os.umask(0o077)
    bucket,prefix,tag,sha,directory = sys.argv[1:]
    session = boto3.Session(region_name='us-west-2')
    s3 = session.client('s3')
    cfg = json.loads(session.client('ssm').get_parameter(Name='/freedme/production/dr/config',WithDecryption=True)['Parameter']['Value'])
    env = dict(row.split('=',1) for row in cfg['.env'].splitlines() if '=' in row)
    cipher = AESGCM(bytes.fromhex(env['PRIVACY_BACKUP_KEY']))

    def read(key):
        blob = s3.get_object(Bucket=bucket,Key=key)['Body'].read()
        return cipher.decrypt(blob[:12],blob[12:],key.encode())

    restore(read,Path(directory),prefix,tag,sha)
