// Fills a PDF form with answers. Shared by the client page and the team portal.
// Taken from the team portal's buildFilledApplicationBytes():
//   - Fillable PDFs: each answer goes into its form field.
//   - Flat/scanned PDFs: each answer is written next to its label (x, y, page).
// Requires pdf-lib (window.PDFLib).
(function () {
  'use strict';

  function sanitizeForFont(font, text) {
    const s = String(text);
    try { font.encodeText(s); return s; } catch (e) {
      return s.normalize('NFKD').replace(/[̀-ͯ]/g, '').replace(/[^\x20-\x7E]/g, '?');
    }
  }

  const isBlank = (v) => v === undefined || v === null || v === '';

  /**
   * @param {Uint8Array|ArrayBuffer} bytes  the blank PDF
   * @param {{isFillable:boolean, fields:Array, values:Object, flatten?:boolean}} opts
   * @returns {Promise<{bytes:Uint8Array, failed:number, filled:number}>}
   */
  async function fill(bytes, opts) {
    const { PDFDocument, StandardFonts, rgb } = window.PDFLib;
    const pdf = await PDFDocument.load(bytes, { ignoreEncryption: true });
    const font = await pdf.embedFont(StandardFonts.Helvetica);
    const values = opts.values || {};
    let failed = 0, filled = 0;
    if (opts.isFillable) {
      const form = pdf.getForm();
      try { if (form.hasXFA && form.hasXFA()) form.deleteXFA(); } catch (e) {}
      (opts.fields || []).forEach((f) => {
        const v = values[f.name];
        if (isBlank(v)) return;
        try {
          if (f.type === 'text') {
            const tf = form.getTextField(f.name);
            const max = tf.getMaxLength();
            let s = sanitizeForFont(font, v);
            if (max && s.length > max) s = s.slice(0, max);
            tf.setText(s);
          } else if (f.type === 'checkbox') {
            const cb = form.getCheckBox(f.name);
            if (v === true || v === 'true') cb.check(); else cb.uncheck();
          } else if (f.type === 'dropdown') {
            form.getField(f.name).select(String(v));
          } else if (f.type === 'radio') {
            form.getRadioGroup(f.name).select(String(v));
          } else return;
          filled++;
        } catch (e) { failed++; }
      });
      try { form.updateFieldAppearances(font); } catch (e) {}
      if (opts.flatten) { try { form.flatten(); } catch (e) {} }
    } else {
      const pages = pdf.getPages();
      (opts.fields || []).forEach((f) => {
        const v = values[f.name];
        if (isBlank(v) || !pages[f.page - 1]) return;
        const text = v === true || v === 'true' ? 'X' : v === false || v === 'false' ? '' : String(v);
        if (!text) return;
        try {
          pages[f.page - 1].drawText(sanitizeForFont(font, text), { x: f.x, y: f.y, size: f.size || 9, font, color: rgb(0.04, 0.12, 0.42) });
          filled++;
        } catch (e) { failed++; }
      });
    }
    const out = await pdf.save();
    return { bytes: out, failed, filled };
  }

  window.LKPdf = { fill, sanitizeForFont };
})();
