"""Item-level before/after report: v4.9 positional parser vs v5.0 Linx resolution.

Local use only (real invoices are NOT committed):
  python -I tools/regression_compare.py <xml_dir> <snapshot_dir> [out.json]
"""
import glob, importlib.util, json, os, sys, collections
from datetime import datetime, timezone

HERE = os.path.dirname(os.path.abspath(__file__))
xml_dir, snap_dir = sys.argv[1], sys.argv[2]
out_path = sys.argv[3] if len(sys.argv) > 3 else None
sys.dont_write_bytecode = True
spec = importlib.util.spec_from_file_location('process_nf', os.path.join(HERE, '..', 'process_nf.py'))
nf = importlib.util.module_from_spec(spec); spec.loader.exec_module(nf)
import xml.etree.ElementTree as ET

snap, info = nf.load_snapshot(snap_dir)
now = datetime.now(timezone.utc)
rows, per_inv = [], collections.Counter()
for f in sorted(glob.glob(os.path.join(xml_dir, '*.xml'))):
    nf_num, items = nf.parse_invoice(ET.parse(f).getroot())
    res = nf.resolve_invoice(items, snap, now)
    per_inv[(nf_num, res['outcome'])] += 1
    for it, r in zip(items, res['lines']):
        old = nf.get_product_parts(it['cProd'], it['xProd'])
        if r['state'] != 'ok':
            rows.append(dict(nf=nf_num, cat='UNRESOLVED:' + r['state'], cProd=it['cProd'], xProd=it['xProd'][:30], old=old, new=None, detail=r.get('detail', '')))
            continue
        new = (r['row']['produto'], r['row']['cor'], r['row']['label'])
        if new == old: cat = 'SAME'
        else:
            parts = [n for n, a, b in zip(('ref', 'color', 'size'), old, new) if a != b]
            cat = 'DIFF:' + '+'.join(parts)
        rows.append(dict(nf=nf_num, cat=cat, cls=r['cprod_class'], cProd=it['cProd'], xProd=it['xProd'][:30], old=old, new=new, ean=it['cEAN']))
c = collections.Counter(r['cat'] for r in rows)
print(f'invoices={len({k[0] for k in per_inv})} items={len(rows)} snapshot={info}')
for k, v in c.most_common(): print(f'  {k:32s} {v}')
print('cProd diagnostic classes (resolved items):', dict(collections.Counter(r.get('cls') for r in rows if r.get('cls'))))
print('invoice outcomes:', dict(collections.Counter(o for (_, o) in per_inv)))
if out_path: json.dump(rows, open(out_path, 'w'), ensure_ascii=False, indent=0)
