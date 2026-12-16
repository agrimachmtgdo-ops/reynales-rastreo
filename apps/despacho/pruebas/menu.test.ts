import { test } from 'node:test';
import assert from 'node:assert/strict';
import { activoDe, agregarReciente, barraPara, buscarEnlaces, ERP_GRUPOS, esNuevo, gruposBuscador, gruposPara, plegadosPorDefecto } from '../src/lib/menu.ts';
import {
  cambiaTaraAcopio, moduloActivo, modulosApagadosDe, permisosDe, registraPagosAcopio, veAcopio, veCuentasAcopio, type Modulo, type Perfil,
} from '../src/lib/perfiles.ts';

const de = (...perfiles: Perfil[]) => permisosDe(perfiles);
const hrefs = (...perfiles: Perfil[]) => gruposPara(de(...perfiles)).flatMap((g) => g.enlaces.map((e) => e.href));

test('cantidad de enlaces por perfil (tabla del plan)', () => {
  assert.equal(hrefs('administrador').length, 37); // menú de Finanzas ordenado (2026-12-16): salen Posición, Terceros y saldos, Compras, Tesorería y Cuentas bancarias (los reemplaza el ERP); menú C del ERP (2026-12-16): las 11 pantallas del ERP pasan a un solo enlace «ERP Finanzas»; + 3 del ERP fase 2 (ventas, cobros, control de despacho), + 8 del ERP fase 1 (compras y deudas), + Compras (Finanzas F2), + Posición y Terceros (Finanzas F1), + Tesorería (ERP E1), Datos de la empresa (Fase 0 B), Atención comercial, Acopio de maní (Fase 1 A) y Pagos a productores (Fase 1 D) y Tablero de producción (plan v2 P2) y Reportes de producción (P3) y Envasado y Trazabilidad (obs. 44 y 51)
  assert.ok(hrefs('administrador').includes('/empresa'));
  assert.ok(!hrefs('gerencia').includes('/empresa'), 'solo el administrador cambia los datos de la empresa');
  assert.equal(hrefs('gerencia').length, 33); // − 5 enlaces antiguos de Finanzas; menú C: un solo enlace del ERP; + 3 del ERP fase 2, + 8 del ERP fase 1 // + Trazabilidad (gerencia no opera la planta: no ve Envasado)
  assert.equal(hrefs('logistica').length, 13); // menú C: Fletes y Control de despacho pasan al enlace «ERP Finanzas»; + Fletes (ERP fase 1), + Control de despacho (ERP fase 2)
  assert.equal(hrefs('comercial').length, 16); // menú C: Terceros, Ventas y Cobros pasan al enlace «ERP Finanzas»; + Registro de terceros (ERP fase 1), + Ventas y Cobros (ERP fase 2)
  assert.equal(hrefs('almacen').length, 8);
  assert.equal(hrefs('produccion').length, 17); // + Envasado y Trazabilidad
  assert.equal(hrefs('tesoreria').length, 5); // − 5 enlaces antiguos de Finanzas
});

test('grupos en orden del proceso', () => {
  assert.deepEqual(gruposPara(de('administrador')).map((g) => g.titulo), ['Inicio', 'Comercial', 'Despacho', 'Producción', 'Control', 'Mantenimiento', 'Materia prima', 'Finanzas', 'Análisis', 'Configuración']);
});

test('tesorería ve su trabajo y nada de planta', () => {
  // Fase 1 · D · los pagos a productores de maní van en Finanzas (con el acopio prendido; acá los módulos de la prueba lo están).
  assert.deepEqual(hrefs('tesoreria'), ['/pedidos', '/cobranzas', '/acopio/cuentas', '/tipo-cambio', '/reportes']);
});

test('ajustes del tablero solo administración y logística; usuarios solo administración', () => {
  assert.ok(hrefs('logistica').includes('/ajustes-tablero'));
  assert.ok(!hrefs('gerencia').includes('/ajustes-tablero'));
  assert.ok(!hrefs('gerencia').includes('/usuarios'));
});

test('varios perfiles suman enlaces', () => {
  const uno = new Set([...hrefs('almacen'), ...hrefs('tesoreria')]);
  assert.deepEqual(new Set(hrefs('almacen', 'tesoreria')), uno);
});

test('la cuenta planta solo ve Turnos y Envasado', () => {
  assert.deepEqual(hrefs('planta'), ['/planta', '/planta/envasar-silo']);
  assert.equal(activoDe('/planta/turno/3', gruposPara(de('planta')).flatMap((g) => g.enlaces)), '/planta');
  assert.equal(activoDe('/planta/envasar-silo', gruposPara(de('planta')).flatMap((g) => g.enlaces)), '/planta/envasar-silo');
});

test('obs. 44 y 51: Envasado y Trazabilidad en Producción, según permisos', () => {
  const produccion = gruposPara(de('produccion')).find((g) => g.titulo === 'Producción')!.enlaces.map((e) => e.href);
  assert.deepEqual(produccion, ['/produccion/tablero', '/produccion/reportes', '/produccion/turnos', '/produccion/envasado', '/produccion', '/produccion/trazabilidad']);
  assert.ok(!hrefs('gerencia').includes('/produccion/envasado'), 'gerencia no envasa');
  assert.ok(hrefs('gerencia').includes('/produccion/trazabilidad'));
  assert.ok(!hrefs('almacen').includes('/produccion/trazabilidad') && !hrefs('comercial').includes('/produccion/envasado'));
  const e = gruposPara(de('administrador')).flatMap((g) => g.enlaces);
  assert.equal(activoDe('/produccion/envasado', e), '/produccion/envasado');
  assert.equal(activoDe('/produccion/trazabilidad', e), '/produccion/trazabilidad');
  const b = (t: string) => buscarEnlaces(gruposPara(de('administrador')), t).map((r) => r.href);
  assert.equal(b('envas')[0], '/produccion/envasado');
  assert.equal(b('trazab')[0], '/produccion/trazabilidad');
});

test('sección activa: la ruta más larga gana', () => {
  const e = gruposPara(de('administrador')).flatMap((g) => g.enlaces);
  assert.equal(activoDe('/', e), '/');
  assert.equal(activoDe('/pedidos/12', e), '/pedidos');
  assert.equal(activoDe('/pedidos/cotizaciones/5/proforma', e), '/pedidos/cotizaciones');
  assert.equal(activoDe('/almacen/estiba/pagar', e), '/almacen/estiba');
  assert.equal(activoDe('/almacen/precintos', e), '/almacen');
  assert.equal(activoDe('/misiones/bloqueos', e), '/misiones/bloqueos');
  assert.equal(activoDe('/produccion', e), '/produccion');
  assert.equal(activoDe('/produccion/turnos/4', e), '/produccion/turnos');
  assert.equal(activoDe('/produccion/materia-prima', e), '/produccion/recepciones');
  assert.equal(activoDe('/planta', e), '/produccion/turnos');
  assert.equal(activoDe('/cumplimiento', e), '/reportes');
  assert.equal(activoDe('/catalogos/cuentas-bancarias', e), '/catalogos'); // ya no tiene enlace propio en el menú
  assert.equal(activoDe('/catalogos/rutas', e), '/catalogos');
  assert.equal(activoDe('/precios/mercado', e), '/precios');
  assert.equal(activoDe('/pedidosx', e), null);
});

test('barra inferior según el perfil principal', () => {
  const barra = (...p: Perfil[]) => { const x = de(...p); return barraPara(x, gruposPara(x)).map((e) => e.href); };
  assert.deepEqual(barra('administrador'), ['/', '/pedidos', '/programa', '/misiones']);
  assert.deepEqual(barra('comercial'), ['/pedidos', '/pedidos/cotizaciones', '/comercial/whatsapp', '/comercial/tareas']);
  assert.deepEqual(barra('almacen'), ['/almacen', '/programa', '/lotes', '/produccion/recepciones']);
  assert.deepEqual(barra('produccion'), ['/produccion/turnos', '/produccion/recepciones', '/lotes', '/produccion/silos']);
  assert.deepEqual(barra('tesoreria'), ['/cobranzas', '/pedidos', '/tipo-cambio', '/reportes']);
  // Logística manda sobre comercial.
  assert.deepEqual(barra('comercial', 'logistica'), ['/', '/programa', '/misiones', '/almacen']);
  assert.deepEqual(barra('planta'), ['/planta', '/planta/envasar-silo']);
});

test('grupos plegados por defecto solo con menú largo', () => {
  assert.deepEqual(plegadosPorDefecto(gruposPara(de('administrador'))), ['Control', 'Materia prima', 'Finanzas', 'Configuración']); // ERP tiene un solo enlace: no se pliega
  // Con «Atención» comercial pasa de 14 a 15 enlaces: Finanzas empieza plegado en la computadora.
  assert.deepEqual(plegadosPorDefecto(gruposPara(de('comercial'))), ['Finanzas']); // ERP fase 2: comercial ve terceros, ventas y cobros
  // Con «Reportes de producción» (P3) producción pasa a 15 enlaces: Control y Materia prima empiezan plegados.
  assert.deepEqual(plegadosPorDefecto(gruposPara(de('produccion'))), ['Control', 'Materia prima']);
});

test('etiqueta nuevo con fecha límite', () => {
  const cot = gruposPara(de('administrador'))[1]!.enlaces[0]!;
  assert.equal(esNuevo(cot, '2026-12-11'), true);
  assert.equal(esNuevo(cot, '2027-01-12'), false);
});

test('buscador: sin acentos, por nombre, palabra o grupo', () => {
  const g = gruposPara(de('administrador'));
  const b = (t: string) => buscarEnlaces(g, t).map((r) => r.href);
  assert.equal(b('cobr')[0], '/cobranzas');
  assert.equal(b('almacen')[0], '/almacen');
  assert.equal(b('BALANCE')[0], '/produccion/balance');
  assert.ok(b('silos').includes('/produccion/silos'));
  assert.ok(b('envios').includes('/programa'));
  assert.ok(b('finanzas').includes('/tipo-cambio'));
  assert.deepEqual(b('zzz'), []);
  assert.equal(b('').length, 37);
  assert.equal(b('empresa')[0], '/empresa');
  // Tesorería no encuentra lo que no ve.
  assert.deepEqual(buscarEnlaces(gruposPara(de('tesoreria')), 'usuarios'), []);
});

test('recientes: sin repetir, la más nueva primero, máximo 5', () => {
  let l: string[] = [];
  for (const h of ['/a', '/b', '/c', '/a', '/d', '/e', '/f']) l = agregarReciente(l, h);
  assert.deepEqual(l, ['/f', '/e', '/d', '/a', '/c']);
});

test('un módulo apagado en esta base esconde sus enlaces (Fase 0 · parte C)', () => {
  const sin = (...m: Modulo[]) => gruposPara(permisosDe(['administrador'], m)).flatMap((g) => g.enlaces.map((e) => e.href));
  // Todo prendido: igual que hoy.
  assert.deepEqual(sin(), hrefs('administrador'));
  const sinWa = sin('whatsapp', 'inteligencia_mercado');
  assert.equal(sinWa.length, 34); // incluye «Datos de la empresa» (Fase 0 B), que no es de ningún módulo
  assert.ok(!sinWa.includes('/comercial/whatsapp') && !sinWa.includes('/comercial/compradores'));
  assert.ok(sinWa.includes('/pedidos') && sinWa.includes('/comercial/prospectos'));
  const sinPlanta = sin('planta');
  assert.ok(!sinPlanta.some((h) => h.startsWith('/produccion')));
  assert.ok(sinPlanta.includes('/lotes'), 'Lotes es de despacho y planta: queda');
  const sinDespacho = sin('despacho');
  assert.deepEqual(['/programa', '/misiones', '/almacen', '/almacen/estiba', '/misiones/bloqueos'].filter((h) => sinDespacho.includes(h)), []);
  assert.ok(!sin('alarmas').includes('/pendientes'));
  // Un grupo que queda vacío desaparece.
  const comercialSolo = gruposPara(permisosDe(['comercial'], ['comercial', 'whatsapp', 'inteligencia_mercado'])).map((g) => g.titulo);
  assert.ok(comercialSolo.includes('Comercial'), 'Pedidos sigue en Comercial');
  const produccion = gruposPara(permisosDe(['produccion'], ['planta'])).map((g) => g.titulo);
  assert.ok(!produccion.includes('Producción') && !produccion.includes('Control') && !produccion.includes('Mantenimiento'));
});

test('acopio: cerrado salvo que su fila diga activo = true, como acopio_activo() en la base', () => {
  // La web publicada antes de la migración (Yacuiba sin la fila del acopio) no muestra el acopio.
  const sinFila = permisosDe(['administrador'], modulosApagadosDe([{ modulo: 'despacho', activo: true }]));
  assert.equal(moduloActivo(sinFila, 'acopio'), false);
  assert.equal(moduloActivo(sinFila, 'despacho'), true);
  assert.ok(!gruposPara(sinFila).flatMap((g) => g.enlaces).some((e) => e.href === '/acopio'));
  for (const activo of [false, null, 'true', 1, undefined]) {
    assert.equal(moduloActivo(permisosDe(['administrador'], modulosApagadosDe([{ modulo: 'acopio', activo }])), 'acopio'), false, String(activo));
  }
  const prendido = permisosDe(['administrador'], modulosApagadosDe([{ modulo: 'acopio', activo: true }]));
  assert.equal(moduloActivo(prendido, 'acopio'), true);
  assert.ok(gruposPara(prendido).flatMap((g) => g.enlaces).some((e) => e.href === '/acopio'));
});

test('acopio: quién lo ve (páginas y PDF) y quién cambia el peso del saco vacío', () => {
  for (const p of ['administrador', 'gerencia', 'almacen', 'produccion'] as Perfil[]) assert.equal(veAcopio(de(p)), true, p);
  for (const p of ['logistica', 'comercial', 'tesoreria', 'planta'] as Perfil[]) assert.equal(veAcopio(de(p)), false, p);
  assert.equal(veAcopio(de('comercial', 'almacen')), true);
  for (const p of ['administrador', 'gerencia'] as Perfil[]) assert.equal(cambiaTaraAcopio(de(p)), true, p);
  for (const p of ['almacen', 'produccion', 'logistica'] as Perfil[]) assert.equal(cambiaTaraAcopio(de(p)), false, p);
});

test('acopio de maní: solo con el módulo «acopio» prendido (Fase 1 · A)', () => {
  const ve = (m: Modulo[], ...perfiles: Perfil[]) => gruposPara(permisosDe(perfiles, m)).flatMap((g) => g.enlaces.map((e) => e.href)).includes('/acopio');
  // Apagado (como en Yacuiba): nadie lo ve.
  for (const p of ['administrador', 'gerencia', 'almacen', 'produccion'] as Perfil[]) assert.equal(ve(['acopio'], p), false, p);
  // Prendido: lo ven quienes reciben en planta, gerencia y el administrador.
  for (const p of ['administrador', 'gerencia', 'almacen', 'produccion'] as Perfil[]) assert.equal(ve([], p), true, p);
  for (const p of ['logistica', 'comercial', 'tesoreria'] as Perfil[]) assert.equal(ve([], p), false, p);
  // Va en Materia prima, junto a Recepciones.
  const planta = gruposPara(permisosDe(['produccion'])).find((g) => g.titulo === 'Materia prima')!.enlaces.map((e) => e.href);
  assert.equal(planta.indexOf('/acopio'), planta.indexOf('/produccion/recepciones') + 1);
  assert.equal(activoDe('/acopio/productores', gruposPara(permisosDe(['produccion'])).flatMap((g) => g.enlaces)), '/acopio');
});

test('lista de módulos apagados desde configuracion_modulos', () => {
  // Sin la tabla (o sin poder leerla): los módulos de siempre cuentan prendidos; el acopio, apagado.
  assert.deepEqual(modulosApagadosDe(null), ['acopio']);
  assert.deepEqual(modulosApagadosDe([]), ['acopio']);
  assert.deepEqual(modulosApagadosDe([{ modulo: 'whatsapp', activo: true }]), ['acopio']);
  assert.deepEqual(modulosApagadosDe([{ modulo: 'whatsapp', activo: false }, { modulo: 'otro', activo: false }, { modulo: 'planta', activo: null }]), ['acopio', 'whatsapp']);
  assert.deepEqual(modulosApagadosDe([{ modulo: 'acopio', activo: true }]), []);
  assert.equal(moduloActivo(permisosDe(['administrador'], ['alarmas']), 'alarmas'), false);
  assert.equal(moduloActivo(permisosDe(['administrador']), 'alarmas'), true);
});

test('dinero de la estiba: solo gerencia y el administrador (logística y almacén ven sacos, no montos)', () => {
  assert.equal(de('administrador').manejaDineroEstiba, true);
  assert.equal(de('gerencia').manejaDineroEstiba, true);
  assert.equal(de('logistica').manejaDineroEstiba, false);
  assert.equal(de('almacen').manejaDineroEstiba, false);
  assert.equal(de('comercial').manejaDineroEstiba, false);
  assert.equal(de('logistica').veCostos, true, 'el costo del flete no cambia');
});

test('pagos a productores (Fase 1 · D): quién ve, quién registra y solo con el acopio prendido', () => {
  for (const p of ['administrador', 'gerencia', 'produccion', 'tesoreria'] as Perfil[]) assert.equal(veCuentasAcopio(de(p)), true, p);
  for (const p of ['almacen', 'logistica', 'comercial', 'planta'] as Perfil[]) assert.equal(veCuentasAcopio(de(p)), false, p);
  for (const p of ['administrador', 'tesoreria'] as Perfil[]) assert.equal(registraPagosAcopio(de(p)), true, p);
  // Gerencia anula pagos, no los registra (separación de funciones); producción y almacén tampoco.
  for (const p of ['gerencia', 'produccion', 'almacen', 'logistica', 'comercial'] as Perfil[]) assert.equal(registraPagosAcopio(de(p)), false, p);
  const ve = (m: Modulo[], ...perfiles: Perfil[]) => gruposPara(permisosDe(perfiles, m)).flatMap((g) => g.enlaces.map((e) => e.href)).includes('/acopio/cuentas');
  for (const p of ['administrador', 'gerencia', 'produccion', 'tesoreria'] as Perfil[]) {
    assert.equal(ve([], p), true, p);
    assert.equal(ve(['acopio'], p), false, `${p} con el acopio apagado`);
  }
  assert.equal(ve([], 'almacen'), false);
  // Va en Finanzas, junto a Cobranzas; dentro de sus páginas el menú marca «Pagos a productores», no «Acopio de maní».
  const finanzas = gruposPara(permisosDe(['tesoreria'])).find((g) => g.titulo === 'Finanzas')!.enlaces.map((e) => e.href);
  assert.equal(finanzas.indexOf('/acopio/cuentas'), finanzas.indexOf('/cobranzas') + 1);
  assert.equal(activoDe('/acopio/cuentas/123', gruposPara(permisosDe(['gerencia'])).flatMap((g) => g.enlaces)), '/acopio/cuentas');
});

test('Atención comercial: un enlace; Llamadas y Rescate marcan «Atención»', () => {
  const enlaces = gruposPara(de('comercial')).flatMap((g) => g.enlaces);
  assert.ok(enlaces.some((e) => e.href === '/comercial/atencion'));
  assert.equal(activoDe('/comercial/llamadas', enlaces), '/comercial/atencion');
  assert.equal(activoDe('/comercial/rescate', enlaces), '/comercial/atencion');
  assert.ok(!hrefs('logistica').includes('/comercial/atencion'));
});

test('menú C del ERP: un solo enlace «ERP Finanzas», marcado en todo /erp, y cada pantalla en el buscador', () => {
  const erp = (...p: Perfil[]) => (gruposPara(de(...p)).find((g) => g.titulo === 'Finanzas')?.enlaces ?? []).filter((e) => e.seccion === '/erp');
  assert.deepEqual(erp('administrador').map((e) => [e.href, e.texto]), [['/erp/firmas', 'ERP Finanzas']]);
  assert.deepEqual(erp('logistica').map((e) => e.href), ['/erp/fletes'], 'logística entra por Fletes');
  assert.deepEqual(erp('comercial').map((e) => e.href), ['/erp/ventas'], 'comercial entra por Ventas');
  assert.deepEqual(erp('almacen'), [], 'almacén no ve el ERP');
  const enlaces = gruposPara(de('administrador')).flatMap((g) => g.enlaces);
  for (const r of ['/erp', '/erp/pagos', '/erp/pagos/x', '/erp/conciliacion']) assert.equal(activoDe(r, enlaces), '/erp/firmas', r);
  assert.equal(activoDe('/erpx', enlaces), null);
  // Buscador: cada pantalla del ERP, con el mismo nombre de su pestaña.
  const g = gruposBuscador(de('administrador'));
  assert.equal(buscarEnlaces(g, 'pagos y')[0]?.href, '/erp/pagos');
  assert.equal(buscarEnlaces(g, 'concilia')[0]?.href, '/erp/conciliacion');
  assert.equal(activoDe('/erp/pagos', g.flatMap((x) => x.enlaces)), '/erp/pagos');
  assert.equal(buscarEnlaces(gruposBuscador(de('logistica')), 'ventas').length, 0);
  // Menú de Finanzas ordenado (2026-12-16): «ERP Finanzas» primero, luego Cobranzas y Tipo de cambio; sin los enlaces antiguos.
  assert.deepEqual(gruposPara(de('gerencia')).find((x) => x.titulo === 'Finanzas')!.enlaces.map((e) => e.texto),
    ['ERP Finanzas', 'Cobranzas', 'Pagos a productores', 'Tipo de cambio']);
  for (const h of ['/finanzas', '/finanzas/terceros', '/finanzas/compras', '/tesoreria', '/catalogos/cuentas-bancarias']) {
    assert.ok(!hrefs('administrador').includes(h), h);
  }
  // Un nombre por pantalla y ninguna repetida entre pestañas.
  const hrefsErp = ERP_GRUPOS.flatMap((x) => x.enlaces.map((e) => e.href));
  assert.equal(new Set(hrefsErp).size, hrefsErp.length);
});
