"""Check the actual scrape results, not just the exporter processes."""
import json
import time
from urllib.parse import quote
from urllib.request import urlopen

def get(port, path):
    with urlopen(f'http://127.0.0.1:{port}/api/{path}', timeout=8) as response:
        return json.load(response)

def query(expr):
    return get(9090, 'v1/query?query=' + quote(expr))['data']['result']

def require(value, message):
    if not value:
        raise RuntimeError(message)

def verify():
    targets = get(9090, 'v1/targets')['data']['activeTargets']
    jobs = {x['labels']['job']: x['health'] for x in targets}
    require(len(targets) == 4 and jobs == dict.fromkeys(['cadvisor','node','postgres','prometheus'],'up'), jobs)
    print('Targets:', jobs)
    for expr in ['pg_up == 1', 'postgres_up == 1', 'node_memory_MemTotal_bytes', 'pg_stat_database_numbackends{datname="myapp"}']:
        result = query(expr)
        require(result, expr)
        print(expr, result[0]['value'][1])
    names = {x['metric'].get('name') for x in query('container_memory_working_set_bytes{name!=""}')}
    for name in ['myapp-app-1','myapp-db-1','prz4-mattermost-mattermost-1','prz4-mattermost-db-postgres-1']:
        require(name in names, name)
        print('cAdvisor:', name)
    require(get(3001,'health')['database']=='ok', 'Grafana health')
    dashboards = get(3001,'search?type=dash-db')
    require({'node6','pg6','docker6'} <= {x['uid'] for x in dashboards}, 'dashboards')
    print('Grafana healthy:', len(dashboards), 'dashboards')
    for d in dashboards:
        print(d['title'], d['url'])

for attempt in range(24):
    try:
        verify()
        break
    except (OSError, RuntimeError, KeyError) as exc:
        if attempt == 23:
            raise
        print('Waiting:', exc)
        time.sleep(5)
