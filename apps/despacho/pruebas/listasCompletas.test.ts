import { test } from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { register } from 'node:module';
import { fileURLToPath } from 'node:url';
import { esFallaDeLectura } from '../src/lib/lecturas.ts';
import { completasDe } from '../src/lib/paginar.ts';

// Comercial, Ventas locales y Acopio con más filas de las que la base entrega por consulta (1.000). Cada pantalla se abre
// igual que el servidor, con datos ficticios, y se lee lo que muestra. La fila que importa va al final de la lista.
const uuid = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, '0')}`;
const dia = (n: number) => new Date(Date.now() + n * 86_400_000).toLocaleDateString('en-CA', { timeZone: 'America/La_Paz' });
const hace = (dias: number) => new Date(Date.now() - dias * 86_400_000).toISOString();
const HOY = dia(0);
type Tabla = { tabla: string; si?: string[]; datos: unknown };

function abrir(pagina: string, parametros: Record<string, string>, tablas: Tabla[], funciones: Record<string, unknown> = {}): string {
  const r = spawnSync(process.execPath, ['--conditions=react-server', '--no-warnings', fileURLToPath(new URL('./abrirPagina.mjs', import.meta.url))], {
    encoding: 'utf8', timeout: 120_000, maxBuffer: 200_000_000,
    input: JSON.stringify({ pagina, parametros, tablas, funciones: { perfiles_actuales: ['administrador'], ...funciones } }),
  });
  assert.equal(r.status, 0, r.stderr);
  const { errores, contenido } = JSON.parse(r.stdout) as { errores: string[]; contenido: string };
  assert.deepEqual(errores, []);
  return contenido;
}
/** El valor que acompaña a un rótulo: el primer «strong» después de él. */
function cifra(contenido: string, rotulo: string): string {
  const desde = contenido.indexOf(`"${rotulo}"`);
  assert.ok(desde >= 0, `Falta «${rotulo}»`);
  const m = /\["\$","strong",[^{]*\{(?:"className":"[^"]*",)?"children":(\[[^\]]*\]|"[^"]*"|[\d.]+)/.exec(contenido.slice(desde));
  assert.ok(m, `«${rotulo}» no tiene valor`);
  const v = JSON.parse(m[1]!) as unknown;
  return Array.isArray(v) ? v.join('') : String(v);
}
const veces = (contenido: string, texto: string) => contenido.split(texto).length - 1;

const pedido = (n: number, atrasado = false) => ({
  id: uuid(n), codigo: `PED-${n}`, orden_compra: null, producto: 'Harina de prueba', incoterm: 'FCA', estado: 'confirmado', cerrado_en: null, prioridad: 'normal', prioridad_motivo: null,
  creado_en: hace(n / 10), toneladas: 30, tolerancia_pct: 0, entrega_hasta: atrasado ? dia(-20) : dia(90), cliente_id: uuid(900_000), cliente: { razon_social: 'Cliente de prueba' }, destino: { nombre: 'Destino de prueba', pais: 'BO' },
  envios: [{ id: uuid(n + 100_000), numero: 1, toneladas: 30, fecha_carga_planificada: atrasado ? dia(-25) : dia(80), entrega_vigente: atrasado ? dia(-20) : dia(90), estado: 'planificado', camiones_necesarios: 1 }],
});
for (const total of [201, 1001]) {
  test(`T01 · pedido antiguo en riesgo entre ${total} abiertos: sale al filtrar «En riesgo» y en el total`, () => {
    const pedidos = Array.from({ length: total }, (_, i) => pedido(i + 1, i === total - 1));
    const tablas = [{ tabla: 'pedidos', datos: pedidos }];
    const c = abrir('(panel)/pedidos/page.tsx', { estado: 'riesgo' }, tablas);
    assert.equal(cifra(c, 'Pedidos abiertos'), String(total));
    assert.ok(c.includes(`PED-${total}`), 'el pedido antiguo no está en la lista');
    assert.ok(!c.includes('"PED-1"'), 'un pedido al día no va en «En riesgo»');
  });
}

const cotizacion = (n: number, mas: object) => ({
  id: uuid(n), anio: 2026, numero: n, version: 1, estado: 'enviada', moneda: 'USD', toneladas: 10, precio_base: 100, precio_piso: null, tipo_cambio: null, incoterm: 'FCA', validez_dias: 5, vence_el: dia(5), despacho_desde: null, despacho_hasta: dia(30),
  contacto: null, comercial_id: null, pedido_id: null, aprobada_en: null, actualizado_en: hace(0), creado_en: hace(0), proximo_seguimiento: null, cliente: { razon_social: 'Cliente de prueba', pais: 'BO' }, producto: { nombre: 'Harina de prueba' }, lugar: { nombre: 'Planta' },
  lineas: [{ orden: 1, toneladas: 10, precio_base: 100, precio_piso: null, producto: { nombre: 'Harina de prueba' }, descuentos: [] }], ...mas,
});
for (const total of [301, 1001]) {
  test(`T02 · ${total} cotizaciones: indicadores, pie y lista cuentan las mismas`, () => {
    const c = abrir('(panel)/pedidos/cotizaciones/page.tsx', {}, [{ tabla: 'cotizaciones', datos: Array.from({ length: total }, (_, i) => cotizacion(i + 1, {})) }]);
    assert.equal(cifra(c, 'Abiertas'), String(total));
    assert.equal(Number(cifra(c, 'Toneladas ofertadas').replace(/\D/g, '')), total * 10);
    assert.equal(veces(c, '"tbody"'), 1);
    assert.equal(veces(c, `"celda-cliente"`), total);
  });
}

test('cotizaciones: lo aprobado la noche del último día cuenta en su mes de Bolivia', () => {
  const mes = HOY.slice(0, 7);
  const [a, m] = mes.split('-').map(Number) as [number, number];
  const nocheAnterior = new Date(Date.UTC(a, m - 1, 1, 1)).toISOString(); // 21:00 en Bolivia del último día del mes anterior
  const primerDia = new Date(Date.UTC(a, m - 1, 1, 4, 30)).toISOString(); // 00:30 en Bolivia del día 1
  const c = abrir('(panel)/pedidos/cotizaciones/page.tsx', { ver: 'todas' }, [{ tabla: 'cotizaciones', datos: [
    cotizacion(1, { estado: 'aprobada', aprobada_en: nocheAnterior }), cotizacion(2, { estado: 'aprobada', aprobada_en: primerDia }),
  ] }]);
  assert.match(cifra(c, 'Aprobadas este mes'), /^1 · 100 %$/);
  assert.ok(c.includes(new Date(Date.UTC(a, m - 1, 0)).toISOString().slice(0, 10).split('-').reverse().join('/')), 'la fecha de aprobación es la de Bolivia');
});

test('T02 · 1.001 conversaciones: la antigua pendiente cuenta y sale en «Por atender»', () => {
  const conv = (n: number) => ({ id: uuid(n), telefono: `5910000${String(n).padStart(4, '0')}`, nombre_perfil: `Contacto ${n}`, cliente_id: null, asignado_a: null, pendiente_desde: n === 1001 ? hace(40) : null, ultimo_entrante_en: hace(40), ultimo_saliente_en: hace(39),
    no_leidos: 0, archivada: false, tipo_contacto: 'cliente', creado_en: hace(60), clientes: null });
  const c = abrir('(panel)/comercial/whatsapp/page.tsx', {}, [{ tabla: 'wa_conversaciones', datos: Array.from({ length: 1001 }, (_, i) => conv(i + 1)) }], {
    wa_estado_bandeja: { responsable: null, respaldo: null, atiende_ahora: null, escalar_a: null, escalar_respaldo: null, aviso_min: 15, escalar_min: 60, abierto: true, yo_ausente: false, puede_configurar: true },
    wa_equipo: [], wa_esperas: [{ conversacion_id: uuid(1001), minutos: 5000 }],
  });
  assert.ok(c.includes('Contacto 1001'), 'la conversación antigua no está en la lista');
  assert.ok(!c.includes('Contacto 1000'), 'una conversación al día no espera respuesta');
});

const nota = (n: number) => ({ id: uuid(n), codigo: `NV-PRU-${String(n).padStart(6, '0')}`, unidad_id: uuid(800_000), planta: 'Yacuiba', fecha: HOY, tercero_id: uuid(1), cliente: 'Cliente de prueba', documento: null, ocasional: false, modalidad: 'retiro', forma_pago: 'contado',
  plazo_dias: 0, sacos: 1, total: 100, descuento_max_pct: 0, razones: [], estado: 'por_cobrar', factura_numero: null, vendedor: null, registrado_en: hace(0), saldo: null });
test('Ventas locales: 1.001 notas llegan completas a la lista que suma importes y pendientes', () => {
  const c = abrir('(panel)/erp/ventas-locales/page.tsx', {}, [{ tabla: 'empresa', datos: { ciudad: 'Yacuiba, Tarija' } }], {
    vl_yo: { ve: true, vende: true, cobra: true }, vl_plantas_lista: [{ unidad_id: uuid(800_000), planta: 'Yacuiba', prefijo: 'PRU', activa: true }], vl_notas_lista: Array.from({ length: 1001 }, (_, i) => nota(i + 1)),
  });
  assert.equal(veces(c, '"codigo":"NV-PRU-'), 1001);
});

test('Libro de ventas: con 1.001 documentos suma todos y la nota de crédito más nueva espera aprobación', () => {
  const doc = (n: number) => ({ id: uuid(n), tipo: n === 1001 ? 'nota_credito' : 'factura', numero: `D-${n}`, fecha: HOY, cliente_id: uuid(1), cliente: 'Cliente de prueba', pedido_id: null, pedido_codigo: null, moneda: 'BOB', monto: 10, tc: 1, monto_bs: 10, dex_numero: null, dex_fecha: null,
    estado: n === 1001 ? 'por_aprobar' : 'vigente', origen: 'sistema', factura_id: null, factura_numero: null, motivo: n === 1001 ? 'precio' : null, a_favor: 0, saldo: 0, vence_el: null, nota: null, archivo_ruta: null, registrado_por: null, anulado_motivo: null });
  const c = abrir('(panel)/cobranzas/facturas/page.tsx', {}, [], { libro_ventas: Array.from({ length: 1001 }, (_, i) => doc(i + 1)) });
  assert.ok(c.includes('Notas de crédito por aprobar'), 'la nota por aprobar no se ve');
  assert.ok(c.includes('D-1001'));
});

const PROVEEDOR = { id: uuid(700_000), nombre: 'Productor de prueba', codigo: 'PM-1', zona: null, documento: null, municipio: null };
const ACOPIO: Tabla[] = [
  { tabla: 'configuracion_modulos', datos: [{ modulo: 'acopio', activo: true }] },
  { tabla: 'acopio_configuracion', datos: { tipo_proveedor_id: uuid(1), producto_id: uuid(2), tara_saco_kg: 0.2, siguiente_numero: 1500, tipo: { nombre: 'Productor' }, producto: { nombre: 'Maní' }, aflatoxina_obligatoria: true, calibres_tolerancia_pct: 1 } },
];
const boleta = (n: number) => ({ id: uuid(n), numero: n, fecha: HOY, sacos: 2, bruto_kg: 101, tara_kg: 1, neto_kg: 100, anulada_en: null, proveedor: PROVEEDOR, analisis: [], microlotes: [] });
test('Acopio: el neto del periodo suma las 1.001 boletas, no las primeras 1.000', () => {
  const c = abrir('(panel)/acopio/page.tsx', { periodo: 'ano' }, [...ACOPIO, { tabla: 'boletas_acopio', datos: Array.from({ length: 1001 }, (_, i) => boleta(i + 1)) }]);
  assert.match(cifra(c, 'Neto del periodo'), /^100\.100(,0+)? kg$/);
  assert.equal(cifra(c, 'Boletas de hoy'), '1001');
});
test('Acopio › Calidad: las boletas sin muestra se cuentan todas', () => {
  const c = abrir('(panel)/acopio/calidad/page.tsx', {}, [...ACOPIO, { tabla: 'boletas_acopio', datos: Array.from({ length: 1001 }, (_, i) => boleta(i + 1)) }]);
  assert.equal(cifra(c, 'Sin muestra de calidad'), '1001');
});
test('Acopio › Microlotes: los pendientes de laboratorio se cuentan todos', () => {
  const ml = (n: number) => ({ id: uuid(n), codigo: `ML-${n}`, kg: 50, estado: 'pendiente_laboratorio', aflatoxina_ppb: null, requiere_laboratorio: true, ubicacion: null, creado_en: hace(1), clase: null, destino: null, boleta: { id: uuid(1), numero: 1, fecha: HOY }, productor: PROVEEDOR });
  const c = abrir('(panel)/acopio/microlotes/page.tsx', {}, [...ACOPIO, { tabla: 'microlotes_acopio', datos: Array.from({ length: 1001 }, (_, i) => ml(i + 1)) }]);
  assert.equal(cifra(c, 'Pendientes de laboratorio'), '1001');
});
test('Acopio › Cuentas: con 1.001 productores, por pagar y nombres salen completos', () => {
  const saldos = Array.from({ length: 1001 }, (_, i) => ({ proveedor_id: uuid(i + 1), moneda: 'BOB', por_pagar_cts: 100, a_favor_cts: 0, saldo_cts: 100, cuentas_abiertas: 1, vencidas: 0, con_avisos: 0, pagadas_con_aviso: 0, ultimo_movimiento: HOY }));
  const c = abrir('(panel)/acopio/cuentas/page.tsx', {}, [...ACOPIO, { tabla: 'proveedores', datos: Array.from({ length: 1001 }, (_, i) => ({ ...PROVEEDOR, id: uuid(i + 1), codigo: `PM-${i + 1}` })) }], { saldos_productores_acopio: saldos });
  assert.equal(veces(c, '/acopio/cuentas/00000000'), 1001);
  assert.ok(c.includes('Productor de prueba (PM-1001)'), 'el último productor quedó sin nombre');
  assert.ok(c.includes('1.001,00'), 'el total por pagar no suma los 1.001 saldos');
});

/** Base mínima: aplica los filtros de igualdad y de lista y entrega hasta 1.000 filas, como la real. `falla` es la tabla que no responde. */
function base(datos: Record<string, object[]>, falla?: string) {
  const consulta = (tabla: string) => {
    let filas = datos[tabla] as Record<string, unknown>[] ?? [], desde = 0, hasta = 999, larga = false, una = false;
    const q: unknown = new Proxy({}, { get: (_, m: string) => {
      if (m === 'then') return (listo: (r: unknown) => void) => listo(tabla === falla || larga ? { data: null, error: { message: 'corte', code: '57014' } }
        : { data: una ? filas[0] ?? null : filas.slice(desde, Math.min(hasta + 1, desde + 1000)), error: null });
      return (...a: never[]) => {
        if (m === 'range') [desde, hasta] = a;
        if (m === 'limit') hasta = a[0]! - 1;
        if (m === 'maybeSingle') una = true;
        if (m === 'eq') filas = filas.filter((f) => !(a[0]! in f) || f[a[0]!] === a[1]);
        if (m === 'in') { larga = (a[1] as string[]).length > 250; filas = filas.filter((f) => (a[1] as string[]).includes(f[a[0]!] as string)); }
        return q;
      };
    } });
    return q;
  };
  return { from: consulta, rpc: consulta } as never;
}
register('./cargadorTsx.mjs', import.meta.url);
const { leerCarteraClientes, leerCarteraProveedores } = await import('../src/lib/carterasServidor.ts');
const { leerCuentaProductor } = await import('../src/lib/acopioPagosServidor.ts');
const { leerBoletasParaLiquidar } = await import('../src/lib/acopioLiquidacionServidor.ts');

test('Cuentas por pagar: un flete pagado hace más de 1.000 pagos no vuelve a figurar como deuda; las facturas abiertas suman todas', async () => {
  const pagos = Array.from({ length: 1001 }, (_, i) => ({ id: uuid(i), numero: 1001 - i, origen_id: i === 1000 ? uuid(77) : null, estado: 'pagado', monto: 500 }));
  const flete = { id: uuid(77), numero: 1, tercero_id: uuid(1), fecha: HOY, estado: 'aprobada', viajes: 1, total: 500 };
  const { documentos } = await leerCarteraProveedores(base({ erp_fletes_lista: [flete], erp_pagos_lista: pagos }), HOY);
  assert.deepEqual(documentos.map((d) => [d.pagado, d.saldo]), [[500, 0]]);
  const facturas = Array.from({ length: 1001 }, (_, i) => ({ id: uuid(i), tercero_id: uuid(1), cliente: 'Cliente de prueba', moneda: 'BOB', estado: 'emitida', saldo: 10, vence: HOY }));
  const [cliente] = await leerCarteraClientes(base({ erp_facturas_lista: facturas }), HOY);
  assert.deepEqual([cliente!.documentos, cliente!.saldo], [1001, 10_010]);
});
test('Acopio: cuenta del productor con 1.001 pagos aplicados: nada queda «sin aplicar»; si falla, es un error', async () => {
  const datos = {
    proveedores: [PROVEEDOR],
    pagos_acopio: Array.from({ length: 1001 }, (_, i) => ({ id: uuid(i), numero: i, monto_cts: 100, anulado_en: null, proveedor_id: PROVEEDOR.id })),
    aplicaciones_pago_acopio: Array.from({ length: 1001 }, (_, i) => ({ id: i, pago_id: uuid(i), cuenta_id: uuid(1), monto_pago_cts: 100, monto_cts: 100, anulada_en: null, aplicado_en: hace(0) })),
  };
  const { datos: c } = await leerCuentaProductor(base(datos), PROVEEDOR.id);
  assert.equal(c!.pagos.length, 1001);
  assert.equal(c!.pagos.reduce((s, p) => s + p.disponible_cts, 0), 0);
  const f = await leerCuentaProductor(base(datos, 'aplicaciones_pago_acopio'), PROVEEDOR.id);
  assert.equal(f.datos, null); assert.ok(f.error);
});
test('Acopio: al liquidar 200 boletas con 1.200 microlotes no falta ninguno ni se ofrece uno ya liquidado', async () => {
  const boletas = Array.from({ length: 200 }, (_, i) => ({ id: uuid(i), numero: i, fecha: HOY, neto_kg: 600, proveedor_id: PROVEEDOR.id }));
  const mls = Array.from({ length: 1200 }, (_, i) => ({ id: uuid(10_000 + i), codigo: `ML-${i}`, boleta_id: uuid(i % 200), numero: i, kg: 100, estado: 'liberado', clase_id: null, clase: null }));
  const r = await leerBoletasParaLiquidar(base({ boletas_acopio: boletas, microlotes_acopio: mls,
    lineas_liquidacion_acopio: [{ microlote_id: uuid(11_199), liquidacion_id: uuid(5), activa: true, liquidacion: { numero: 7, estado: 'aprobada' } }] }), PROVEEDOR.id, null);
  const todos = r.flatMap((b) => b.microlotes);
  assert.equal(todos.length, 1200);
  assert.deepEqual(todos.filter((m) => m.liquidacion).map((m) => m.id), [uuid(11_199)]);
});

for (const total of [201, 1001]) test(`Acopio: «Liquidar» ofrece las ${total} boletas del productor, con el precio pactado de la más antigua`, async () => {
  const boletas = Array.from({ length: total }, (_, i) => ({ id: uuid(i), numero: total - i, fecha: HOY, neto_kg: 100, proveedor_id: PROVEEDOR.id }));
  const mls = boletas.map((b, i) => ({ id: uuid(10_000 + i), codigo: `ML-${i}`, boleta_id: b.id, numero: 1, kg: 100, estado: 'liberado', clase_id: null, clase: null }));
  const r = await leerBoletasParaLiquidar(base({ boletas_acopio: boletas, microlotes_acopio: mls,
    acopio_precios_pactados: [{ boleta_id: uuid(total - 1), precio_kg: 9, moneda: 'BOB', motivo: 'Prueba' }] }), PROVEEDOR.id, null);
  assert.equal(r.length, total);
  assert.equal(r.at(-1)!.numero, 1);
  assert.equal(r.at(-1)!.microlotes[0]!.pactado?.precio_kg, 9);
});

// ERP · Ventas, Compras, Pagos y Cobros. Antes, desde la fila 1.001 no se veían ni se contaban.
const YO = { erp_yo: { acceso: true, registra: true, paga: true, fletes: true, cargo: 'contadora' }, erp_yo_ventas: { ve: true, vende: true, factura: true } };
const venta = (n: number, estado: string) => ({ id: uuid(n), numero: n, tipo: 'nacional', documento: 'contrato', tercero_id: uuid(1), cliente: `Cliente V${n}`, toneladas: 1, facturado_t: 0, moneda: 'BOB', precio_t: 100, forma_pago: 'contado', facturacion: 'camion', flete: 'cliente', estado, registrado_en: hace(1) });
test('ERP › Ventas: entre 1.001, la más antigua sin aprobar cuenta y sale primera', () => {
  const ventas = Array.from({ length: 1001 }, (_, i) => venta(1001 - i, i === 1000 ? 'registrada' : 'aprobada'));
  const c = abrir('(panel)/erp/ventas/page.tsx', {}, [], { ...YO, erp_ventas_lista: ventas, erp_facturas_lista: [] });
  assert.equal(new Set(c.match(/Cliente V\d+/g)).size, 1001);
  assert.ok(c.indexOf('Cliente V1"') < c.indexOf('Cliente V1001"'), 'lo que espera aprobación va primero');
});
test('ERP › Compras: la compra 1.001 está en la lista', () => {
  const compra = (n: number) => ({ id: uuid(n), numero: n, fecha: HOY, proveedor: `Proveedor C${n}`, tercero_id: uuid(1), area: null, solicitante: null, con_oc: false, moneda: 'BOB', forma_pago: 'contado', plazo_dias: null, con_factura: false, total: 10, estado: 'recibida', registrado_por: 'Prueba', motivo: null, pagado: 0, puedo_aprobar: false, tipo: 'bien', recibido: 10 });
  const c = abrir('(panel)/erp/compras/page.tsx', {}, [], { ...YO, erp_compras_lista: Array.from({ length: 1001 }, (_, i) => compra(1001 - i)) });
  assert.equal(new Set(c.match(/Proveedor C\d+/g)).size, 1001);
});
test('ERP › Nuevo pago: un flete pagado hace más de 1.000 pagos figura como pagado', () => {
  const pagos = Array.from({ length: 1001 }, (_, i) => ({ id: uuid(i), numero: 1001 - i, tipo: 'pago', origen_id: i === 1000 ? uuid(77_000) : null, estado: 'pagado', monto: 500, moneda: 'BOB', fecha: HOY }));
  const c = abrir('(panel)/erp/pagos/page.tsx', { nuevo: '1' }, [], { ...YO, erp_pagos_lista: pagos, erp_fletes_lista: [{ id: uuid(77_000), numero: 5, tercero_id: uuid(1), viajes: 1, total: 500, estado: 'aprobada' }] });
  assert.match(c, /"titulo":"Fletes F-5"[^}]*"monto":500,"pagado":500/);
});
test('ERP › Cobros: 1.001 facturas de un cliente y 1.001 cobros llegan completos; el cobro antiguo sin confirmar va primero', () => {
  const facturas = Array.from({ length: 1001 }, (_, i) => ({ id: uuid(i), numero: `FAC-${i + 1}`, numero_int: i + 1, tipo: 'nacional', venta_numero: 1, tercero_id: uuid(1), cliente: 'Cliente de prueba', fecha: HOY, moneda: 'BOB', tc: 1, total: 10, cobrado: 0, notas_credito: 0, saldo: 10, vence: HOY, dias_vencida: 0, estado: 'emitida' }));
  const c = abrir('(panel)/erp/cobros/page.tsx', { cliente: uuid(1) }, [], { ...YO, erp_facturas_lista: facturas });
  assert.equal(new Set(c.match(/FAC-\d+/g)).size, 1001);
  const cobro = (n: number) => ({ id: uuid(n), numero: n, tipo: 'cobro', tercero_id: uuid(1), cliente: `Pagador ${n}.`, fecha: HOY, moneda: 'BOB', recibido: 10, comision: 0, importe: 10, aplicado: 0, disponible: 10, medio: 'transferencia', cuenta: 'Banco', estado: n === 1 ? 'registrado' : 'confirmado', registrado_en: hace(1) });
  const t = abrir('(panel)/erp/tesoreria/cobros/page.tsx', {}, [], { ...YO, erp_cobros_lista: Array.from({ length: 1001 }, (_, i) => cobro(1001 - i)) });
  assert.ok(t.includes('Últimos 200 cobros de 1001'), 'la pantalla dice cuántos hay en total');
  assert.ok(t.indexOf('Pagador 1.') < t.indexOf('Pagador 1001.'));
  const suyos = abrir('(panel)/erp/cobros/page.tsx', { cliente: uuid(1) }, [], { ...YO, erp_facturas_lista: facturas.slice(0, 1), erp_cobros_lista: Array.from({ length: 1001 }, (_, i) => cobro(1001 - i)) });
  assert.ok(suyos.includes('Últimos 200 cobros y anticipos de 1001'), 'la cuenta del cliente también dice cuántos hay');
});

test('una lista larga de identificadores se reparte; si un grupo falla, no se entrega a medias', async () => {
  const grupos: number[] = [];
  const ids = Array.from({ length: 450 }, (_, i) => uuid(i));
  const r = await completasDe([...ids, ids[0]!], (g, d, h) => { grupos.push(g.length); return Promise.resolve({ data: g.slice(d, h + 1), error: null }); });
  assert.deepEqual(grupos, [200, 200, 50]);
  assert.deepEqual(r.data, ids);
  const f = await completasDe(ids, (g) => Promise.resolve(g.length === 50 ? { data: null, error: { message: 'corte', code: '57014' } } : { data: g, error: null }));
  assert.equal(f.data, null); assert.equal(f.error?.code, '57014');
});
test('una consulta rechazada por su largo es una lectura fallida, no una lista vacía', () => {
  for (const estado of [413, 414, 431]) assert.equal(esFallaDeLectura(estado, null), true);
  assert.equal(esFallaDeLectura(404, null), false);
});
