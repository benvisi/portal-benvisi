import os
import shutil
import pandas as pd
import xml.etree.ElementTree as ET
from decimal import Decimal
from openpyxl import load_workbook
from openpyxl.styles import Font, PatternFill, Alignment, Border, Side
from datetime import datetime

# --- CONFIGURATION ---
ONEDRIVE_INCOMING = r'C:\Users\benvi\OneDrive - Benvisi Comercio de Confeccoes Ltda\Benvisi_Automation\Incoming'
ONEDRIVE_OUTPUT   = r'C:\Users\benvi\OneDrive - Benvisi Comercio de Confeccoes Ltda\Benvisi_Automation\Output'
LOCAL_WORKSPACE   = r'C:\Benvisi_Automation\Input'
LOCAL_ERRORS      = os.path.join(LOCAL_WORKSPACE, '_erros')
LOCAL_LOG         = r'C:\Benvisi_Automation\Logs\automation_log.txt'

LACOSTE_GREEN = "004526"
ALT_ROW_GRAY  = "F2F2F2"

def log(message):
    timestamp = datetime.now().strftime("%Y-%m-%d %H:%M:%S")
    os.makedirs(os.path.dirname(LOCAL_LOG), exist_ok=True)
    with open(LOCAL_LOG, "a", encoding='utf-8') as f:
        f.write(f"[{timestamp}] {message}\n")
    print(message)

def quarantine_failed_file(xml_path):
    """Moves a file that failed to parse (plus its matching PDF, if any) into
    LOCAL_ERRORS so it stops being picked up and re-attempted on every future
    run. Without this, a single bad XML gets retried and re-logged forever."""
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

    _move_one(xml_path)
    _move_one(xml_path.replace('.xml', '.pdf'))

def get_product_parts(cProd, xProd=""):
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

def main():
    log("--- Iniciando Ciclo v4.9 (Novos produtos junior e calçados enfant) ---")
    if os.path.exists(ONEDRIVE_INCOMING):
        for f in os.listdir(ONEDRIVE_INCOMING):
            shutil.move(os.path.join(ONEDRIVE_INCOMING, f), os.path.join(LOCAL_WORKSPACE, f))

    xml_files = [f for f in os.listdir(LOCAL_WORKSPACE) if f.endswith('.xml')]
    for file in xml_files:
        xml_path = os.path.join(LOCAL_WORKSPACE, file)
        try:
            ns = {'nfe': 'http://www.portalfiscal.inf.br/nfe'}
            root = ET.parse(xml_path).getroot()
            nf_num = root.find('.//nfe:ide/nfe:nNF', ns).text

            raw_data = []
            barcodes = []
            for det in root.findall('.//nfe:det', ns):
                prod = det.find('nfe:prod', ns)
                cProd = prod.find('nfe:cProd', ns).text
                xProd_element = prod.find('nfe:xProd', ns)
                xProd = xProd_element.text if xProd_element is not None else ''
                cEAN = prod.find('nfe:cEAN', ns).text
                qCom = Decimal(prod.find('nfe:qCom', ns).text)
                vUn = Decimal(prod.find('nfe:vUnCom', ns).text)

                ref, color, size = get_product_parts(cProd, xProd)
                raw_data.append({
                    'PRODUTO': ref, 'COR': color, 'TAMANHO': size,
                    'QUANTIDADE': int(qCom),
                    'PREÇO UNITÁRIO': float(vUn.quantize(Decimal('0.01'))),
                    'SUBTOTAL': float((vUn * qCom).quantize(Decimal('0.01')))
                })
                barcodes.extend([cEAN] * int(qCom))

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

            with open(temp_html, 'w', encoding='utf-8') as f: f.write(generate_html_resumo(df_resumo_full))
            with open(temp_txt, 'w') as f: f.write("\n".join(barcodes))

            with pd.ExcelWriter(temp_xlsx, engine='openpyxl') as writer:
                df_detalhado_full.to_excel(writer, index=False, sheet_name='DETALHADO')
                df_resumo_full.to_excel(writer, index=False, sheet_name='RESUMO')

            wb = load_workbook(temp_xlsx)
            format_excel_sheet(wb['DETALHADO'])
            format_excel_sheet(wb['RESUMO'])
            wb.save(temp_xlsx)

            # Move to Output
            out_list = [temp_html, temp_xlsx, temp_txt, xml_path]
            pdf = xml_path.replace('.xml', '.pdf')
            if os.path.exists(pdf): out_list.append(pdf)
            for f_path in out_list:
                shutil.move(f_path, os.path.join(ONEDRIVE_OUTPUT, os.path.basename(f_path)))

            log(f"NF {nf_num} concluída com sucesso.")
        except Exception as e:
            log(f"ERRO: {e}")
            try:
                quarantine_failed_file(xml_path)
                log(f"Arquivo '{file}' movido para {LOCAL_ERRORS} para revisão manual (não será mais retentado automaticamente).")
            except Exception as move_err:
                log(f"ERRO ao mover '{file}' com falha para _erros: {move_err}")

if __name__ == "__main__":
    main()
