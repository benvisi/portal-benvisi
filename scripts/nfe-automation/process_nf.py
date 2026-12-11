import os
import re
import json
import shutil
import pandas as pd
import xml.etree.ElementTree as ET
from decimal import Decimal
from openpyxl import load_workbook
from openpyxl.styles import Font, PatternFill, Alignment, Border, Side
from datetime import datetime, timezone

# --- CONFIGURATION ---
# Production defaults are unchanged from v4.9. Every path can be overridden by
# an environment variable so the script can be tested in an isolated sandbox
# without touching the live OneDrive / Input folders.
ONEDRIVE_INCOMING = os.environ.get('NFE_INCOMING', r'C:\Users\benvi\OneDrive - Benvisi Comercio de Confeccoes Ltda\Benvisi_Automation\Incoming')
ONEDRIVE_OUTPUT   = os.environ.get('NFE_OUTPUT',   r'C:\Users\benvi\OneDrive - Benvisi Comercio de Confeccoes Ltda\Benvisi_Automation\Output')
LOCAL_WORKSPACE   = os.environ.get('NFE_WORKSPACE', r'C:\Benvisi_Automation\Input')
LOCAL_ERRORS      = os.path.join(LOCAL_WORKSPACE, '_erros')
LOCAL_LOG         = os.environ.get('NFE_LOG', r'C:\Benvisi_Automation\Logs\automation_log.txt')

# Linx EAN snapshot produced by scripts/nfe-automation/export-linx-snapshot.mjs
SNAPSHOT_DIR      = os.environ.get('NFE_SNAPSHOT_DIR', r'C:\Benvisi_Automation\linx_snapshot')
SNAPSHOT_FILE     = 'linx_ean_snapshot.json'
SNAPSHOT_LKG_FILE = 'linx_ean_snapshot.last-good.json'
SNAPSHOT_STATUS   = 'linx_ean_snapshot.status.json'

# Freshness policy (hours).
#  - A positive EAN->SKU entry is stable data: used up to POSITIVE_MAX_AGE_H old
#    (warning above POSITIVE_WARN_AGE_H); older -> the invoice is deferred.
#  - A negative answer (EAN not in Linx / conflict / inactive) is only trusted
#    while recent, because Linx may be corrected afterwards.
POSITIVE_WARN_AGE_H = float(os.environ.get('NFE_POSITIVE_WARN_H', 24))
POSITIVE_MAX_AGE_H  = float(os.environ.get('NFE_POSITIVE_MAX_H', 336))
NEGATIVE_MAX_AGE_H  = float(os.environ.get('NFE_NEGATIVE_MAX_H', 3))
# cProd unrelated to the Linx SKU (e.g. perfume invoices use supplier-own codes):
# 'warn' (default: log it, Linx stays authoritative) or 'quarantine'.
CPROD_UNRELATED_POLICY = os.environ.get('NFE_CPROD_UNRELATED', 'warn').lower()

LACOSTE_GREEN = "004526"
ALT_ROW_GRAY  = "F2F2F2"

def log(message):
    timestamp = datetime.now().strftime("%Y-%m-%d %H:%M:%S")
    os.makedirs(os.path.dirname(LOCAL_LOG), exist_ok=True)
    with open(LOCAL_LOG, "a", encoding='utf-8') as f:
        f.write(f"[{timestamp}] {message}\n")
    print(message)

def quarantine_failed_file(xml_path, diagnostics=None):
    """Moves a file that failed to parse/resolve (plus its matching PDF, if any)
    into LOCAL_ERRORS so it stops being picked up and re-attempted on every
    future run. Without this, a single bad XML gets retried and re-logged forever.
    `diagnostics` (text) is written next to it as <xml>.diagnostico.txt.
    To retry after fixing the cause, move the XML (and PDF) back to the Input
    folder."""
    os.makedirs(LOCAL_ERRORS, exist_ok=True)

    def _move_one(src_path):
        if not os.path.exists(src_path):
            return
        dest_path = os.path.join(LOCAL_ERRORS, os.path.basename(src_path))
        if os.path.exists(dest_path):
            # a file with this name is already in _erros (e.g. reprocessed
            # after a partial manual fix attempt) — don't overwrite it
            stamp = datetime.now().strftime("%Y%m%d_%H%M%S")
            base, ext = os.path.splitext(os.path.basename(src_path))
            dest_path = os.path.join(LOCAL_ERRORS, f"{base}_{stamp}{ext}")
        shutil.move(src_path, dest_path)
        return dest_path

    moved = _move_one(xml_path)
    _move_one(xml_path.replace('.xml', '.pdf'))
    if diagnostics and moved:
        with open(moved + '.diagnostico.txt', 'w', encoding='utf-8') as f:
            f.write(diagnostics)

def get_product_parts(cProd, xProd=""):
    """LEGACY positional parser (v4.9), 3-character colors only.

    Since v5.0 the reference/color/size come from Linx via the EAN snapshot
    (see resolve_item). This function is kept only as a diagnostic / for the
    before-after regression; it is never used to produce output."""
    cProd = cProd.strip()
    xProd = (xProd or "").strip()

    # Kids shoes: identified by "enfant" in the product description.
    # The supplier sometimes adds a trailing comma after the shoe size.
    if 'enfant' in xProd.casefold():
        ref = cProd[:9]
        color = cProd[9:12]
        size = cProd[12:].rstrip(',')

    # Junior products from the new supplier: "J" is the second character.
    elif len(cProd) >= 2 and cProd[1].upper() == 'J':
        ref, color, size = cProd[:6], cProd[6:9], cProd[9:]

    # New Edge Case: Starts with a number and contains "BR"
    elif cProd and cProd[0].isdigit() and 'BR' in cProd:
        br_pos = cProd.find('BR')
        ref = cProd[:br_pos + 2]             # Everything up to and including 'BR'
        color = cProd[br_pos + 2 : br_pos + 5] # The 3 characters following 'BR'
        size = cProd[br_pos + 5:]             # All remaining characters

    # Logic for RC products (6-3-3 split)
    elif cProd.startswith('RC'):
        ref, color, size = cProd[:6], cProd[6:9], cProd[9:]

    # Existing logic for Lacoste products
    elif cProd.startswith('L'):
        ref, color, size = cProd[:8], cProd[8:11], cProd[11:]

    # Default fallback
    else:
        ref, color, size = cProd[:9], cProd[9:12], cProd[12:]

    return ref, color, size

# ---------------------------------------------------------------------------
# Linx EAN snapshot (read side). The writer is export-linx-snapshot.mjs; the
# key/status vocabulary must stay in agreement with snapshot-lib.mjs.
# ---------------------------------------------------------------------------

def gtin14(raw):
    """Zero-padded GTIN-14 key of an EAN string, or None if it is not 8..14
    digits (e.g. 'SEM GTIN'). Always string based: leading zeros are data."""
    s = (raw or '').strip()
    return s.rjust(14, '0') if re.fullmatch(r'[0-9]{8,14}', s) else None

def _parse_ts(value):
    return datetime.fromisoformat(str(value).replace('Z', '+00:00'))

def _valid_snapshot(s):
    try:
        if s['meta']['schema_version'] != 1:
            return False
        _parse_ts(s['meta']['generated_at'])
        if len(s['entries']) != s['meta']['entries_count'] or len(s['not_found']) != s['meta']['not_found_count']:
            return False
        return True
    except Exception:
        return False

def load_snapshot(snapshot_dir=None):
    """Returns (snapshot_or_None, info). Tries the current file, then the
    last-known-good copy. `info` is a short human-readable string for logs."""
    d = snapshot_dir or SNAPSHOT_DIR
    problems = []
    for name, label in ((SNAPSHOT_FILE, 'atual'), (SNAPSHOT_LKG_FILE, 'last-good')):
        path = os.path.join(d, name)
        if not os.path.exists(path):
            problems.append(f'{name}: ausente')
            continue
        try:
            with open(path, encoding='utf-8') as f:
                s = json.load(f)
        except Exception as e:
            problems.append(f'{name}: ilegível ({type(e).__name__})')
            continue
        if not _valid_snapshot(s):
            problems.append(f'{name}: estrutura inválida')
            continue
        s['_source'] = label
        return s, ('; '.join(problems) + '; ' if problems else '') + f"usando snapshot {label}"
    return None, '; '.join(problems)

def snapshot_status(snapshot_dir=None):
    try:
        with open(os.path.join(snapshot_dir or SNAPSHOT_DIR, SNAPSHOT_STATUS), encoding='utf-8') as f:
            return json.load(f)
    except Exception:
        return None

def lookup_key(key, snap, now):
    """Resolves one GTIN-14 key against the snapshot.
    state: ok | not_found | conflict | inactive | no_label  (permanent answers)
           unknown  (cannot decide now: no snapshot / never queried / too old)"""
    if snap is None:
        return {'state': 'unknown', 'detail': 'snapshot Linx indisponível'}
    e = snap['entries'].get(key)
    if e is not None:
        age_h = (now - _parse_ts(e['verified_at'])).total_seconds() / 3600
        active = [r for r in e['rows'] if r.get('ativo')]
        if e['status'] == 'ok':
            if age_h > POSITIVE_MAX_AGE_H:
                return {'state': 'unknown', 'detail': f'entrada do snapshot com {age_h:.0f}h (máx {POSITIVE_MAX_AGE_H:.0f}h)'}
            row = active[0]
            label = (row['label'] or '').strip().rstrip(',').strip()
            if not label:
                return {'state': 'no_label', 'detail': 'rótulo de tamanho vazio no Linx', 'rows': active}
            return {'state': 'ok', 'row': {'ean': row['ean'], 'produto': row['produto'], 'cor': row['cor'],
                                           'tamanho': row['tamanho'], 'label': label},
                    'warn': (f'entrada do snapshot com {age_h:.0f}h' if age_h > POSITIVE_WARN_AGE_H else None)}
        if age_h > NEGATIVE_MAX_AGE_H:
            return {'state': 'unknown', 'detail': f"resposta '{e['status']}' do snapshot com {age_h:.1f}h (máx {NEGATIVE_MAX_AGE_H:g}h)"}
        return {'state': e['status'], 'rows': e['rows'], 'detail': ''}
    ts = snap['not_found'].get(key)
    if ts is not None:
        age_h = (now - _parse_ts(ts)).total_seconds() / 3600
        if age_h <= NEGATIVE_MAX_AGE_H:
            return {'state': 'not_found', 'detail': ''}
        return {'state': 'unknown', 'detail': f'"não encontrado" do snapshot com {age_h:.1f}h (máx {NEGATIVE_MAX_AGE_H:g}h)'}
    return {'state': 'unknown', 'detail': 'EAN ainda não consultado no Linx (snapshot não foi atualizado após a chegada da NF)'}

def resolve_item(cEAN, cEANTrib, snap, now):
    """Resolves an invoice line to its authoritative Linx SKU.
    Returns dict(state, row|detail, ...) — see lookup_key for states, plus
    'invalid' (no usable GTIN, e.g. SEM GTIN) and 'divergent' (cEAN and
    cEANTrib resolve to different SKUs)."""
    k1, k2 = gtin14(cEAN), gtin14(cEANTrib)
    keys = []
    for k in (k1, k2):
        if k and k not in keys:
            keys.append(k)
    if not keys:
        return {'state': 'invalid', 'detail': f"sem GTIN utilizável (cEAN='{cEAN}', cEANTrib='{cEANTrib}')"}
    results = [lookup_key(k, snap, now) for k in keys]
    permanent = [r for r in results if r['state'] not in ('ok', 'unknown')]
    if permanent:
        return permanent[0]
    unknown = [r for r in results if r['state'] == 'unknown']
    if unknown:
        return unknown[0]
    skus = {(r['row']['produto'], r['row']['cor'], r['row']['tamanho']) for r in results}
    if len(skus) > 1:
        return {'state': 'divergent', 'detail': 'cEAN e cEANTrib apontam para SKUs diferentes no Linx: ' +
                ' vs '.join(f"{r['row']['produto']}/{r['row']['cor']}/{r['row']['label']}" for r in results)}
    out = dict(results[0])
    if len(keys) == 2 and k1 != k2:
        out['note'] = 'cEAN e cEANTrib diferem mas resolvem para o mesmo SKU'
    elif k1 is None:
        out['note'] = 'cEAN inválido; usado cEANTrib'
    return out

def _norm(s):
    return re.sub(r'[^A-Z0-9]', '', (s or '').upper())

def classify_cprod(cProd, cEAN, row):
    """Diagnostic only: how does the supplier's cProd relate to the Linx SKU?
      MATCH        cProd == reference+color+size ignoring '-', spaces, commas
      EAN_AS_CPROD supplier put the EAN itself in cProd
      FORMAT_DIFF  starts with the Linx reference but the tail is formatted differently
      UNRELATED    no relation to the Linx SKU (supplier-own codes, e.g. perfume invoices)"""
    cp = _norm(cProd)
    if cp and cp in (_norm(cEAN), _norm(row['ean'])):
        return 'EAN_AS_CPROD'
    ref = _norm(row['produto'])
    if cp == ref + _norm(row['cor']) + _norm(row['label']):
        return 'MATCH'
    if cp.startswith(ref):
        return 'FORMAT_DIFF'
    return 'UNRELATED'

def parse_invoice(root):
    ns = {'nfe': 'http://www.portalfiscal.inf.br/nfe'}
    nf_num = root.find('.//nfe:ide/nfe:nNF', ns).text
    items = []
    for det in root.findall('.//nfe:det', ns):
        prod = det.find('nfe:prod', ns)
        def txt(tag):
            el = prod.find(f'nfe:{tag}', ns)
            return el.text.strip() if el is not None and el.text else ''
        items.append({
            'cProd': prod.find('nfe:cProd', ns).text,
            'xProd': txt('xProd'),
            'cEAN': txt('cEAN'),
            'cEANTrib': txt('cEANTrib'),
            'qCom': Decimal(prod.find('nfe:qCom', ns).text),
            'vUn': Decimal(prod.find('nfe:vUnCom', ns).text),
        })
    return nf_num, items

def resolve_invoice(items, snap, now):
    """Resolves every line. Returns dict:
        outcome  'ok' | 'defer' | 'quarantine'
        lines    per-item resolution (aligned with items)
        problems list of (code, item_index, message)  — permanent problems
        pending  list of (item_index, message)        — undecidable right now
        classes  Counter of cProd diagnostics, notes list
    All-or-nothing: an invoice with any unresolved line produces no outputs."""
    lines, problems, pending, notes = [], [], [], []
    classes = {}
    for i, it in enumerate(items):
        r = resolve_item(it['cEAN'], it['cEANTrib'], snap, now)
        lines.append(r)
        st = r['state']
        if st == 'ok':
            c = classify_cprod(it['cProd'], it['cEAN'] or it['cEANTrib'], r['row'])
            r['cprod_class'] = c
            classes[c] = classes.get(c, 0) + 1
            if r.get('warn'):
                notes.append((i, r['warn']))
            if r.get('note'):
                notes.append((i, r['note']))
            if c == 'UNRELATED':
                msg = (f"cProd '{it['cProd']}' não corresponde ao SKU Linx "
                       f"{r['row']['produto']}/{r['row']['cor']}/{r['row']['label']} do EAN {it['cEAN'] or it['cEANTrib']}")
                if CPROD_UNRELATED_POLICY == 'quarantine':
                    problems.append(('CPROD_SEM_RELACAO_COM_LINX', i, msg))
                else:
                    notes.append((i, 'AVISO: ' + msg))
        elif st == 'unknown':
            pending.append((i, r['detail']))
        else:
            code = {'invalid': 'SEM_GTIN', 'not_found': 'EAN_NAO_ENCONTRADO', 'conflict': 'EAN_CONFLITANTE_NO_LINX',
                    'inactive': 'EAN_INATIVO_NO_LINX', 'no_label': 'SEM_ROTULO_DE_TAMANHO',
                    'divergent': 'CEAN_DIVERGE_CEANTRIB'}[st]
            msg = r.get('detail') or {
                'not_found': 'EAN não cadastrado no Linx',
                'conflict': 'EAN ligado a mais de um SKU ativo no Linx: ' + '; '.join(
                    sorted({f"{x['produto']}/{x['cor']}/{x['label']}" for x in r.get('rows', []) if x.get('ativo')})),
                'inactive': 'EAN existe no Linx mas só como código inativo',
                'no_label': 'rótulo de tamanho vazio no Linx'}.get(st, st)
            problems.append((code, i, msg))
    outcome = 'quarantine' if problems else ('defer' if pending else 'ok')
    return {'outcome': outcome, 'lines': lines, 'problems': problems, 'pending': pending,
            'classes': classes, 'notes': notes}

def build_diagnostics(file, nf_num, items, res, snap, snap_info, status, now):
    out = [f"NF {nf_num} — arquivo {file}",
           f"Gerado em {now.astimezone().strftime('%Y-%m-%d %H:%M:%S')} — resultado: {res['outcome'].upper()}",
           "Nenhum arquivo de saída foi gerado para esta NF (all-or-nothing).", ""]
    if res['problems']:
        out.append("PROBLEMAS (exigem correção no Linx ou revisão manual):")
        for code, i, msg in res['problems'][:60]:
            it = items[i]
            out.append(f"  [{code}] item {i + 1}: cProd={it['cProd']} cEAN={it['cEAN']} cEANTrib={it['cEANTrib']} "
                       f"xProd={it['xProd'][:40]!r} — {msg}")
        if len(res['problems']) > 60:
            out.append(f"  ... e mais {len(res['problems']) - 60} itens")
    if res['pending']:
        out.append("")
        out.append(f"PENDENTES (indeterminados: {len(res['pending'])} itens) — ex.: {res['pending'][0][1]}")
    out.append("")
    out.append("SNAPSHOT LINX: " + (
        f"gerado em {snap['meta']['generated_at']} ({snap['meta']['entries_count']} EANs); {snap_info}" if snap else f"indisponível ({snap_info})"))
    if status:
        out.append(f"Último refresh: ok={status.get('ok')} em {status.get('at')}" + (f" erro={status.get('error')}" if not status.get('ok') else ''))
    out.append("")
    out.append("COMO REPROCESSAR: corrija o cadastro no Linx (ou confirme o EAN com o fornecedor), aguarde o próximo")
    out.append("refresh do snapshot (export-linx-snapshot.mjs) e mova o XML (e o PDF) desta pasta de volta para")
    out.append("C:\\Benvisi_Automation\\Input. Nenhuma saída parcial/duplicada foi criada.")
    return "\n".join(out) + "\n"

def format_excel_sheet(ws):
    header_fill = PatternFill(start_color=LACOSTE_GREEN, end_color=LACOSTE_GREEN, fill_type="solid")
    header_font = Font(color="FFFFFF", bold=True)
    thick_border = Border(top=Side(style='medium'))

    for cell in ws[1]:
        cell.fill = header_fill
        cell.font = header_font
        cell.alignment = Alignment(horizontal='center')

    for col in ws.columns:
        max_length = max(len(str(cell.value)) for cell in col) + 4
        ws.column_dimensions[col[0].column_letter].width = max_length

    for row_idx, row in enumerate(ws.iter_rows(min_row=2), start=2):
        is_total = str(row[0].value).upper() == "TOTAIS"
        for cell in row:
            # Right-align currency columns (last two)
            if cell.column >= ws.max_column - 1:
                cell.number_format = '#,##0.00'
                cell.alignment = Alignment(horizontal='right')
            else:
                cell.alignment = Alignment(horizontal='center')

            if is_total:
                cell.font = Font(bold=True)
                cell.border = thick_border
                # Ensure background is white for totals even if row is odd
                cell.fill = PatternFill(fill_type=None)
            elif row_idx % 2 != 0:
                cell.fill = PatternFill(start_color=ALT_ROW_GRAY, end_color=ALT_ROW_GRAY, fill_type="solid")

def generate_html_resumo(df):
    html = f"""
    <table style="border-collapse: collapse; width: 100%; font-family: Arial, sans-serif; font-size: 14px;">
        <thead>
            <tr style="background-color: #{LACOSTE_GREEN}; color: white;">
                <th style="padding: 10px;">PRODUTO</th>
                <th style="padding: 10px;">COR</th>
                <th style="padding: 10px;">QUANTIDADE</th>
                <th style="padding: 10px; text-align: right;">PREÇO UNITÁRIO</th>
                <th style="padding: 10px; text-align: right;">SUBTOTAL</th>
            </tr>
        </thead>
        <tbody>
    """
    for i, row in df.iterrows():
        is_total = str(row['PRODUTO']).upper() == 'TOTAIS'
        bg = f"#{ALT_ROW_GRAY}" if i % 2 != 0 and not is_total else "#ffffff"
        weight = "bold" if is_total else "normal"
        border = f"2px solid #{LACOSTE_GREEN}" if is_total else "1px solid #ddd"

        # Format values; handle the empty price unit on total row
        preco_unit = f"{row['PREÇO UNITÁRIO']:,.2f}" if row['PREÇO UNITÁRIO'] and not is_total else ""
        subtotal = f"{row['SUBTOTAL']:,.2f}"

        html += f'<tr style="background-color: {bg}; font-weight: {weight};">'
        html += f'<td style="padding: 8px; border-top: {border}; text-align: center;">{row["PRODUTO"]}</td>'
        html += f'<td style="padding: 8px; border-top: {border}; text-align: center;">{row["COR"]}</td>'
        html += f'<td style="padding: 8px; border-top: {border}; text-align: center;">{row["QUANTIDADE"]}</td>'
        html += f'<td style="padding: 8px; border-top: {border}; text-align: right;">{preco_unit}</td>'
        html += f'<td style="padding: 8px; border-top: {border}; text-align: right;">{subtotal}</td>'
        html += '</tr>'
    return html + "</tbody></table>"

def publish_outputs(out_list):
    """Publishes the outputs all-or-nothing: every file is first copied under a
    '.partial' name, then renamed into place, then the sources are removed. If
    anything fails, partials and any newly created output are removed, so no
    half-published NF is left in Output (and the retry is clean)."""
    targets = [(src, os.path.join(ONEDRIVE_OUTPUT, os.path.basename(src))) for src in out_list]
    created = []
    try:
        for src, dest in targets:
            shutil.copy2(src, dest + '.partial')
        for src, dest in targets:
            existed = os.path.exists(dest)
            os.replace(dest + '.partial', dest)
            if not existed:
                created.append(dest)
    except Exception:
        for _, dest in targets:
            try: os.remove(dest + '.partial')
            except OSError: pass
        for dest in created:
            try: os.remove(dest)
            except OSError: pass
        raise
    for src, _ in targets:
        os.remove(src)

def process_invoice(file, snap, snap_info, status, now):
    """Processes one XML in LOCAL_WORKSPACE. Returns 'ok' | 'defer' | 'quarantine'."""
    xml_path = os.path.join(LOCAL_WORKSPACE, file)
    nf_num = '?'
    temps = []
    try:
        root = ET.parse(xml_path).getroot()
        nf_num, items = parse_invoice(root)
        res = resolve_invoice(items, snap, now)

        if res['outcome'] == 'defer':
            log(f"NF {nf_num} ADIADA: {len(res['pending'])} item(ns) sem resposta confiável do Linx "
                f"({res['pending'][0][1]}); será retentada no próximo ciclo. Snapshot: {snap_info}")
            return 'defer'
        if res['outcome'] == 'quarantine':
            codes = sorted({c for c, _, _ in res['problems']})
            log(f"ERRO NF {nf_num}: não resolvida no Linx ({', '.join(codes)}; {len(res['problems'])} item(ns)).")
            quarantine_failed_file(xml_path, build_diagnostics(file, nf_num, items, res, snap, snap_info, status, now))
            log(f"Arquivo '{file}' movido para {LOCAL_ERRORS} com diagnóstico (.diagnostico.txt); não será mais retentado automaticamente.")
            return 'quarantine'

        raw_data = []
        barcodes = []
        legacy_diffs = 0
        for it, r in zip(items, res['lines']):
            row = r['row']
            ref, color, size = row['produto'], row['cor'], row['label']
            if (ref, color, size) != get_product_parts(it['cProd'], it['xProd']):
                legacy_diffs += 1
            qCom, vUn = it['qCom'], it['vUn']
            raw_data.append({
                'PRODUTO': ref, 'COR': color, 'TAMANHO': size,
                'QUANTIDADE': int(qCom),
                'PREÇO UNITÁRIO': float(vUn.quantize(Decimal('0.01'))),
                'SUBTOTAL': float((vUn * qCom).quantize(Decimal('0.01')))
            })
            barcodes.extend([it['cEAN'] if gtin14(it['cEAN']) else it['cEANTrib']] * int(qCom))

        df_detalhado = pd.DataFrame(raw_data)

        # Totals for Detalhado
        det_totals = pd.DataFrame([{
            'PRODUTO': 'TOTAIS', 'COR': '', 'TAMANHO': '',
            'QUANTIDADE': df_detalhado['QUANTIDADE'].sum(),
            'PREÇO UNITÁRIO': None,
            'SUBTOTAL': df_detalhado['SUBTOTAL'].sum()
        }])
        df_detalhado_full = pd.concat([df_detalhado, det_totals], ignore_index=True)

        # Create RESUMO
        df_resumo = df_detalhado.groupby(['PRODUTO', 'COR'], as_index=False).agg({
            'QUANTIDADE': 'sum',
            'PREÇO UNITÁRIO': 'mean',
            'SUBTOTAL': 'sum'
        })
        res_totals = pd.DataFrame([{
            'PRODUTO': 'TOTAIS', 'COR': '',
            'QUANTIDADE': df_resumo['QUANTIDADE'].sum(),
            'PREÇO UNITÁRIO': None,
            'SUBTOTAL': df_resumo['SUBTOTAL'].sum()
        }])
        df_resumo_full = pd.concat([df_resumo, res_totals], ignore_index=True)

        temp_html = os.path.join(LOCAL_WORKSPACE, f"Tabela_NF_{nf_num}.html")
        temp_xlsx = os.path.join(LOCAL_WORKSPACE, f"Devanlay_NF_{nf_num}.xlsx")
        temp_txt  = os.path.join(LOCAL_WORKSPACE, f"NF_{nf_num}_para_importar.txt")
        temps = [temp_html, temp_xlsx, temp_txt]

        with open(temp_html, 'w', encoding='utf-8') as f: f.write(generate_html_resumo(df_resumo_full))
        with open(temp_txt, 'w') as f: f.write("\n".join(barcodes))

        with pd.ExcelWriter(temp_xlsx, engine='openpyxl') as writer:
            df_detalhado_full.to_excel(writer, index=False, sheet_name='DETALHADO')
            df_resumo_full.to_excel(writer, index=False, sheet_name='RESUMO')

        wb = load_workbook(temp_xlsx)
        format_excel_sheet(wb['DETALHADO'])
        format_excel_sheet(wb['RESUMO'])
        wb.save(temp_xlsx)

        # Move to Output (staged: all-or-nothing)
        out_list = [temp_html, temp_xlsx, temp_txt, xml_path]
        pdf = xml_path.replace('.xml', '.pdf')
        if os.path.exists(pdf): out_list.append(pdf)
        publish_outputs(out_list)
        temps = []

        cls = ', '.join(f"{k}={v}" for k, v in sorted(res['classes'].items()))
        log(f"NF {nf_num} concluída com sucesso. ({len(items)} itens resolvidos pelo Linx; "
            f"divergências vs. parser legado: {legacy_diffs}; cProd: {cls})")
        for i, n in res['notes'][:10]:
            log(f"  nota item {i + 1}: {n}")
        return 'ok'
    except Exception as e:
        log(f"ERRO: {e}")
        for t in temps:
            try:
                if os.path.exists(t): os.remove(t)
            except OSError:
                pass
        try:
            quarantine_failed_file(xml_path)
            log(f"Arquivo '{file}' movido para {LOCAL_ERRORS} para revisão manual (não será mais retentado automaticamente).")
        except Exception as move_err:
            log(f"ERRO ao mover '{file}' com falha para _erros: {move_err}")
        return 'quarantine'

def main():
    log("--- Iniciando Ciclo v5.0 (EAN/Linx: cores de 3 e 4 caracteres) ---")
    os.makedirs(LOCAL_WORKSPACE, exist_ok=True)
    os.makedirs(ONEDRIVE_OUTPUT, exist_ok=True)
    if os.path.exists(ONEDRIVE_INCOMING):
        for f in os.listdir(ONEDRIVE_INCOMING):
            shutil.move(os.path.join(ONEDRIVE_INCOMING, f), os.path.join(LOCAL_WORKSPACE, f))

    xml_files = [f for f in os.listdir(LOCAL_WORKSPACE) if f.endswith('.xml')]
    if not xml_files:
        return
    now = datetime.now(timezone.utc)
    snap, snap_info = load_snapshot()
    status = snapshot_status()
    if snap is None:
        log(f"ATENÇÃO: snapshot Linx indisponível ({snap_info}). NFs serão ADIADAS (não quarentenadas) até o refresh voltar.")
    else:
        age_h = (now - _parse_ts(snap['meta']['generated_at'])).total_seconds() / 3600
        log(f"Snapshot Linx: {snap['meta']['entries_count']} EANs, gerado há {age_h:.1f}h ({snap_info}).")
        if status and not status.get('ok'):
            log(f"ATENÇÃO: o último refresh do snapshot FALHOU em {status.get('at')}: {status.get('error')}")
        if age_h > NEGATIVE_MAX_AGE_H:
            log(f"ATENÇÃO: snapshot com {age_h:.1f}h (> {NEGATIVE_MAX_AGE_H:g}h): NFs com EAN novo/desconhecido serão ADIADAS.")
    for file in xml_files:
        process_invoice(file, snap, snap_info, status, now)

if __name__ == "__main__":
    main()
