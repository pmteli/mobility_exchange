"""NFR003/004/007/008. Pull public refs as data only. Never execute tagged code."""
import base64
import hashlib
import io
import json
import os
from pathlib import Path
import re
import runpy
import subprocess
import sys
import tarfile
import tempfile
import time

BASE = 'b231438d02dc0d5ca4249140f7eb542955ec343b'
FIRST = 'd46876719c030a56d8db54ba60232814c8186e81'
REMOTE = 'https://github.com/pmteli/mobility_exchange.git'
HOME = Path('/home/ubuntu')
HERE = Path(__file__).resolve().parent
STATE = Path('/var/lib/freedme-release')
WEEK = Path('/opt/freedme-weekly')
UNITS = Path('/etc/systemd/system')
MIG = '20261229010000_create_report_checkpoints.rb'
REPORT = 'activity.sql cumulative.rb fill.py report.rb run.rb template.xlsx freedme-weekly.service freedme-weekly.timer'.split()
CONFIG = {
    'freedme-production': 'compose.yaml workflows.yaml init.sh',
    'freedme-edge': 'Caddyfile mode.conf compose.yaml',
    'dr': 'backup.py erasure.rb freedme-dr.timer freedme-dr.service backup_alert.py alert.conf freedme-alert.service freedme-alert.timer'
}


def require(ok, what):
    if not ok:
        raise ValueError(what)


def cmd(*args):
    return subprocess.check_output(args, stderr=subprocess.DEVNULL)


def git(*args):
    return cmd('git', '--git-dir', STATE/'repo', *args)


def refs():
    raw = cmd('git', 'ls-remote', '--tags', REMOTE, 'production_V*').decode()
    found = {}
    for line in raw.splitlines():
        sha, ref = line.split()
        tag = ref.removeprefix('refs/tags/').removesuffix('^{}')
        if re.fullmatch(r'production_V(0|[1-9][0-9]*)(\.(0|[1-9][0-9]*)){1,2}', tag):
            if ref.endswith('^{}') or tag not in found:
                found[tag] = sha
    require(found.get('production_V1.1') == FIRST, 'baseline tag missing or moved')
    return found


def runtime():
    ids = []
    for role in ['web', 'worker']:
        status = cmd('docker','inspect','--format','{{.State.Running}} {{.Image}} {{.Config.Image}}',
                     'freedme-production-'+role+'-1').decode().split()
        require(status[0]=='true', 'container stopped')
        ids.append(status[1:])
    image, name = ids[0]
    require(ids[0]==ids[1] and cmd('docker','image','inspect','--format','{{.Id}}',name).decode().strip()==image,
            'runtime image mismatch')
    require(name in (HOME/'freedme-production/workflows.yaml').read_text(), 'image absent from workflows')
    return image, name


def digest(data):
    return hashlib.sha256(data).hexdigest()


def check_code(sha):
    if not (STATE/'repo').exists():
        cmd('git','init','--bare',STATE/'repo')
    git('fetch','--quiet','--no-tags',REMOTE,sha)
    git('merge-base','--is-ancestor',FIRST,sha)
    paths = git('diff','--no-renames','--name-only','-z',BASE,sha,'--','freedme_app/').decode().split('\0')
    checks = {}
    for path in paths:
        p = path.removeprefix('freedme_app/')
        if not p or p.startswith(('test/','docs/','deploy/')) or p in ('db/structure.sql','script/weekly_report/README.md','script/weekly_report/install.sh'):
            continue
        require(re.fullmatch(r'[A-Za-z0-9_./@+-]+',p) and '..' not in p.split('/'), 'unsupported path')
        if p.startswith('script/weekly_report/'):
            require(Path(p).name in REPORT, 'unknown report component')
            continue
        if p == 'db/migrate/'+MIG:
            continue
        target = '/app/'+p
        if not git('ls-tree',sha,'--',path):
            cmd('docker','exec','freedme-production-web-1','test','!','-e',target)
            continue
        expected = digest(git('show',sha+':'+path))
        actual = cmd('docker','exec','freedme-production-web-1','sha256sum',target).decode().split()[0]
        require(actual==expected,'deployed file differs '+p)
        checks[p] = expected
    return checks


def config(sha, meta):
    files = {}
    for folder, names in CONFIG.items():
        for name in names.split():
            rel = folder+'/'+name
            files[rel] = (HOME/rel).read_bytes()
    for name in REPORT+[MIG]:
        source = (UNITS if name.startswith('freedme-') else WEEK)/name
        if name == MIG:
            source = HOME/'weekly-6cce9c'/name
        path = ('db/migrate/' if name==MIG else 'script/weekly_report/')+name
        data = source.read_bytes()
        require(data==git('show',sha+':freedme_app/'+path),'report differs '+name)
        files['weekly_report/'+name] = data
    for name in ['refresh.py','restore_release.py','freedme-release.timer','freedme-release.service','RECOVERY.md']:
        files['archive/'+name] = (HERE/name).read_bytes()
    manual = 'freedme_app/deploy/production/RECOVERY.md'
    if git('ls-tree',sha,'--',manual):
        files['archive/tagged-RECOVERY.md'] = git('show',sha+':'+manual)
    files['RELEASE.txt'] = json.dumps(meta,sort_keys=True,indent=2).encode()
    out = io.BytesIO()
    with tarfile.open(fileobj=out,mode='w:gz') as tar:
        for name,data in files.items():
            entry = tarfile.TarInfo(name)
            entry.size = len(data)
            entry.mode = 0o755 if name.endswith('.sh') else 0o644
            tar.addfile(entry,io.BytesIO(data))
    return out.getvalue()


def upload(s3,bucket,cipher,key,data):
    nonce = os.urandom(12)
    blob = nonce+cipher.encrypt(nonce,data,key.encode())
    checksum = base64.b64encode(hashlib.sha256(blob).digest()).decode()
    s3.put_object(Bucket=bucket,Key=key,Body=blob,ChecksumSHA256=checksum,ServerSideEncryption='AES256')
    del blob
    read = s3.get_object(Bucket=bucket,Key=key)['Body'].read()
    require(cipher.decrypt(read[:12],read[12:],key.encode())==data,'readback failed')
    return digest(data)


def archive(tag,sha):
    import boto3
    from cryptography.hazmat.primitives.ciphers.aead import AESGCM
    image,name = runtime()
    checks = check_code(sha)
    meta = dict(tag=tag,commit=sha,image=image,name=name,checks=checks,
                operator_kit='recovery-tools/production_V1.1/d178d91/',created=int(time.time()))
    bundle = config(sha,meta)
    env = dict(row.split('=',1) for row in (HOME/'freedme-production/.env').read_text().splitlines() if '=' in row)
    cipher = AESGCM(bytes.fromhex(env['PRIVACY_BACKUP_KEY']))
    s3 = boto3.Session(*json.loads((HOME/'dr/aws.json').read_text()),region_name='us-west-2').client('s3')
    def protect(params, **kwargs):
        params['headers']['If-None-Match']='*'
    s3.meta.events.register('before-call.s3.PutObject',protect)
    bucket = (HERE/'bucket').read_text().strip()
    prefix = f'release-snapshots/{tag}/{sha}/{os.urandom(8).hex()}/'
    print('Checking',prefix,len(checks),'app files',flush=True)
    with tempfile.TemporaryDirectory() as tmp:
        path = Path(tmp)/'rails.tar.gz'
        with path.open('wb') as out:
            subprocess.run(['bash','-o','pipefail','-c','docker save "$1" | gzip -1','archive',name],stdout=out,check=True)
        with tarfile.open(path) as tar:
            manifest = json.load(tar.extractfile('manifest.json'))
            require(len(manifest)==1 and name in manifest[0]['RepoTags'],'unexpected image')
            raw = tar.extractfile('blobs/'+image.replace(':','/')).read()
            require('sha256:'+digest(raw)==image,'wrong OCI manifest')
            oci = json.loads(raw)
            require('sha256:'+digest(tar.extractfile(manifest[0]['Config']).read())==oci['config']['digest'],'wrong config')
            require(manifest[0]['Layers']==['blobs/'+x['digest'].replace(':','/') for x in oci['layers']],'layer mismatch')
            for layer in manifest[0]['Layers']:
                require(digest(tar.extractfile(layer).read())==layer.split('/')[-1],'layer digest')
        meta['rails.tar.gz'] = upload(s3,bucket,cipher,prefix+'rails.tar.gz',path.read_bytes())
    meta['config.tgz'] = upload(s3,bucket,cipher,prefix+'config.tgz',bundle)
    require(runtime()==(image,name) and refs().get(tag)==sha,'deployment or tag changed')
    upload(s3,bucket,cipher,prefix+'READY.json',json.dumps(meta,sort_keys=True).encode())
    print('Verified',prefix,flush=True)
    return prefix


def main():
    os.umask(0o077)
    mail = runpy.run_path(str(HOME/'dr/backup_alert.py'))['mail']
    tag = 'GitHub'
    try:
        tags = refs()
        for tag,sha in sorted(tags.items()):
            if tag=='production_V1.0':
                continue
            done = STATE/tag
            if done.exists():
                require(done.read_text().split('/')[2]==sha,'tag moved')
                continue
            prefix = archive(tag,sha)
            pending = STATE/'pending'
            pending.write_text(prefix)
            pending.replace(done)
        for done in STATE.glob('production_V*'):
            sent = STATE/('sent-'+done.name)
            if not sent.exists():
                mail('release verified',done.read_text()+' verified. See freedme-release.service.')
                sent.touch()
    except Exception as exc:
        marker = STATE/'failure'
        if not marker.exists() or time.time()-marker.stat().st_mtime>86400:
            mail('release failed',tag+' '+type(exc).__name__+'. Check sudo journalctl -u freedme-release.service')
            marker.touch()
        raise
    (STATE/'failure').unlink(missing_ok=True)


if __name__=='__main__':
    main()
