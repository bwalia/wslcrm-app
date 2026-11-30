// Makes WSLCRMTests/Fixtures/template_builder_compile.json from the web's own designer code, so the app's port
// (Features/Invoices/Templates/TemplateBuilder.swift) is checked against it (TemplateBuilderTests).
//
//   node scripts/gen-template-builder-fixtures.mjs <opsapi>/opsapi-dashboard/components/templates/builder \
//        WSLCRMTests/Fixtures/template_builder_compile.json
//
// Run it against opsapi's main (not a stale checkout): `git -C <opsapi> fetch`, then e.g.
//   mkdir -p /tmp/b && for f in model.ts compile.ts; do
//     git -C <opsapi> show origin/main:opsapi-dashboard/components/templates/builder/$f > /tmp/b/$f; done
// and pass /tmp/b. Re-run it whenever the web's model.ts or compile.ts changes.
//
// Needs Node 23.6 or later (it runs the TypeScript directly).
import { mkdtempSync, readFileSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

const [builderDir, outFile] = process.argv.slice(2);
const dir = mkdtempSync(join(tmpdir(), 'builder-'));
writeFileSync(join(dir, 'model.ts'), readFileSync(join(builderDir, 'model.ts')));
writeFileSync(join(dir, 'compile.ts'), readFileSync(join(builderDir, 'compile.ts'), 'utf8').replace("from './model'", "from './model.ts'"));
const { PRESETS, makePiece, alignToItems } = await import(join(dir, 'model.ts'));
const { compile } = await import(join(dir, 'compile.ts'));

// Deterministic piece ids: p1, p2… in order.
const stable = (d) => { let i = 0; d.pieces = d.pieces.map((p) => ({ ...p, id: `p${++i}` })); return d; };
const out = [];
const add = (name, d) => {
  const c = compile(d);
  const e = compile(d, { editor: true });
  // align: what "Line up with the items table" (alignToItems) says for each piece, null where there's nothing to line up with.
  out.push({ name, doc: d, html: c.html, css: c.css, footer_html: c.footer_html, margins: c.margins, editor_html: e.html,
    align: d.pieces.map((p) => alignToItems(d, p)) });
};
// A new piece of a size (makePiece gives each type its own).
const mk = (type, kind, band, x, y, w, h, over = {}) => ({ ...makePiece(type, kind, band, x, y), w, h, ...over });
// The web's "Line up with the items table" button on a piece.
const lineUp = (d, p) => { const a = alignToItems(d, p); if (a) Object.assign(p, { x: a.x, w: a.w, style: { ...p.style, valueWidth: a.valueWidth } }); };
for (const kind of ['invoice', 'order']) {
  for (const pr of PRESETS) add(`${pr.key}-${kind}`, stable(pr.make(kind)));
}
// A page that uses what the presets don't.
const k = 'invoice';
const d = stable(PRESETS[0].make(k));
d.page = { font: 'times', size: 10.5, color: '', margins: { tb: 12.5, lr: 18 }, paper: 'Letter' };
d.header.h = 81.333;
d.pieces.push(
  { ...makePiece('text', k, 'header', 10.126, 3.3333, 50.5, 7.25), id: 'x1', text: 'VAT number: {{ company.vat_number }} & <b>"x"</b>\nSecond {% if %} line {{ invoice.number | upper }}',
    style: { size: 9, italic: true, underline: true, opacity: 85, valign: 'middle', borderWidth: 0.75, borderColor: 'accent', borderStyle: 'dashed', radius: 3, padding: 1.5, spacing: 0.1, lineHeight: 1.2, font: 'mono' } },
  { ...makePiece('text', k, 'header', 0, 0, 30, 5), id: 'x2', text: 'Always {{ customer.name }}', show: { whenFilled: false }, style: { valign: 'bottom', color: '' } },
  { ...makePiece('image', k, 'header', 120, 40, 40, 20), id: 'x3', src: 'data:image/png;base64,iVBORw0KGgo="&', style: { align: 'center' } },
  { ...makePiece('image', k, 'after', 0, 0, 20, 10), id: 'x4' },
  { ...makePiece('vat', k, 'after', 0, 20, 90, 14), id: 'x5' },
  { ...makePiece('amount', k, 'header', 0, 60, 70, 18), id: 'x6', show: { label: false, due: true } },
  { ...makePiece('box', k, 'header', 5, 5, 20, 20), id: 'x7', hidden: true },
  { ...makePiece('details', k, 'header', 100, 0, 80, 30), id: 'x8', names: { number: 'Inv <#>', due: 'Pay by' }, show: { number: true, date: false, due: true, po: true, project: false, by: true },
    style: { table: 'grid', gridColor: '', labelBg: '#eeeeee', valueWidth: 27.35, plain: true } },
  { ...makePiece('totals', k, 'after', 100, 40, 80, 30), id: 'x9', names: { balance: 'Owing now' }, style: { highlight: '#0f172a', highlightText: '' } },
  { ...makePiece('payment', k, 'after', 0, 40, 95, 30), id: 'x10', text: 'Pay us:', note: 'Thanks\nreally', show: { label: false, method: true, reference: false } },
  { ...makePiece('terms', k, 'after', 0, 70, 180, 12), id: 'x11', show: { label: true, days: false } },
  { ...makePiece('customer', k, 'header', 0, 30, 80, 24), id: 'x12', label: undefined, show: { label: true, name: false, email: true, address: false } },
  { ...makePiece('logo', k, 'header', 0, 0, 40, 15), id: 'x13', style: { align: 'center' } },
);
d.items = { ...d.items, lines: 'none', stripe: '', headerBg: '', headerColor: '', upper: false, headerCenter: true, size: 9.25, padding: 4.5, marginTop: 3.5, marginBottom: 0, color: '' };
d.items.columns[1].label = 'What & <why>';
d.items.columns[6].show = true;
d.footer = { left: 'Thanks & bye\n{{ company.name }}', pageNumbers: false, size: 8, color: '', center: true, line: true };
add('custom-invoice', d);
const o = stable(PRESETS[2].make('order'));
o.footer = { left: '', pageNumbers: true, size: 7, color: 'accent', center: false, line: false };
o.items = { ...o.items, lines: 'grid' };
o.pieces.push({ ...makePiece('amount', 'order', 'header', 0, 60, 70, 18), id: 'y1' }, { ...makePiece('status', 'order', 'header', 0, 70, 30, 6), id: 'y2' });
add('custom-order', o);
// Awkward numbers: rounding to 0.01 and JavaScript's own number printing.
const w = stable(PRESETS[1].make('invoice'));
w.page.size = 9.1; w.page.margins = { tb: 12.345, lr: 14.995 }; w.header.h = 92.005; w.after.h = 70.125;
w.pieces[0] = { ...w.pieces[0], x: 12.345, y: 0.125, w: 44.995, h: 16.004, style: { ...w.pieces[0].style, opacity: 100, spacing: 0, lineHeight: 1, weight: 650, size: 7.1, radius: 0.333, borderWidth: 0.1, borderColor: '#000000', borderStyle: 'dotted' } };
w.pieces[1] = { ...w.pieces[1], style: { ...w.pieces[1].style, opacity: 33.3, padding: 1/3, table: 'grid', valueWidth: 26.666 } };
w.items = { ...w.items, size: 8.75, padding: 4.1, marginTop: 1/3, marginBottom: 2.5 };
w.items.columns[3].width = 14.5;
w.footer = { ...w.footer, size: 7.25 };
add('numbers-invoice', w);

// The customer's VAT number under Bill To: on (the default), off, and a box saved before it existed (no `vat` in show:
// printed, as on the web).
const cv = stable(PRESETS[0].make('invoice'));
cv.pieces.push(
  mk('customer', 'invoice', 'header', 90, 0, 80, 24, { id: 'v1', show: { label: true, name: true, email: true, address: true, vat: false } }),
  mk('customer', 'invoice', 'header', 90, 30, 80, 24, { id: 'v2', show: { label: true, name: true, email: true, address: true } }),
  mk('customer', 'invoice', 'header', 90, 50, 80, 24, { id: 'v3', show: undefined, label: 'Bill To :', style: { plain: true } }),
);
add('customer-vat-invoice', cv);
const co = stable(PRESETS[3].make('order'));
co.pieces.find((p) => p.type === 'customer').show.vat = false;
add('customer-vat-off-order', co);

// Grids lined up with the items table: on a column line (the nearest to where the box is), and the fallback when no
// line leaves room for the labels; on Letter paper with awkward margins.
const g = stable(PRESETS[0].make('invoice'));
for (const p of g.pieces) if (p.type === 'details' || p.type === 'totals') { p.style = { ...p.style, table: 'grid', labelBg: '#eeeeee' }; lineUp(g, p); }
g.pieces.push(
  mk('totals', 'invoice', 'after', 10, 40, 60, 30, { id: 'g1', style: { table: 'grid' } }),
  mk('details', 'invoice', 'after', 95, 40, 60, 30, { id: 'g2', style: { table: 'grid', valueWidth: 0 } }),
);
lineUp(g, g.pieces.find((p) => p.id === 'g1'));
add('align-invoice', g);
const gf = stable(PRESETS[1].make('invoice'));
gf.page.paper = 'Letter'; gf.page.margins = { tb: 10, lr: 14.995 };
gf.items.columns = gf.items.columns.map((c) => ({ ...c, show: c.key === 'description' || c.key === 'total' }));
gf.pieces.push(
  mk('details', 'invoice', 'after', 0, 0, 20, 30, { id: 'f1', style: { table: 'grid' } }),
  mk('totals', 'invoice', 'after', 0, 30, 300, 30, { id: 'f2', style: { table: 'grid', valueWidth: 26.666 } }),
);
for (const p of gf.pieces) if (p.type === 'details' || p.type === 'totals') { p.style = { ...p.style, table: 'grid' }; lineUp(gf, p); }
add('align-fallback-invoice', gf);
// Nothing to line up with: the table ends with the column that stretches.
const gn = stable(PRESETS[0].make('order'));
gn.items.columns = gn.items.columns.map((c) => ({ ...c, show: c.key === 'n' || c.key === 'name' }));
gn.pieces.push(mk('details', 'order', 'after', 0, 0, 70, 30, { id: 'n1', style: { table: 'grid', valueWidth: 33.333 } }));
add('align-none-order', gn);

// A line whose detail is empty isn't printed: text (each detail once, filters too), titles, switched off, plain rows
// (each in its own {% if %}) against grid rows (always), the words above and below the bank details.
const ed = stable(PRESETS[0].make('invoice'));
ed.pieces.push(
  mk('text', 'invoice', 'after', 0, 0, 90, 5, { id: 'e1', text: 'Your ref: {{ invoice.po_number }}' }),
  mk('text', 'invoice', 'after', 0, 5, 90, 5, { id: 'e2', text: 'A {{a.b}} B {{  c.d | upper  }} again {{ a.b }} {{ not a path }}' }),
  mk('text', 'invoice', 'after', 0, 10, 90, 5, { id: 'e3', text: 'Kept: {{ invoice.po_number }}', show: { whenFilled: false } }),
  mk('text', 'invoice', 'after', 0, 15, 90, 5, { id: 'e4', text: 'No details at all' }),
  mk('title', 'invoice', 'header', 0, 0, 90, 10, { id: 'e5', text: '{{ document.title }} {{ invoice.number }}' }),
  mk('details', 'invoice', 'after', 100, 0, 80, 30, { id: 'e6', names: { due: 'Pay by', po: '' } }),
  mk('details', 'invoice', 'after', 100, 30, 80, 30, { id: 'e7', style: { table: 'grid' } }),
  mk('payment', 'invoice', 'after', 0, 40, 90, 30, { id: 'e8', text: 'Pay us by BACS:', note: 'Thank you' }),
);
add('empty-detail-invoice', ed);
const eo = stable(PRESETS[0].make('order'));
eo.pieces.push(mk('text', 'order', 'after', 0, 0, 90, 5, { id: 'o1', text: 'Delivery on {{ order.delivery_date }}' }));
add('empty-detail-order', eo);

// Every field the designer writes, the newer ones included (style.valueWidth, show.vat, show.whenFilled, note, plain,
// headerCenter, the footer's centre and line): it must come back from the app exactly as it went in.
const ev = stable(PRESETS[3].make('invoice'));
ev.pieces.push({
  id: 'all', type: 'customer', band: 'header', x: 1.5, y: 2.25, w: 50, h: 20, hidden: false, locked: true,
  text: 'Words {{ customer.name }}', label: 'Bill To :', src: 'data:image/png;base64,AAAA', note: 'Below',
  show: { label: true, name: true, email: false, address: true, vat: false, whenFilled: false }, names: { vat: 'VAT no.' },
  style: { font: 'mono', size: 8, weight: 600, italic: true, underline: false, upper: true, spacing: 0.05, lineHeight: 1.3,
    color: 'accent', labelColor: '', align: 'right', valign: 'bottom', bg: '#ffffff', borderColor: '#000000', borderWidth: 0.5,
    borderStyle: 'dashed', radius: 2, padding: 1, opacity: 90, highlight: '', highlightText: '#ffffff', table: 'grid',
    gridColor: 'accent', labelBg: '', valueWidth: 30.25, plain: true },
});
ev.items.columns[0] = { ...ev.items.columns[0], width: undefined };
add('every-field-invoice', ev);
writeFileSync(outFile, JSON.stringify(out));
console.log('wrote', out.length);
