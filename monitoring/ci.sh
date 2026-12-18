#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
runtime=$(cd -P "${PR6_HOME:-$HOME/Documents/Codex/prz6-runtime}" && pwd)
test -s "$runtime/.env"
dc() { docker compose -p prz6 --env-file "$runtime/.env" -f docker-compose.monitoring.yml "$@"; }
tool() { docker run --rm -v "$PWD/prometheus:/etc/prometheus:ro" --entrypoint /bin/promtool prom/prometheus:v2.53.0 check "$@"; }
case "$1" in
  validate)
    dc config -q
    echo 'Compose config OK'
    tool config /etc/prometheus/prometheus.yml
    tool rules /etc/prometheus/alerts/nodes.yml /etc/prometheus/alerts/containers.yml
    ;;
  deploy)
    cp -R prometheus grafana docker-compose.monitoring.yml "$runtime/"
    cd "$runtime"
    dc up -d --remove-orphans
    curl -fsS --retry 10 --retry-delay 2 --retry-connrefused -X POST http://127.0.0.1:9090/-/reload
    # Reconcile provisioning even if only bind-mounted configuration changed.
    python3 - <<'PY'
import urllib.request as u,base64,time
from pathlib import Path
pw=dict(l.split('=',1) for l in Path('.env').read_text().splitlines())['GRAFANA_PASSWORD']
for item in ('datasources','dashboards','alerting'):
 for i in range(20):
  try:
   r=u.Request('http://127.0.0.1:3001/api/admin/provisioning/'+item+'/reload',method='POST',headers={'Authorization':'Basic '+base64.b64encode(('admin:'+pw).encode()).decode()})
   with u.urlopen(r,timeout=8) as f:print(item,f.status)
   break
  except OSError:
   if i==19:raise
   time.sleep(2)
PY
    ;;
  verify) python3 verify.py ;;
  *) exit 2 ;;
esac
