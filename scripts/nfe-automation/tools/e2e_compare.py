"""Isolated Incoming->Output run of BOTH scripts (v4.9 baseline vs current) over a
directory of real XMLs, then a file-level before/after comparison.
Local use only — uses sandboxes under <work_dir>; never touches production folders.

  python tools/e2e_compare.py <xml_dir> <snapshot_dir> <work_dir> <baseline_process_nf.py>
"""
import glob, os, re, shutil, subprocess, sys, json, collections
from openpyxl import load_workbook
xml_dir, snap_dir, work, baseline = sys.argv[1:5]
HERE = os.path.dirname(os.path.abspath(__file__))
CURRENT = os.path.join(HERE, '..', 'process_nf.py')
shutil.rmtree(work, ignore_errors=True)

def sandbox(name):
    root = os.path.join(work, name)
    for d in ('Incoming', 'Output', 'Input', 'Logs'): os.makedirs(os.path.join(root, d))
    for f in glob.glob(os.path.join(xml_dir, '*.xml')): shutil.copy(f, os.path.join(root, 'Incoming'))
    return root

# --- baseline: patch only the 5 path constants of the untouched v4.9 source
base_root = sandbox('baseline')
src = open(baseline, encoding='utf-8').read()
def sub(var, val): 
    global src
    src, n = re.subn(rf'^{var}\s*=.*$', lambda m: f'{var} = r"{val}"', src, flags=re.M); assert n == 1, var
sub('ONEDRIVE_INCOMING', base_root + r'\Incoming'); sub('ONEDRIVE_OUTPUT', base_root + r'\Output')
sub('LOCAL_WORKSPACE', base_root + r'\Input'); sub('LOCAL_LOG', base_root + r'\Logs\log.txt')
src = src.replace("LOCAL_ERRORS      = os.path.join(LOCAL_WORKSPACE, '_erros')", "LOCAL_ERRORS      = os.path.join(LOCAL_WORKSPACE, '_erros')")
bp = os.path.join(work, 'baseline_patched.py'); open(bp, 'w', encoding='utf-8').write(src)
new_root = sandbox('current')
env = dict(os.environ, PYTHONIOENCODING='utf-8', PYTHONDONTWRITEBYTECODE='1')
subprocess.run([sys.executable, '-B', bp], env=env, check=True, capture_output=True)
subprocess.run([sys.executable, '-B', CURRENT], check=True, capture_output=True,
               env=dict(env, NFE_INCOMING=new_root + r'\Incoming', NFE_OUTPUT=new_root + r'\Output', NFE_WORKSPACE=new_root + r'\Input',
                        NFE_LOG=new_root + r'\Logs\log.txt', NFE_SNAPSHOT_DIR=snap_dir))

def sheet(path, name):
    ws = load_workbook(path)[name]
    return [[c.value for c in r] for r in ws.iter_rows()]
b_out, n_out = os.path.join(base_root, 'Output'), os.path.join(new_root, 'Output')
nfs = sorted({m.group(1) for f in os.listdir(b_out) for m in [re.match(r'Devanlay_NF_(\d+)\.xlsx', f)] if m})
nfs_new = sorted({m.group(1) for f in os.listdir(n_out) for m in [re.match(r'Devanlay_NF_(\d+)\.xlsx', f)] if m})
print(f'baseline produced {len(nfs)} invoices, current produced {len(nfs_new)}; current quarantine: '
      f'{sorted(os.listdir(os.path.join(new_root, "Input", "_erros"))) if os.path.isdir(os.path.join(new_root, "Input", "_erros")) else []}')
tot = collections.Counter(); problems = []
for nf in nfs_new:
    b = sheet(os.path.join(b_out, f'Devanlay_NF_{nf}.xlsx'), 'DETALHADO'); n = sheet(os.path.join(n_out, f'Devanlay_NF_{nf}.xlsx'), 'DETALHADO')
    bq, nq = b[-1][3], n[-1][3]; bs, ns = b[-1][5], n[-1][5]
    same_rows = len(b) == len(n)
    if not same_rows or bq != nq or abs(bs - ns) > 0.005: problems.append((nf, 'QTY/TOTAL/ROWS', bq, nq, bs, ns))
    bt = open(os.path.join(b_out, f'NF_{nf}_para_importar.txt')).read().split('\n'); nt = open(os.path.join(n_out, f'NF_{nf}_para_importar.txt')).read().split('\n')
    if bt != nt: problems.append((nf, 'BARCODES differ', len(bt), len(nt)))
    for rb, rn in zip(b[1:-1], n[1:-1]):
        assert rb[3:] == rn[3:], (nf, rb, rn)           # qty / unit price / subtotal identical per line
        tot['lines'] += 1; tot['same_line'] += rb[:3] == rn[:3]
    for f in (f'{nf}',):
        pass
    tot['invoices_compared'] += 1
    # RESUMO totals
    rb_, rn_ = sheet(os.path.join(b_out, f'Devanlay_NF_{nf}.xlsx'), 'RESUMO'), sheet(os.path.join(n_out, f'Devanlay_NF_{nf}.xlsx'), 'RESUMO')
    if rb_[-1][2] != rn_[-1][2] or abs(rb_[-1][4] - rn_[-1][4]) > .005: problems.append((nf, 'RESUMO totals'))
# output file-set parity (types) for compared invoices
exts = lambda root, nf: sorted(re.sub(rf'(?<!\d){nf}(?!\d)', 'N', f) for f in os.listdir(root) if re.search(rf'(?<!\d){nf}(?!\d)', f))
for nf in nfs_new:
    if exts(b_out, nf) != exts(n_out, nf): problems.append((nf, 'FILESET', exts(b_out, nf), exts(n_out, nf)))
print(dict(tot)); print('problems:', problems if problems else 'none')
json.dump(dict(baseline=nfs, current=nfs_new), open(os.path.join(work, 'summary.json'), 'w'))
