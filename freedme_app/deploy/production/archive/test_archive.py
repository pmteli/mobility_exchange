import json
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch, Mock
import refresh as r
from restore_release import restore


class TestArchive(unittest.TestCase):
    def test_refs(self):
        raw = f"{r.BASE} refs/tags/production_V1.1\n{r.FIRST} refs/tags/production_V1.1^{{}}\nx refs/tags/production_V2.0-rc"
        with patch.object(r,'cmd',return_value=raw.encode()):
            self.assertEqual(r.refs(),{'production_V1.1':r.FIRST})

    def test_retry(self):
        with tempfile.TemporaryDirectory() as tmp, patch.object(r,'STATE',Path(tmp)), patch.object(r,'refs',return_value={'production_V1.1':r.FIRST}), patch.object(r.runpy,'run_path',return_value={'mail':Mock()}), patch.object(r,'archive',side_effect=[ValueError,'release-snapshots/production_V1.1/'+r.FIRST+'/abcd/']) as job:
            with self.assertRaises(ValueError):
                r.main()
            self.assertFalse((Path(tmp)/'production_V1.1').exists())
            r.main()
            r.main()
            self.assertEqual(job.call_count,2)

    def test_restore(self):
        tag='production_V1.1'
        prefix='release-snapshots/'+tag+'/'+r.FIRST+'/'+'a'*16+'/'
        data={prefix+n:b'valid' for n in ['config.tgz','rails.tar.gz']}
        meta={k.split('/')[-1]:r.digest(v) for k,v in data.items()}
        data[prefix+'READY.json']=json.dumps(dict(meta,tag=tag,commit=r.FIRST,image='test'))
        with tempfile.TemporaryDirectory() as tmp:
            restore(data.__getitem__,Path(tmp)/'ok',prefix,tag,r.FIRST)
            data[prefix+'rails.tar.gz']=b'bad'
            with self.assertRaises(ValueError):
                restore(data.__getitem__,Path(tmp)/'bad',prefix,tag,r.FIRST)
            self.assertFalse((Path(tmp)/'bad/VERIFIED.json').exists())
