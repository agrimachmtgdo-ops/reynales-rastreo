import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import { detalleVinculo, leerVinculos, textoVinculos } from '../src/lib/pedidoVinculado.ts';

const uuid = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, '0')}`;
const vinculo = (n: number, estado: string) => ({ id: uuid(n), codigo: `PED-${n}`, estado, motivo: 'El cliente retomó la compra', creado_en: '2026-12-04T02:30:00Z', usuario: 'Usuario de prueba' });
const pedido = (mas: object) => ({ id: uuid(1), codigo: 'PED-1', estado: 'cancelado', cliente_id: uuid(9), orden_compra: 'OC-1', producto: 'Harina de prueba', toneladas: 100, destino_id: uuid(8), incoterm: 'DAP', notas: null, presentacion: 'saco_50', motivo_cancelacion: 'Suspendió la compra', ...mas });
function nuevo(p: object | null, vinculos: unknown): string {
  const r = spawnSync(process.execPath, ['--conditions=react-server', '--no-warnings', fileURLToPath(new URL('./abrirPagina.mjs', import.meta.url))], { encoding: 'utf8', timeout: 120_000,
    input: JSON.stringify({ pagina: '(panel)/pedidos/nuevo/page.tsx', parametros: { desde: uuid(1) }, funciones: { perfiles_actuales: ['administrador'], pedido_vinculos: vinculos },
      tablas: [{ tabla: 'pedidos', datos: p }, { tabla: 'condiciones_pedido', datos: { pedido_id: uuid(1) } }, { tabla: 'clientes', datos: [{ id: uuid(9), razon_social: 'Cliente de prueba', nit_ruc: null, comercial_id: null }] }] }) });
  assert.equal(r.status, 0, r.stderr);
  const s = JSON.parse(r.stdout) as { errores: string[]; contenido: string };
  assert.deepEqual(s.errores, []);
  return s.contenido;
}

test('sin la migración no hay vínculos ni botón', () => {
  assert.equal(leerVinculos(null), null);
  assert.deepEqual(leerVinculos({ puede: true, pendiente_t: '40.5', anterior: null }), { puede: true, pendiente_t: 40.5, anterior: null, nuevos: [] });
});
test('el vínculo dice fecha de Bolivia, responsable y motivo', () => {
  assert.equal(detalleVinculo(vinculo(2, 'borrador')), '03/12/2026 · Usuario de prueba · El cliente retomó la compra');
});
test('la lista nombra el vínculo en los dos pedidos, salvo el reemplazo que también se canceló', () => {
  const t = textoVinculos([
    { pedido_anterior_id: 'a', pedido_nuevo_id: 'b', anterior: { codigo: 'PED-1' }, nuevo: { codigo: 'PED-2', estado: 'cancelado' } },
    { pedido_anterior_id: 'b', pedido_nuevo_id: 'c', anterior: { codigo: 'PED-2' }, nuevo: { codigo: 'PED-3', estado: 'borrador' } },
  ]);
  assert.deepEqual([...t], [['b', 'Reemplaza a PED-1 · Reemplazado por PED-3'], ['c', 'Reemplaza a PED-2']]);
});
test('el formulario trae los datos del cancelado y lo que quedó sin entregar; la fecha queda vacía', () => {
  const c = nuevo(pedido({}), { puede: true, pendiente_t: 40, anterior: null, nuevos: [] });
  assert.match(c, /"inicial":\{"cliente_id":"[^"]+","orden_compra":"OC-1","producto":"Harina de prueba","toneladas":40,"destino_id":"[^"]+","incoterm":"DAP"/);
  assert.ok(!c.includes('entrega_hasta'));
  assert.match(c, /"anterior":\{[^}]*"pendiente":40[^}]*"conCondiciones":true,"uid":"[0-9a-f-]{36}"/);
});
test('si no corresponde, dice por qué y no abre el formulario', () => {
  assert.match(nuevo(pedido({ estado: 'confirmado' }), { puede: false, nuevos: [] }), /no está cancelado/);
  assert.match(nuevo(pedido({}), { puede: false, nuevos: [vinculo(2, 'borrador')] }), /PED-2/);
  assert.match(nuevo(pedido({}), { puede: false, nuevos: [vinculo(2, 'cancelado')] }), /Solo el administrador o el comercial/);
  assert.match(nuevo(null, null), /No existe ese pedido/);
});
test('el formulario manda siempre el mismo identificador y la ficha no ofrece reabrir un cancelado', () => {
  const f = readFileSync(new URL('../src/componentes/FormularioPedido.tsx', import.meta.url), 'utf8');
  assert.match(f, /const \[uid\] = useState\(anterior\?\.uid/);
  assert.match(f, /crearPedidoVinculado\(anterior\.id, uid,/);
  const p = readFileSync(new URL('../src/app/(panel)/pedidos/[id]/page.tsx', import.meta.url), 'utf8');
  assert.match(p, /<ReaperturaPedido[^>]*p\.estado !== 'cancelado'/);
});
