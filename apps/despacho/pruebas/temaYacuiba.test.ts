import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const leer = (ruta: string) => readFileSync(new URL('../src/' + ruta, import.meta.url), 'utf8');
const css = leer('componentes/temaYacuiba.css');
const tono = (k: string) => {
  const hex = css.match(new RegExp('--ry-' + k + ': #([0-9a-f]{6});'))?.[1];
  assert.ok(hex, k);
  const [r,g,b] = [0,2,4].map(i => parseInt(hex.slice(i, i+2),16)/255)
    .map(v => v <= .04045 ? v/12.92 : ((v+.055)/1.055)**2.4);
  return .2126*r + .7152*g + .0722*b;
};
test('contraste de texto, botones, foco y controles en fondos claros', () => {
  for (const fondo of ['fondo','cabecera','activo']) {
    for (const tinta of ['texto','secundario','marca','oscuro','foco','control']) {
      const ratio = (tono(fondo)+.05)/(tono(tinta)+.05);
      assert.ok(ratio >= (['control','foco'].includes(tinta) ? 3 : 4.5), tinta+' / '+fondo+' '+ratio);
    }
  }
  assert.ok((tono('oro')+.05)/(tono('texto')+.05) > 4.5);
});
test('la paleta se limita a pantalla y conserva los colores de alerta', () => {
  const sueltas = css.replace(/\/\*[\s\S]*?\*\//g, '').split('\n').filter((l) => /^[^\s@}]/.test(l));
  assert.deepEqual(sueltas, [], 'toda regla del tema va dentro de @media screen');
  assert.doesNotMatch(css,/--(?:rojo|ambar|st-emergencia|iot-alta)\s*:/);
  assert.doesNotMatch(css,/!important/);
  assert.match(css,/\.ry-tema:not\(\.compacto\).*min-height: 44px/);
  for (const tipo of ['.erp','.ls','.iot']) assert.ok(css.includes(tipo));
});
test('la planta se identifica en los puestos especiales y se mantiene la reversión', () => {
  for (const area of ['porteria','planta']) {
    const s=leer('app/'+area+'/layout.tsx');
    assert.match(s,/planta=.*ciudad.*tactil/);
  }
  for (const archivo of ['componentes/MarcoPanel.tsx','app/(iot)/produccion/centro-control/layout.tsx']) {
    const s=leer(archivo);
    assert.ok(s.includes('!MENU_ANTERIOR && conLateralVerde'));
    assert.ok(s.includes('temaYacuiba.css'));
  }
});
