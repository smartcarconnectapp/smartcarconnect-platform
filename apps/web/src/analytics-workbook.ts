const mimeType = 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet';
const sheetNamespace = 'http://schemas.openxmlformats.org/spreadsheetml/2006/main';
const officeRelationships = 'http://schemas.openxmlformats.org/officeDocument/2006/relationships';
const packageRelationships = 'http://schemas.openxmlformats.org/package/2006/relationships';
const encoder = new TextEncoder();
export type ExcelCell = string | number | null | undefined;

function escapeXml(value: string): string {
  return value.replace(/[\x00-\x08\x0B\x0C\x0E-\x1F\uFFFE\uFFFF]/g, '')
    .replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;');
}

function columnName(index: number): string {
  let name = '';
  for (let n = index + 1; n > 0; n = Math.floor((n - 1) / 26)) {
    name = String.fromCharCode(65 + (n - 1) % 26) + name;
  }
  return name;
}

function crc32(bytes: Uint8Array): number {
  let crc = 0xffffffff;
  for (const byte of bytes) {
    crc ^= byte;
    for (let bit = 0; bit < 8; bit++) crc = (crc >>> 1) ^ ((crc & 1) ? 0xedb88320 : 0);
  }
  return (crc ^ 0xffffffff) >>> 0;
}

// XLSX uses ZIP packaging. Store these small worksheet parts without compression.
function pack(parts: Record<string, string>): Blob {
  const local: ArrayBuffer[] = [];
  const central: ArrayBuffer[] = [];
  let offset = 0;
  let centralSize = 0;
  for (const [path, xml] of Object.entries(parts)) {
    const name = encoder.encode(path);
    const data = encoder.encode(xml);
    const crc = crc32(data);
    const entry = new ArrayBuffer(30 + name.byteLength + data.byteLength);
    const header = new DataView(entry);
    header.setUint32(0, 0x04034b50, true);
    header.setUint16(4, 20, true);
    header.setUint16(12, 0x21, true); // 1980-01-01, a valid DOS date.
    header.setUint32(14, crc, true);
    header.setUint32(18, data.byteLength, true);
    header.setUint32(22, data.byteLength, true);
    header.setUint16(26, name.byteLength, true);
    new Uint8Array(entry).set(name, 30);
    new Uint8Array(entry).set(data, 30 + name.byteLength);

    const record = new ArrayBuffer(46 + name.byteLength);
    const directory = new DataView(record);
    directory.setUint32(0, 0x02014b50, true);
    directory.setUint16(4, 20, true);
    directory.setUint16(6, 20, true);
    directory.setUint16(14, 0x21, true);
    directory.setUint32(16, crc, true);
    directory.setUint32(20, data.byteLength, true);
    directory.setUint32(24, data.byteLength, true);
    directory.setUint16(28, name.byteLength, true);
    directory.setUint32(42, offset, true);
    new Uint8Array(record).set(name, 46);
    local.push(entry);
    central.push(record);
    offset += entry.byteLength;
    centralSize += record.byteLength;
  }
  const end = new ArrayBuffer(22);
  const footer = new DataView(end);
  footer.setUint32(0, 0x06054b50, true);
  footer.setUint16(8, central.length, true);
  footer.setUint16(10, central.length, true);
  footer.setUint32(12, centralSize, true);
  footer.setUint32(16, offset, true);
  return new Blob([...local, ...central, end], {type: mimeType});
}

// A single native workbook with Thai metadata, frozen headers and numeric cell formats.
const styles = `<styleSheet xmlns="${sheetNamespace}">
<numFmts count="1"><numFmt numFmtId="164" formatCode="#,##0.##########"/></numFmts>
<fonts count="4">
<font><sz val="11"/><name val="Tahoma"/><color rgb="FF163A35"/></font>
<font><b/><sz val="18"/><name val="Tahoma"/><color rgb="FFFFFFFF"/></font>
<font><b/><sz val="12"/><name val="Tahoma"/><color rgb="FF075C4E"/></font>
<font><b/><sz val="11"/><name val="Tahoma"/><color rgb="FFFFFFFF"/></font>
</fonts>
<fills count="5"><fill><patternFill patternType="none"/></fill><fill><patternFill patternType="gray125"/></fill>
<fill><patternFill patternType="solid"><fgColor rgb="FF087F6B"/><bgColor indexed="64"/></patternFill></fill>
<fill><patternFill patternType="solid"><fgColor rgb="FFE2F6F0"/><bgColor indexed="64"/></patternFill></fill>
<fill><patternFill patternType="solid"><fgColor rgb="FFF5FBF9"/><bgColor indexed="64"/></patternFill></fill></fills>
<borders count="2"><border><left/><right/><top/><bottom/><diagonal/></border><border><left/><right/><top/><bottom style="thin"><color rgb="FFD1E8E1"/></bottom><diagonal/></border></borders>
<cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs>
<cellXfs count="10">
<xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/>
<xf numFmtId="0" fontId="1" fillId="2" borderId="0" xfId="0" applyFont="1" applyFill="1" applyAlignment="1"><alignment vertical="center"/></xf>
<xf numFmtId="0" fontId="2" fillId="3" borderId="0" xfId="0" applyFont="1" applyFill="1" applyAlignment="1"><alignment vertical="center" wrapText="1"/></xf>
<xf numFmtId="0" fontId="2" fillId="3" borderId="0" xfId="0" applyFont="1" applyFill="1" applyAlignment="1"><alignment vertical="center" wrapText="1"/></xf>
<xf numFmtId="0" fontId="0" fillId="4" borderId="0" xfId="0" applyFill="1" applyAlignment="1"><alignment vertical="center" wrapText="1"/></xf>
<xf numFmtId="0" fontId="3" fillId="2" borderId="0" xfId="0" applyFont="1" applyFill="1" applyAlignment="1"><alignment vertical="center" wrapText="1"/></xf>
<xf numFmtId="0" fontId="0" fillId="4" borderId="1" xfId="0" applyFill="1" applyBorder="1" applyAlignment="1"><alignment vertical="center" wrapText="1"/></xf>
<xf numFmtId="4" fontId="0" fillId="4" borderId="1" xfId="0" applyNumberFormat="1" applyFill="1" applyBorder="1" applyAlignment="1"><alignment horizontal="right" vertical="center"/></xf>
<xf numFmtId="3" fontId="0" fillId="4" borderId="1" xfId="0" applyNumberFormat="1" applyFill="1" applyBorder="1" applyAlignment="1"><alignment horizontal="right" vertical="center"/></xf>
<xf numFmtId="164" fontId="0" fillId="4" borderId="1" xfId="0" applyNumberFormat="1" applyFill="1" applyBorder="1" applyAlignment="1"><alignment horizontal="right" vertical="center"/></xf>
</cellXfs><cellStyles count="1"><cellStyle name="Normal" xfId="0" builtinId="0"/></cellStyles></styleSheet>`;

function cellStyle(row: readonly ExcelCell[], i: number, j: number): number {
  if (i === 0) return 1;
  if (i === 1 || i === 4) return 2;
  if (i === 2 || i === 3) return j % 2 === 0 ? 3 : 4;
  if (i === 5) return 5;
  if (typeof row[j] !== 'number') return 6;
  if (j === 4 || row[2] === 'กม.' || row[2] === 'ครั้ง') return 8;
  if (row[0] === 'ปริมาณซื้อ') return 9;
  return 7;
}

export function createAnalyticsWorkbook(rows: readonly (readonly ExcelCell[])[]): Blob {
  const sheetData = rows.map((row, i) => {
    const cells = Array.from({length:7}, (_, j) => {
      const value = row[j], ref = columnName(j) + (i + 1), style = cellStyle(row,i,j);
      if (value == null || value === '') return `<c r="${ref}" s="${style}"/>`;
      if (typeof value === 'number' && Number.isFinite(value)) return `<c r="${ref}" s="${style}"><v>${value}</v></c>`;
      // Explicit text cells: even user labels starting with "=" are never formulas.
      return `<c r="${ref}" s="${style}" t="inlineStr"><is><t xml:space="preserve">${escapeXml(String(value))}</t></is></c>`;
    }).join('');
    const height = i===0?34:i===1?26:i===4?30:i===5?28:i<5?32:36;
    return `<row r="${i + 1}" ht="${height}" customHeight="1">${cells}</row>`;
  }).join('');
  const widths=[35,33,20,26,52,29,29];
  const cols=widths.map((width,i)=>`<col min="${i+1}" max="${i+1}" width="${width}" customWidth="1"/>`).join('');
  return pack({
    '[Content_Types].xml': '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/><Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/><Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/></Types>',
    '_rels/.rels': `<Relationships xmlns="${packageRelationships}"><Relationship Id="rId1" Type="${officeRelationships}/officeDocument" Target="xl/workbook.xml"/></Relationships>`,
    'xl/workbook.xml': `<workbook xmlns="${sheetNamespace}" xmlns:r="${officeRelationships}"><sheets><sheet name="วิเคราะห์ค่าใช้จ่าย" sheetId="1" r:id="rId1"/></sheets></workbook>`,
    'xl/_rels/workbook.xml.rels': `<Relationships xmlns="${packageRelationships}"><Relationship Id="rId1" Type="${officeRelationships}/worksheet" Target="worksheets/sheet1.xml"/><Relationship Id="rId2" Type="${officeRelationships}/styles" Target="styles.xml"/></Relationships>`,
    'xl/styles.xml': styles,
    'xl/worksheets/sheet1.xml': `<worksheet xmlns="${sheetNamespace}"><dimension ref="A1:G${rows.length}"/><sheetViews><sheetView workbookViewId="0" showGridLines="0"><pane ySplit="6" topLeftCell="A7" activePane="bottomLeft" state="frozen"/><selection pane="bottomLeft" activeCell="A7" sqref="A7"/></sheetView></sheetViews><sheetFormatPr defaultRowHeight="18"/><cols>${cols}</cols><sheetData>${sheetData}</sheetData><autoFilter ref="A6:G${rows.length}"/><mergeCells count="3"><mergeCell ref="A1:G1"/><mergeCell ref="A2:G2"/><mergeCell ref="A5:G5"/></mergeCells></worksheet>`,
  });
}
