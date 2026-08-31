#!/usr/bin/env node
/**
 * สร้างไฟล์ Word (.docx) ของร่างขอบเขตของงาน จากไฟล์ Markdown ต้นฉบับ
 *
 * ใช้:  node tools/docx/build_tor_docx.js <input.md> <output.docx>
 *
 * รูปแบบเอกสารเป็นไปตามระเบียบงานสารบรรณ ใช้ฟอนต์ TH Sarabun New ขนาด 16 พอยต์
 * กระดาษ A4 พร้อมสารบัญอัตโนมัติ เลขหน้า และตารางที่กำหนดความกว้างคอลัมน์ถูกต้อง
 */
const fs = require('fs');
const path = require('path');
const D = require(path.join(
  '/tmp/claude-0/-home-user-TOR/9ba04b40-6146-567d-b17f-8d00d245a4e6/scratchpad',
  'node_modules', 'docx'));

const FONT = 'TH Sarabun New';
const SZ = 32;          // 16pt (half-points)
const SZ_H1 = 40;       // 20pt
const SZ_H2 = 36;       // 18pt
const SZ_H3 = 32;       // 16pt
const SZ_TBL = 28;      // 14pt in tables
const PAGE_W = 11906;   // A4 width in DXA
const MARGIN_X = 1134;  // 2 cm
const MARGIN_Y = 1440;  // 2.54 cm
const USABLE = PAGE_W - MARGIN_X * 2;   // 9638

const [, , INPUT, OUTPUT] = process.argv;
if (!INPUT || !OUTPUT) {
  console.error('ใช้: node build_tor_docx.js <input.md> <output.docx>');
  process.exit(1);
}

/** แปลงข้อความที่มี **ตัวหนา** เป็นชุด TextRun */
function runs(text, opts = {}) {
  const size = opts.size || SZ;
  const baseBold = !!opts.bold;
  const italics = !!opts.italics;
  const color = opts.color;
  const out = [];
  // ตัดเครื่องหมาย markdown ที่ไม่ต้องการออกก่อน
  let t = text
    .replace(/`([^`]*)`/g, '$1')
    .replace(/\[([^\]]*)\]\([^)]*\)/g, '$1')   // ลิงก์ -> ข้อความ
    .replace(/<br\s*\/?>/gi, ' ');
  const parts = t.split(/(\*\*[^*]+\*\*)/g);
  for (const p of parts) {
    if (!p) continue;
    const m = p.match(/^\*\*([^*]+)\*\*$/);
    out.push(new D.TextRun({
      text: m ? m[1] : p,
      bold: m ? true : baseBold,
      italics,
      color,
      font: FONT,
      size,
    }));
  }
  if (out.length === 0) out.push(new D.TextRun({ text: '', font: FONT, size }));
  return out;
}

function para(text, opts = {}) {
  return new D.Paragraph({
    children: runs(text, opts),
    spacing: { after: opts.after === undefined ? 120 : opts.after, line: 300 },
    alignment: opts.alignment,
    indent: opts.indent,
    shading: opts.shading,
    border: opts.border,
    keepNext: opts.keepNext,
  });
}

function heading(text, level) {
  const cfg = {
    1: { hl: D.HeadingLevel.HEADING_1, size: SZ_H1, before: 360, after: 180, pageBreak: true },
    2: { hl: D.HeadingLevel.HEADING_2, size: SZ_H2, before: 280, after: 140, pageBreak: false },
    3: { hl: D.HeadingLevel.HEADING_3, size: SZ_H3, before: 220, after: 120, pageBreak: false },
  }[level];
  return new D.Paragraph({
    heading: cfg.hl,
    // กำหนด outlineLevel ให้ชัดเจน เพื่อให้หัวข้อปรากฏในสารบัญอัตโนมัติแน่นอน
    outlineLevel: level - 1,
    children: runs(text, { size: cfg.size, bold: true }),
    spacing: { before: cfg.before, after: cfg.after, line: 300 },
    keepNext: true,
  });
}

/** คำนวณความกว้างคอลัมน์จากความยาวข้อความ โดยมีขั้นต่ำและขั้นสูง */
function columnWidths(rows) {
  const n = rows[0].length;
  const weights = new Array(n).fill(1);
  for (let c = 0; c < n; c++) {
    let maxLen = 0;
    for (const r of rows) {
      const cell = (r[c] || '').replace(/\*\*/g, '');
      // ประมาณความกว้างจากความยาวบรรทัดที่ยาวที่สุดเมื่อตัดคำ
      maxLen = Math.max(maxLen, Math.min(cell.length, 90));
    }
    weights[c] = Math.max(4, maxLen);
  }
  const sum = weights.reduce((a, b) => a + b, 0);
  const widths = weights.map(w => Math.max(700, Math.round((w / sum) * USABLE)));
  // ปรับให้ผลรวมเท่ากับความกว้างที่ใช้ได้พอดี
  let diff = USABLE - widths.reduce((a, b) => a + b, 0);
  let i = 0;
  while (diff !== 0) {
    const step = diff > 0 ? 1 : -1;
    if (widths[i % n] + step >= 700) { widths[i % n] += step; diff -= step; }
    i++;
    if (i > 100000) break;
  }
  return widths;
}

function buildTable(rows) {
  const widths = columnWidths(rows);
  const n = rows[0].length;
  const trs = rows.map((cells, ri) => new D.TableRow({
    tableHeader: ri === 0,
    cantSplit: false,
    children: Array.from({ length: n }, (_, ci) => {
      const raw = cells[ci] === undefined ? '' : cells[ci];
      const isNum = /^[\d,\.\s%]+$/.test(raw.replace(/\*\*/g, '').trim()) && raw.trim() !== '';
      return new D.TableCell({
        width: { size: widths[ci], type: D.WidthType.DXA },
        shading: ri === 0
          ? { type: D.ShadingType.CLEAR, fill: 'D9E2F3', color: 'auto' }
          : undefined,
        margins: { top: 60, bottom: 60, left: 90, right: 90 },
        children: [new D.Paragraph({
          children: runs(raw, { size: SZ_TBL, bold: ri === 0 }),
          spacing: { before: 20, after: 20, line: 260 },
          alignment: ri === 0
            ? D.AlignmentType.CENTER
            : (isNum ? D.AlignmentType.RIGHT : D.AlignmentType.LEFT),
        })],
      });
    }),
  }));
  return new D.Table({
    rows: trs,
    columnWidths: widths,
    width: { size: USABLE, type: D.WidthType.DXA },
    layout: D.TableLayoutType.FIXED,
    borders: {
      top:            { style: D.BorderStyle.SINGLE, size: 4, color: '8EAADB' },
      bottom:         { style: D.BorderStyle.SINGLE, size: 4, color: '8EAADB' },
      left:           { style: D.BorderStyle.SINGLE, size: 4, color: '8EAADB' },
      right:          { style: D.BorderStyle.SINGLE, size: 4, color: '8EAADB' },
      insideHorizontal: { style: D.BorderStyle.SINGLE, size: 2, color: 'B4C6E7' },
      insideVertical:   { style: D.BorderStyle.SINGLE, size: 2, color: 'B4C6E7' },
    },
  });
}

function splitRow(line) {
  let s = line.trim();
  if (s.startsWith('|')) s = s.slice(1);
  if (s.endsWith('|')) s = s.slice(0, -1);
  return s.split('|').map(c => c.trim());
}

// ---------------------------------------------------------------- parse
const md = fs.readFileSync(INPUT, 'utf8');
const lines = md.split('\n');
const body = [];
let i = 0;
let firstH1 = true;

while (i < lines.length) {
  const line = lines[i];
  const t = line.trim();

  if (t === '' || t === '---') { i++; continue; }

  // ตาราง
  if (t.startsWith('|')) {
    const block = [];
    while (i < lines.length && lines[i].trim().startsWith('|')) { block.push(lines[i]); i++; }
    const rows = block.map(splitRow).filter(r => !r.every(c => /^:?-{2,}:?$/.test(c) || c === ''));
    if (rows.length) body.push(buildTable(rows), para('', { after: 120 }));
    continue;
  }

  // หัวข้อ
  let m;
  if ((m = t.match(/^#\s+(.*)$/))) {
    const txt = m[1].trim();
    if (firstH1) { firstH1 = false; i++; continue; }   // ชื่อเรื่องหลักอยู่ในหน้าปกแล้ว
    body.push(heading(txt, 1));
    i++; continue;
  }
  if ((m = t.match(/^##\s+(.*)$/))) { body.push(heading(m[1].trim(), 2)); i++; continue; }
  if ((m = t.match(/^###\s+(.*)$/))) { body.push(heading(m[1].trim(), 3)); i++; continue; }

  // ข้อความเน้น (blockquote)
  if (t.startsWith('>')) {
    const block = [];
    while (i < lines.length && lines[i].trim().startsWith('>')) {
      block.push(lines[i].trim().replace(/^>\s?/, '')); i++;
    }
    const text = block.filter(Boolean).join(' ');
    if (text) body.push(new D.Paragraph({
      children: runs(text, { size: SZ }),
      spacing: { before: 120, after: 160, line: 300 },
      indent: { left: 340, right: 200 },
      shading: { type: D.ShadingType.CLEAR, fill: 'FFF2CC', color: 'auto' },
      border: { left: { style: D.BorderStyle.SINGLE, size: 12, color: 'BF8F00', space: 8 } },
    }));
    continue;
  }

  // ย่อหน้าปกติ (รวมบรรทัดต่อเนื่อง)
  const buf = [t];
  i++;
  while (i < lines.length) {
    const nx = lines[i].trim();
    if (nx === '' || nx === '---' || nx.startsWith('|') || nx.startsWith('#') || nx.startsWith('>')) break;
    buf.push(nx); i++;
  }
  body.push(para(buf.join(' '), { alignment: D.AlignmentType.THAI_DISTRIBUTE }));
}

// ---------------------------------------------------------------- cover
const cover = [
  new D.Paragraph({ children: [new D.TextRun({ text: '', font: FONT, size: SZ })], spacing: { after: 1400 } }),
  new D.Paragraph({
    alignment: D.AlignmentType.CENTER,
    spacing: { after: 200 },
    children: [new D.TextRun({ text: 'ร่างขอบเขตของงาน', bold: true, font: FONT, size: 52 })],
  }),
  new D.Paragraph({
    alignment: D.AlignmentType.CENTER,
    spacing: { after: 600 },
    children: [new D.TextRun({ text: '(Terms of Reference : TOR)', bold: true, font: FONT, size: 36 })],
  }),
  new D.Paragraph({
    alignment: D.AlignmentType.CENTER,
    spacing: { after: 160 },
    children: [new D.TextRun({ text: 'โครงการพัฒนาระบบติดตาม แจ้งเตือน', bold: true, font: FONT, size: 44 })],
  }),
  new D.Paragraph({
    alignment: D.AlignmentType.CENTER,
    spacing: { after: 300 },
    children: [new D.TextRun({ text: 'และบริหารจัดการชาวต่างชาติในราชอาณาจักรไทย', bold: true, font: FONT, size: 44 })],
  }),
  new D.Paragraph({
    alignment: D.AlignmentType.CENTER,
    spacing: { after: 1000 },
    children: [new D.TextRun({
      text: 'Foreign National Tracking, Alerting and Management System (FNMS)',
      italics: true, font: FONT, size: 32,
    })],
  }),
  new D.Paragraph({
    alignment: D.AlignmentType.CENTER,
    spacing: { after: 140 },
    children: [new D.TextRun({ text: 'กรมการปกครอง กระทรวงมหาดไทย', bold: true, font: FONT, size: 40 })],
  }),
  new D.Paragraph({
    alignment: D.AlignmentType.CENTER,
    spacing: { after: 1200 },
    children: [new D.TextRun({ text: 'โดย สำนักบริหารการทะเบียน', font: FONT, size: 34 })],
  }),
  new D.Paragraph({
    alignment: D.AlignmentType.CENTER,
    spacing: { after: 100 },
    children: [new D.TextRun({ text: 'วงเงินงบประมาณ 452,700,000.00 บาท', font: FONT, size: 32 })],
  }),
  new D.Paragraph({
    alignment: D.AlignmentType.CENTER,
    spacing: { after: 100 },
    children: [new D.TextRun({ text: 'ระยะเวลาดำเนินการ 1,080 วัน (36 เดือน)', font: FONT, size: 32 })],
  }),
  new D.Paragraph({
    alignment: D.AlignmentType.CENTER,
    spacing: { after: 700 },
    children: [new D.TextRun({ text: 'วิธีประกวดราคาอิเล็กทรอนิกส์ (e-bidding)', font: FONT, size: 32 })],
  }),
  new D.Paragraph({
    alignment: D.AlignmentType.CENTER,
    children: [new D.TextRun({ text: 'ร่างเพื่อประกาศรับฟังคำวิจารณ์  เวอร์ชัน 2.0  วันที่ 31 สิงหาคม 2569', italics: true, font: FONT, size: 28 })],
  }),
  new D.Paragraph({ children: [new D.PageBreak()] }),
  new D.Paragraph({
    spacing: { after: 240 },
    children: [new D.TextRun({ text: 'สารบัญ', bold: true, font: FONT, size: SZ_H1 })],
    alignment: D.AlignmentType.CENTER,
  }),
  new D.TableOfContents('สารบัญ', { hyperlink: true, headingStyleRange: '1-3' }),
  new D.Paragraph({ children: [new D.PageBreak()] }),
];

// ---------------------------------------------------------------- document
const doc = new D.Document({
  creator: 'กรมการปกครอง กระทรวงมหาดไทย',
  title: 'ร่างขอบเขตของงาน โครงการพัฒนาระบบติดตาม แจ้งเตือน และบริหารจัดการชาวต่างชาติในราชอาณาจักรไทย',
  description: 'Terms of Reference (TOR) — FNMS',
  features: { updateFields: true },
  styles: {
    default: {
      document: { run: { font: FONT, size: SZ }, paragraph: { spacing: { line: 300 } } },
      heading1: { run: { font: FONT, size: SZ_H1, bold: true, color: '1F3864' } },
      heading2: { run: { font: FONT, size: SZ_H2, bold: true, color: '2E5496' } },
      heading3: { run: { font: FONT, size: SZ_H3, bold: true, color: '2E5496' } },
    },
  },
  sections: [{
    properties: {
      page: {
        size: { width: PAGE_W, height: 16838 },
        margin: { top: MARGIN_Y, bottom: MARGIN_Y, left: MARGIN_X, right: MARGIN_X },
      },
    },
    headers: {
      default: new D.Header({
        children: [new D.Paragraph({
          alignment: D.AlignmentType.RIGHT,
          spacing: { after: 60 },
          border: { bottom: { style: D.BorderStyle.SINGLE, size: 4, color: '8EAADB', space: 4 } },
          children: [new D.TextRun({
            text: 'ร่างขอบเขตของงาน โครงการ FNMS — กรมการปกครอง กระทรวงมหาดไทย',
            font: FONT, size: 24, color: '595959',
          })],
        })],
      }),
    },
    footers: {
      default: new D.Footer({
        children: [new D.Paragraph({
          alignment: D.AlignmentType.CENTER,
          children: [
            new D.TextRun({ text: 'หน้า ', font: FONT, size: 24, color: '595959' }),
            new D.TextRun({ children: [D.PageNumber.CURRENT], font: FONT, size: 24, color: '595959' }),
            new D.TextRun({ text: ' จาก ', font: FONT, size: 24, color: '595959' }),
            new D.TextRun({ children: [D.PageNumber.TOTAL_PAGES], font: FONT, size: 24, color: '595959' }),
          ],
        })],
      }),
    },
    children: [...cover, ...body],
  }],
});

D.Packer.toBuffer(doc).then(buf => {
  fs.writeFileSync(OUTPUT, buf);
  console.log(`สร้างไฟล์สำเร็จ: ${OUTPUT} (${(buf.length / 1024).toFixed(0)} KB)`);
  console.log(`องค์ประกอบในเอกสาร: ${body.length} รายการ`);
});
