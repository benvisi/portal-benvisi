"""Run with the production runtime:  C:\\Benvisi_Automation\\Python_Engine\\python.exe -m unittest discover -s tests -v
(cwd = scripts/nfe-automation). Everything runs in temp sandboxes; nothing touches production folders."""
import importlib.util, json, os, shutil, subprocess, sys, tempfile, unittest
from datetime import datetime, timedelta, timezone
sys.dont_write_bytecode = True
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import nfe_builder as B
from openpyxl import load_workbook

SCRIPT = os.path.join(HERE, '..', 'process_nf.py')
spec = importlib.util.spec_from_file_location('process_nf', SCRIPT)
nf = importlib.util.module_from_spec(spec); spec.loader.exec_module(nf)
NOW = datetime.now(timezone.utc)

def resolve(items, snap, now=NOW):
    return nf.resolve_invoice(items, snap, now)

class Resolution(unittest.TestCase):
    def setUp(self):
        self.d = tempfile.mkdtemp(); self.addCleanup(shutil.rmtree, self.d, True)
        self.snap = B.make_snapshot(self.d)

    def one(self, it, snap=None, now=NOW):
        r = resolve([it], snap if snap is not None else self.snap, now)
        return r

    def test_four_character_colors(self):
        for ean, ref, cor, size in [(B.DB4Z_32, 'AE965-23', 'DB4Z', '32'), (B.DCFH_XSS, 'AG734-23', 'DCFH', 'XS/S'),
                                    (B.DCDL_32, 'AF026-23', 'DCDL', '32')]:
            r = self.one(B.item('X' * 12 + cor + size, ean))
            self.assertEqual(r['outcome'], 'ok')
            row = r['lines'][0]['row']
            self.assertEqual((row['produto'], row['cor'], row['label']), (ref, cor, size))
            self.assertEqual(len(row['cor']), 4)

    def test_three_character_color_still_works(self):
        r = self.one(B.item('TH282723TTV3', B.TTV_3))
        row = r['lines'][0]['row']
        self.assertEqual((row['produto'], row['cor'], row['label']), ('TH2827-23', 'TTV', '3'))
        self.assertEqual(r['lines'][0]['cprod_class'], 'MATCH')

    def test_trailing_comma_sizes_are_stripped(self):
        self.assertEqual(self.one(B.item('43CUC0006BG310,', B.COMMA_10))['lines'][0]['row']['label'], '10')
        self.assertEqual(self.one(B.item('43CUC0006BG310,5,', B.COMMA_105))['lines'][0]['row']['label'], '10,5')

    def test_leading_zero_ean_kept_as_string_and_upc_variant_resolves(self):
        r = self.one(B.item('TJ0850132' + '8A', B.ZERO_8A))
        self.assertEqual(r['lines'][0]['row']['ean'], '0199016033956')       # never an int
        r2 = self.one(B.item('TJ08501328A', '199016033956'))                  # 12-digit spelling of the same GTIN
        self.assertEqual(r2['outcome'], 'ok')
        self.assertEqual(nf.gtin14('0199016033956'), '00199016033956')
        self.assertIsNone(nf.gtin14('SEM GTIN')); self.assertIsNone(nf.gtin14('')); self.assertIsNone(nf.gtin14('1234'))

    def test_sem_gtin_is_quarantined(self):
        r = self.one(B.item('SUPORTE1', 'SEM GTIN'))
        self.assertEqual(r['outcome'], 'quarantine'); self.assertEqual(r['problems'][0][0], 'SEM_GTIN')

    def test_cean_invalid_but_ceantrib_valid_is_used(self):
        r = self.one(B.item('X', 'SEM GTIN', ean_trib=B.DB4Z_32))
        self.assertEqual(r['outcome'], 'ok'); self.assertIn('cEANTrib', r['notes'][0][1])

    def test_cean_ceantrib_disagreement(self):
        r = self.one(B.item('X', B.DB4Z_32, ean_trib=B.DCFH_34))
        self.assertEqual(r['outcome'], 'quarantine'); self.assertEqual(r['problems'][0][0], 'CEAN_DIVERGE_CEANTRIB')
        r = self.one(B.item('X', B.ZERO_8A, ean_trib='199016033956'))   # same GTIN spelled differently -> fine
        self.assertEqual(r['outcome'], 'ok')

    def test_not_found_fresh_is_quarantined_but_stale_or_unqueried_is_deferred(self):
        k = nf.gtin14(B.UNKNOWN_EAN)
        snap = B.make_snapshot(self.d, not_found=[k])
        r = self.one(B.item('X', B.UNKNOWN_EAN), snap)
        self.assertEqual((r['outcome'], r['problems'][0][0]), ('quarantine', 'EAN_NAO_ENCONTRADO'))
        r = self.one(B.item('X', B.UNKNOWN_EAN), snap, NOW + timedelta(hours=nf.NEGATIVE_MAX_AGE_H + 1))
        self.assertEqual(r['outcome'], 'defer')                        # answer too old: cannot trust the "absent"
        r = self.one(B.item('X', B.UNKNOWN_EAN), self.snap)             # never queried
        self.assertEqual(r['outcome'], 'defer')

    def test_conflict_and_inactive_are_quarantined(self):
        def mut(s):
            k = nf.gtin14(B.DB4Z_32); row = s['entries'][k]['rows'][0]
            s['entries'][k] = {'status': 'conflict', 'verified_at': row and s['entries'][k]['verified_at'],
                               'rows': [row, dict(row, ean=B.DB4Z_32, cor='DCFH')]}      # synthetic conflict
        snap = B.make_snapshot(self.d, mutate=mut)
        r = self.one(B.item('X', B.DB4Z_32), snap)
        self.assertEqual((r['outcome'], r['problems'][0][0]), ('quarantine', 'EAN_CONFLITANTE_NO_LINX'))
        r = self.one(B.item('X', B.INACTIVE), self.snap)
        self.assertEqual((r['outcome'], r['problems'][0][0]), ('quarantine', 'EAN_INATIVO_NO_LINX'))

    def test_stale_snapshot_policy(self):
        warn = B.make_snapshot(self.d, age_hours=nf.POSITIVE_WARN_AGE_H + 2)
        r = self.one(B.item('X', B.DB4Z_32), warn)
        self.assertEqual(r['outcome'], 'ok'); self.assertTrue(any('snapshot' in n for _, n in r['notes']))
        old = B.make_snapshot(self.d, age_hours=nf.POSITIVE_MAX_AGE_H + 5)
        self.assertEqual(self.one(B.item('X', B.DB4Z_32), old)['outcome'], 'defer')

    def test_no_snapshot_defers(self):
        r = nf.resolve_invoice([B.item('X', B.DB4Z_32)], None, NOW)
        self.assertEqual(r['outcome'], 'defer')

    def test_all_or_nothing_mixed_invoice(self):
        r = resolve([B.item('A', B.DB4Z_32), B.item('B', 'SEM GTIN'), B.item('C', B.UNKNOWN_EAN)], self.snap)
        self.assertEqual(r['outcome'], 'quarantine')       # a permanent problem wins over a pending one

    def test_cprod_classification(self):
        row = self.snap['entries'][nf.gtin14(B.DB4Z_32)]['rows'][0]
        self.assertEqual(nf.classify_cprod('AE96523DB4Z32', B.DB4Z_32, row), 'MATCH')
        self.assertEqual(nf.classify_cprod(B.DB4Z_32, B.DB4Z_32, row), 'EAN_AS_CPROD')
        self.assertEqual(nf.classify_cprod('AE965-23DB4Z0032', B.DB4Z_32, row), 'FORMAT_DIFF')
        self.assertEqual(nf.classify_cprod('4501002', B.DB4Z_32, row), 'UNRELATED')

class SnapshotLoading(unittest.TestCase):
    def setUp(self):
        self.d = tempfile.mkdtemp(); self.addCleanup(shutil.rmtree, self.d, True)

    def test_missing(self):
        s, info = nf.load_snapshot(self.d); self.assertIsNone(s); self.assertIn('ausente', info)

    def test_corrupt_current_falls_back_to_last_good(self):
        B.make_snapshot(self.d)
        shutil.copy(os.path.join(self.d, nf.SNAPSHOT_FILE), os.path.join(self.d, nf.SNAPSHOT_LKG_FILE))
        open(os.path.join(self.d, nf.SNAPSHOT_FILE), 'w').write('{"meta": ')      # truncated write
        s, info = nf.load_snapshot(self.d)
        self.assertIsNotNone(s); self.assertEqual(s['_source'], 'last-good'); self.assertIn('ilegível', info)

    def test_both_corrupt(self):
        for n in (nf.SNAPSHOT_FILE, nf.SNAPSHOT_LKG_FILE): open(os.path.join(self.d, n), 'w').write('nope')
        self.assertIsNone(nf.load_snapshot(self.d)[0])

    def test_count_mismatch_rejected(self):
        B.make_snapshot(self.d, mutate=lambda s: s['meta'].__setitem__('entries_count', 999) )
        # make_snapshot recomputes counts; corrupt after writing
        p = os.path.join(self.d, nf.SNAPSHOT_FILE); s = json.load(open(p)); s['meta']['entries_count'] = 999; json.dump(s, open(p, 'w'))
        self.assertIsNone(nf.load_snapshot(self.d)[0])

class EndToEnd(unittest.TestCase):
    """Runs the real script (subprocess, same interpreter) against a sandbox."""
    def setUp(self):
        self.root = tempfile.mkdtemp(); self.addCleanup(shutil.rmtree, self.root, True)
        self.inc, self.out, self.ws = [os.path.join(self.root, x) for x in ('Incoming', 'Output', 'Input')]
        self.snapdir = os.path.join(self.root, 'snap'); self.log = os.path.join(self.root, 'Logs', 'log.txt')
        for p in (self.inc, self.out, self.ws): os.makedirs(p)
        B.make_snapshot(self.snapdir)

    def run_script(self, **extra):
        env = dict(os.environ, NFE_INCOMING=self.inc, NFE_OUTPUT=self.out, NFE_WORKSPACE=self.ws,
                   NFE_LOG=self.log, NFE_SNAPSHOT_DIR=self.snapdir, PYTHONDONTWRITEBYTECODE='1', PYTHONIOENCODING='utf-8', **extra)
        p = subprocess.run([sys.executable, '-B', SCRIPT], env=env, capture_output=True, text=True, encoding='utf-8')
        self.assertEqual(p.returncode, 0, p.stderr)
        return p.stdout

    def drop(self, name, items, pdf=True, cnpj='08229030002553'):
        with open(os.path.join(self.inc, name + '.xml'), 'w', encoding='utf-8') as f: f.write(B.build_xml(name, items, cnpj))
        if pdf:
            with open(os.path.join(self.inc, name + '.pdf'), 'wb') as f: f.write(b'%PDF-1.4 synthetic')

    def listing(self, d): return sorted(f for f in os.listdir(d) if os.path.isfile(os.path.join(d, f)))

    def test_four_char_invoice_end_to_end(self):
        self.drop('900001', [B.item('AE96523DB4Z32', B.DB4Z_32, qty=2, price='150.50'), B.item('AE96523DB4Z34', B.DB4Z_34, qty=3, price='150.50'),
                             B.item('AG75423DCFH36', B.DCFH_36, qty=1, price='200.00'), B.item('TH282723TTV3', B.TTV_3, qty=4, price='99.90'),
                             B.item('TJ08501328A', B.ZERO_8A, qty=1, price='10.00')])
        self.run_script()
        self.assertEqual(self.listing(self.out), ['Devanlay_NF_900001.xlsx', 'NF_900001_para_importar.txt', 'Tabela_NF_900001.html', '900001.pdf', '900001.xml'][:0] or
                         sorted(['Devanlay_NF_900001.xlsx', 'NF_900001_para_importar.txt', 'Tabela_NF_900001.html', '900001.pdf', '900001.xml']))
        self.assertEqual(self.listing(self.inc), []); self.assertEqual(self.listing(self.ws), [])
        codes = open(os.path.join(self.out, 'NF_900001_para_importar.txt')).read().split('\n')
        self.assertEqual(len(codes), 2 + 3 + 1 + 4 + 1)                                  # one line per unit
        self.assertEqual(codes.count(B.DB4Z_32), 2); self.assertIn(B.ZERO_8A, codes)      # leading zero preserved
        wb = load_workbook(os.path.join(self.out, 'Devanlay_NF_900001.xlsx'))
        det = [[c.value for c in r] for r in wb['DETALHADO'].iter_rows(min_row=1)]
        self.assertEqual(det[0], ['PRODUTO', 'COR', 'TAMANHO', 'QUANTIDADE', 'PREÇO UNITÁRIO', 'SUBTOTAL'])
        self.assertEqual(det[1][:4], ['AE965-23', 'DB4Z', '32', 2]); self.assertEqual(det[3][:3], ['AG754-23', 'DCFH', '36'])
        tot = det[-1]; self.assertEqual(tot[0], 'TOTAIS'); self.assertEqual(tot[3], 11)
        self.assertAlmostEqual(tot[5], 2*150.5 + 3*150.5 + 200 + 4*99.9 + 10, places=2)
        res = [[c.value for c in r] for r in wb['RESUMO'].iter_rows(min_row=2)]
        self.assertIn(['AE965-23', 'DB4Z', 5, 150.5, 752.5], res)                        # grouped by PRODUTO+COR
        self.assertIn('DB4Z', open(os.path.join(self.out, 'Tabela_NF_900001.html'), encoding='utf-8').read())
        self.assertIn('concluída com sucesso', open(self.log, encoding='utf-8').read())

    def test_unresolved_invoice_is_quarantined_with_diagnostics_and_no_outputs(self):
        self.drop('900002', [B.item('A', B.DB4Z_32), B.item('SUPORTE', 'SEM GTIN')])
        self.run_script()
        self.assertEqual(self.listing(self.out), [])
        err = os.path.join(self.ws, '_erros')
        self.assertEqual(self.listing(err), ['900002.pdf', '900002.xml', '900002.xml.diagnostico.txt'])
        d = open(os.path.join(err, '900002.xml.diagnostico.txt'), encoding='utf-8').read()
        self.assertIn('SEM_GTIN', d); self.assertIn('COMO REPROCESSAR', d); self.assertNotIn('password', d.lower())
        self.assertEqual(self.listing(self.ws), [])           # not retried automatically
        self.run_script(); self.assertEqual(self.listing(self.out), [])

    def test_deferred_invoice_stays_put_and_is_retried_without_duplicates(self):
        self.drop('900003', [B.item('A', B.UNKNOWN_EAN)])                         # EAN never queried -> defer
        out1 = self.run_script()
        self.assertIn('ADIADA', out1)
        self.assertEqual(self.listing(self.out), []); self.assertEqual(self.listing(self.ws), ['900003.pdf', '900003.xml'])
        self.assertFalse(os.path.exists(os.path.join(self.ws, '_erros')))
        self.run_script(); self.assertEqual(self.listing(self.out), [])           # still deferred, still no outputs
        # snapshot refresh now knows the EAN (reuse a genuine row under the new key)
        def mut(s):
            s['entries'][nf.gtin14(B.UNKNOWN_EAN)] = s['entries'][nf.gtin14(B.DB4Z_32)]
        B.make_snapshot(self.snapdir, mutate=mut)
        self.run_script()
        self.assertEqual(self.listing(self.out), sorted(['Devanlay_NF_900003.xlsx', 'NF_900003_para_importar.txt', 'Tabela_NF_900003.html', '900003.pdf', '900003.xml']))
        self.assertEqual(self.listing(self.ws), [])
        self.assertEqual(open(self.log, encoding='utf-8').read().count('NF 900003 concluída'), 1)

    def test_missing_snapshot_defers_not_quarantines(self):
        shutil.rmtree(self.snapdir)
        self.drop('900004', [B.item('A', B.DB4Z_32)])
        out = self.run_script()
        self.assertIn('snapshot Linx indisponível', out)
        self.assertEqual(self.listing(self.ws), ['900004.pdf', '900004.xml']); self.assertEqual(self.listing(self.out), [])

    def test_refresh_failure_status_is_reported(self):
        json.dump({'ok': False, 'at': '2026-12-11T10:00:00Z', 'error': 'connect ETIMEDOUT'}, open(os.path.join(self.snapdir, nf.SNAPSHOT_STATUS), 'w'))
        self.drop('900005', [B.item('A', B.DB4Z_32)])
        out = self.run_script()
        self.assertIn('FALHOU', out); self.assertIn('concluída', out)     # fresh enough data is still usable

    def test_malformed_xml_is_quarantined_like_before(self):
        with open(os.path.join(self.inc, 'bad.xml'), 'w') as f: f.write('not xml')
        self.run_script()
        self.assertEqual(self.listing(os.path.join(self.ws, '_erros')), ['bad.xml']); self.assertEqual(self.listing(self.out), [])

    def test_publish_failure_leaves_no_partial_output_and_no_temp_files(self):
        self.drop('900006', [B.item('A', B.DB4Z_32)], pdf=False)
        os.makedirs(os.path.join(self.out, 'Devanlay_NF_900006.xlsx'))      # a directory squats on one target -> publish must fail midway
        self.run_script()
        self.assertEqual(sorted(os.listdir(self.out)), ['Devanlay_NF_900006.xlsx'])   # html published earlier was rolled back, no .partial left
        self.assertEqual([f for f in self.listing(self.ws) if f.startswith(('Tabela', 'Devanlay', 'NF_'))], [])
        self.assertEqual(self.listing(os.path.join(self.ws, '_erros')), ['900006.xml'])

    def test_cprod_unrelated_policy(self):
        self.drop('900007', [B.item('4501002', B.DB4Z_32, xProd='PERFUME')])
        self.run_script()
        self.assertIn('Devanlay_NF_900007.xlsx', self.listing(self.out))       # default: warn, Linx is authoritative
        self.drop('900008', [B.item('4501002', B.DB4Z_32, xProd='PERFUME')])
        self.run_script(NFE_CPROD_UNRELATED='quarantine')
        self.assertIn('900008.xml.diagnostico.txt', self.listing(os.path.join(self.ws, '_erros')))

    # ---- legacy (non-merchandise) suppliers -------------------------------------------------
    OLVER = '47184601000165'

    def test_legacy_supplier_sem_gtin_processed_like_v49_even_without_snapshot(self):
        shutil.rmtree(self.snapdir)
        self.drop('900010', [B.item('000002341', 'SEM GTIN', qty=2, price='10.00', xProd='SUPORTES'), B.item('000004973', 'SEM GTIN', qty=1, price='5.00')], cnpj=self.OLVER)
        self.run_script()
        self.assertIn('Devanlay_NF_900010.xlsx', self.listing(self.out))
        self.assertEqual(open(os.path.join(self.out, 'NF_900010_para_importar.txt')).read(), 'SEM GTIN\nSEM GTIN\nSEM GTIN')
        det = [[c.value for c in r] for r in load_workbook(os.path.join(self.out, 'Devanlay_NF_900010.xlsx'))['DETALHADO'].iter_rows(min_row=2)]
        self.assertEqual([c or '' for c in det[0][:3]], list(nf.get_product_parts('000002341', 'SUPORTES')))   # legacy parser (openpyxl reads '' back as None)
        self.assertIn('fornecedor legado', open(self.log, encoding='utf-8').read())

    def test_legacy_fallback_is_not_enabled_for_merchandise_suppliers(self):
        self.drop('900011', [B.item('000002341', 'SEM GTIN')])             # Devanlay-like CNPJ
        self.run_script()
        self.assertEqual(self.listing(self.out), []); self.assertIn('900011.xml.diagnostico.txt', self.listing(os.path.join(self.ws, '_erros')))
        self.drop('900012', [B.item('000002341', 'SEM GTIN')], cnpj='00000000000000')
        self.run_script(NFE_LEGACY_SUPPLIER_CNPJS='00000000000000')         # configurable
        self.assertIn('Devanlay_NF_900012.xlsx', self.listing(self.out))

    # ---- invoices that arrive before Linx registration ---------------------------------------
    def state(self):
        p = os.path.join(self.ws, '_estado', 'adiadas.json')
        return json.load(open(p, encoding='utf-8')) if os.path.exists(p) else {}

    def absent_snapshot(self, ean=B.UNKNOWN_EAN, age_hours=0):
        B.make_snapshot(self.snapdir, not_found=[nf.gtin14(ean)], age_hours=age_hours)

    def test_missing_ean_is_deferred_then_quarantined_after_max_without_resetting_timer(self):
        self.absent_snapshot()
        self.drop('900020', [B.item('A', B.DB4Z_32), B.item('NOVO', B.UNKNOWN_EAN)])
        out = self.run_script()
        self.assertIn('ADIADA', out); self.assertIn('restam', out)
        self.assertEqual(self.listing(self.out), []); self.assertEqual(self.listing(self.ws), ['900020.pdf', '900020.xml'])
        st = self.state(); self.assertEqual(len(st), 1); first = list(st.values())[0]['first_deferred_at']
        self.absent_snapshot()                                                 # a refresh: fresh "still absent" answer
        self.run_script()
        st = self.state(); v = list(st.values())[0]
        self.assertEqual(v['first_deferred_at'], first)                       # timer NOT reset by the retry
        # pretend the first deferral was 25 h ago
        v['first_deferred_at'] = B.iso(NOW - timedelta(hours=25))
        json.dump(st, open(os.path.join(self.ws, '_estado', 'adiadas.json'), 'w'))
        self.absent_snapshot()
        self.run_script()
        err = os.path.join(self.ws, '_erros')
        self.assertEqual(self.listing(err), ['900020.pdf', '900020.xml', '900020.xml.diagnostico.txt'])
        d = open(os.path.join(err, '900020.xml.diagnostico.txt'), encoding='utf-8').read()
        self.assertIn('EAN_NAO_ENCONTRADO', d); self.assertIn('limite 24h', d)
        self.assertEqual(self.state(), {}); self.assertEqual(self.listing(self.out), [])

    def test_deferred_missing_ean_published_once_when_linx_registers_it(self):
        self.absent_snapshot()
        self.drop('900021', [B.item('NOVO', B.UNKNOWN_EAN)])
        self.run_script(); self.assertEqual(self.listing(self.out), [])
        B.make_snapshot(self.snapdir, mutate=lambda s: s['entries'].__setitem__(nf.gtin14(B.UNKNOWN_EAN), s['entries'][nf.gtin14(B.DB4Z_32)]))
        self.run_script(); self.run_script()
        self.assertEqual(sorted(f for f in self.listing(self.out) if f.endswith('.xlsx')), ['Devanlay_NF_900021.xlsx'])
        self.assertEqual(open(self.log, encoding='utf-8').read().count('NF 900021 concluída'), 1)
        self.assertEqual(self.state(), {})

    def test_stale_negative_answer_never_quarantines_it_keeps_deferring(self):
        self.absent_snapshot(age_hours=10)                                     # refresh stopped 10 h ago
        self.drop('900022', [B.item('NOVO', B.UNKNOWN_EAN)])
        self.run_script()
        st = self.state(); k = list(st)[0]
        st[k]['first_deferred_at'] = B.iso(NOW - timedelta(hours=30))          # beyond the 24 h limit
        json.dump(st, open(os.path.join(self.ws, '_estado', 'adiadas.json'), 'w'))
        out = self.run_script()
        self.assertEqual(self.listing(self.ws), ['900022.pdf', '900022.xml'])  # still waiting: no FRESH lookup to justify quarantine
        self.assertIn('Verifique o refresh', out)

    def test_ambiguity_is_never_deferred(self):
        self.absent_snapshot()
        self.drop('900023', [B.item('NOVO', B.UNKNOWN_EAN), B.item('X', 'SEM GTIN')])
        self.run_script()
        self.assertIn('900023.xml.diagnostico.txt', self.listing(os.path.join(self.ws, '_erros')))
        self.assertEqual(self.state(), {})
        self.drop('900024', [B.item('X', B.INACTIVE)])
        self.run_script()
        self.assertIn('900024.xml.diagnostico.txt', self.listing(os.path.join(self.ws, '_erros')))

    def test_output_generation_is_independent_of_scheduling_and_folders(self):
        d = tempfile.mkdtemp(); self.addCleanup(shutil.rmtree, d, True)
        raw = [nf._raw_line(B.item('A', B.DB4Z_32, qty=2, price='10.00') | {'qCom': nf.Decimal('2'), 'vUn': nf.Decimal('10.00')}, 'AE965-23', 'DB4Z', '32')]
        paths = nf.build_outputs('777', raw, [B.DB4Z_32] * 2, d)
        self.assertEqual(sorted(os.path.basename(p) for p in paths), ['Devanlay_NF_777.xlsx', 'NF_777_para_importar.txt', 'Tabela_NF_777.html'])

if __name__ == '__main__':
    unittest.main()
