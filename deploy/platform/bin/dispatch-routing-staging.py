#!/usr/bin/env python3
"""Supply explicit road routing for staging; preserve an existing authority."""
import os
from pathlib import Path
import tempfile
import sys

def configure(path):
    path=Path(path)
    text=path.read_text()
    values={}
    for line in text.splitlines():
        if '=' in line and not line.lstrip().startswith('#'):
            key,value=line.split('=',1)
            values[key.strip()]=value.strip().strip(chr(34)).strip(chr(39))
    if values.get('DISPATCH_ROUTE_SERVICE_URL'):
        return False
    changes={'DISPATCH_ROUTE_PROVIDER':'osrm','DISPATCH_ROUTE_SERVICE_URL':'https://router.project-osrm.org','DISPATCH_ROUTE_SERVICE_TIMEOUT_SECONDS':'10'}
    lines=[line for line in text.splitlines() if line.split('=',1)[0].strip() not in changes]
    lines.extend(key+'='+value for key,value in changes.items())
    fd,name=tempfile.mkstemp(prefix='.routing-',dir=path.parent)
    try:
        original=path.stat()
        os.fchmod(fd,original.st_mode & 0o777)
        created=os.fstat(fd)
        if (created.st_uid,created.st_gid)!=(original.st_uid,original.st_gid):
            os.fchown(fd,original.st_uid,original.st_gid)
        with os.fdopen(fd,'w') as output:output.write('\n'.join(lines)+'\n')
        os.replace(name,path)
    finally:
        if os.path.exists(name):os.unlink(name)
    return True

if __name__=='__main__':
    if os.environ.get('KARRYGO_DEPLOY_ENVIRONMENT')!='staging':
        raise SystemExit('This routing setup is staging-only.')
    changed=configure(sys.argv[1])
    print('Staging routing configured.' if changed else 'Existing route authority preserved.')
