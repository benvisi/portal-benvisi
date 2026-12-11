"""Synthetic NF-e XML builder + snapshot helpers shared by the tests.
Synthetic XMLs only reference EANs that exist in fixtures/snapshot (genuine Linx rows)."""
import json, os, shutil
from datetime import datetime, timedelta, timezone

HERE = os.path.dirname(os.path.abspath(__file__))
FIXTURE_SNAPSHOT = os.path.join(HERE, '..', 'fixtures', 'snapshot')

def iso(dt):
    return dt.astimezone(timezone.utc).strftime('%Y-%m-%dT%H:%M:%S.000Z')

def item(cProd, ean, qty=1, price='100.00', xProd='PRODUTO TESTE', ean_trib=None):
    return dict(cProd=cProd, xProd=xProd, cEAN=ean, cEANTrib=ean if ean_trib is None else ean_trib, qCom=qty, vUn=price)

def build_xml(nf, items, cnpj='08229030002553'):
    dets = ''.join(
        f'<det nItem="{i+1}"><prod><cProd>{it["cProd"]}</cProd><cEAN>{it["cEAN"]}</cEAN><xProd>{it["xProd"]}</xProd>'
        f'<cEANTrib>{it["cEANTrib"]}</cEANTrib><qCom>{it["qCom"]}.0000</qCom><vUnCom>{it["vUn"]}</vUnCom></prod></det>'
        for i, it in enumerate(items))
    return ('<?xml version="1.0" encoding="UTF-8"?><nfeProc xmlns="http://www.portalfiscal.inf.br/nfe"><NFe><infNFe>'
            f'<ide><nNF>{nf}</nNF></ide><emit><CNPJ>{cnpj}</CNPJ></emit>{dets}</infNFe></NFe></nfeProc>')

def make_snapshot(dest, age_hours=0.0, mutate=None, not_found=(), now=None):
    """Copy the genuine-Linx fixture snapshot to `dest` with every timestamp set to now-age."""
    now = now or datetime.now(timezone.utc)
    ts = iso(now - timedelta(hours=age_hours))
    with open(os.path.join(FIXTURE_SNAPSHOT, 'linx_ean_snapshot.json'), encoding='utf-8') as f: s = json.load(f)
    s['meta']['generated_at'] = ts
    for e in s['entries'].values(): e['verified_at'] = ts
    for k in not_found: s['not_found'][k] = ts
    s['meta']['not_found_count'] = len(s['not_found'])
    if mutate: mutate(s)
    s['meta']['entries_count'] = len(s['entries']); s['meta']['not_found_count'] = len(s['not_found'])
    os.makedirs(dest, exist_ok=True)
    with open(os.path.join(dest, 'linx_ean_snapshot.json'), 'w', encoding='utf-8') as f: json.dump(s, f)
    return s

# Genuine fixture EANs (see fixtures/fixture_eans.txt)
DB4Z_32, DB4Z_34 = '3617077353518', '3617077298918'          # AE965-23 / DB4Z (4-char)
DCFH_XSS, DCFH_34, DCFH_36 = '3617079996072', '3617079996157', '3617079996362'   # AG734-23, AG754-23 / DCFH
DCDL_32 = '3617079740521'                                      # AF026-23 / DCDL
TTV_3 = '3617072931193'                                        # TH2827-23 / TTV (3-char)
ZERO_8A, ZERO_10A = '0199016033956', '0199016033963'           # TJ0850 / 132, EAN with leading zero
COMMA_10, COMMA_105 = '5059554019131', '5059554019148'         # size labels '10,' and '10,5,'
INACTIVE = '3617078023472'                                     # only inactive in Linx
UNKNOWN_EAN = '3617000000017'                                  # not in snapshot
