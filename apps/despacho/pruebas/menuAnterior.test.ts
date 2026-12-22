import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
  activoDe, activoEnBarra, agregarReciente, barraPara, buscarEnlaces, ERP_GRUPOS, erpGruposPara, esNuevo, gruposBuscador, gruposPara,
  mismoEnlace, plegadosPorDefecto, veFinanzasErp,
} from '../src/lib/menuAnterior.ts';
import {
  cambiaTaraAcopio, moduloActivo, modulosApagadosDe, permisosDe, registraPagosAcopio, veAcopio, veCuentasAcopio, type Modulo, type Perfil,
} from '../src/lib/perfiles.ts';

/** Permisos con todos los módulos prendidos (acopio incluido) y, si se pasa, el cargo del ERP. */
const con = (cargo: string | null, ...perfiles: Perfil[]) => permisosDe(perfiles, [], cargo);
const de = (...perfiles: Perfil[]) => permisosDe(perfiles);
const hrefsCon = (cargo: string | null, ...perfiles: Perfil[]) => gruposPara(con(cargo, ...perfiles)).flatMap((g) => g.enlaces.map((e) => e.href));
const hrefs = (...perfiles: Perfil[]) => hrefsCon(null, ...perfiles);
const titulos = (cargo: string | null, ...perfiles: Perfil[]) => gruposPara(con(cargo, ...perfiles)).map((g) => g.titulo);
const grupo = (titulo: string, cargo: string | null, ...perfiles: Perfil[]) =>
  (gruposPara(con(cargo, ...perfiles)).find((g) => g.titulo === titulo)?.enlaces ?? []).map((e) => e.href);

test('plan v2: ocho grupos por proceso, en este orden', () => {
  assert.deepEqual(titulos('gerente_general', 'administrador'),
    ['Inicio', 'Comercial', 'Despacho', 'Producción', 'Báscula y almacén', 'Control de producción', 'Finanzas', 'Configuración']);
  assert.ok(!titulos('gerente_general', 'administrador').includes('Planta'), 'el grupo se llama Producción');
});

test('plan v2: cada pantalla en su proceso', () => {
  assert.deepEqual(grupo('Inicio', 'gerente_general', 'administrador'), ['/', '/pendientes', '/reportes']);
  assert.deepEqual(grupo('Comercial', null, 'comercial'),
    ['/comercial/whatsapp', '/comercial/atencion', '/pedidos', '/pedidos/cotizaciones', '/comercial/compradores', '/comercial/prospectos', '/precios', '/comercial/tareas', '/erp/ventas-locales', '/erp/terceros']);
  // Estiba y Bloqueos de ruta pasan a Despacho; Fletes por pagar aparece para quien liquida fletes sin ver el ERP completo.
  assert.deepEqual(grupo('Despacho', 'despacho', 'logistica'), ['/programa', '/misiones', '/almacen/estiba', '/misiones/bloqueos', '/erp/fletes']);
  assert.deepEqual(grupo('Despacho', 'gerente_general', 'administrador'), ['/programa', '/misiones', '/almacen/estiba', '/misiones/bloqueos']);
  // Producción: plan, turnos, centro de control (IoT E1), envasado, parte diario, lotes, trazabilidad y mantenimiento.
  assert.deepEqual(grupo('Producción', null, 'produccion'),
    ['/produccion', '/produccion/turnos', '/produccion/por-aprobar', '/produccion/centro-control', '/produccion/envasado', '/produccion/parte', '/lotes', '/produccion/trazabilidad', '/produccion/mantenimiento']);
  // Báscula y almacén: recepciones, almacén, portería, conteo de silos y el acopio (solo con su módulo prendido).
  assert.deepEqual(grupo('Báscula y almacén', null, 'produccion'), ['/produccion/recepciones', '/almacen', '/erp/ventas-locales/carga', '/porteria', '/produccion/silos', '/acopio']);
  assert.deepEqual(grupo('Control de producción', null, 'gerencia'), ['/produccion/tablero', '/produccion/balance', '/produccion/reportes']);
  assert.deepEqual(grupo('Configuración', 'gerente_general', 'administrador'), ['/catalogos', '/ajustes-tablero', '/usuarios', '/empresa']);
  // Ninguna pantalla se pierde: se reubican (las que aún no tienen datos también).
  for (const h of ['/produccion/mantenimiento', '/produccion/silos', '/produccion/parte', '/produccion', '/misiones/bloqueos', '/comercial/atencion']) {
    assert.ok(hrefsCon('gerente_general', 'administrador').includes(h), h);
  }
});

test('equipo de Yacuiba con sus perfiles y cargos del plan v2', () => {
  // Ronald: administrador y gerente general (todo).
  assert.equal(hrefsCon('gerente_general', 'administrador').length, 41); // + Centro de control (IoT E1) + Portería + Carga de ventas locales + Bandeja de aprobación
  // Maribel (jefa adm. financiera) y Rosalía (contadora): tesorería con cargo del ERP.
  assert.deepEqual(hrefsCon('jefe_adm_financiero', 'tesoreria'), ['/reportes', '/pedidos', '/erp/firmas', '/tipo-cambio', '/cobranzas', '/acopio/cuentas']);
  assert.deepEqual(hrefsCon('contadora', 'tesoreria'), ['/reportes', '/pedidos', '/erp', '/tipo-cambio', '/cobranzas', '/acopio/cuentas']);
  // Tatiana (despacho): sus envíos, estiba y fletes por pagar; nada de dinero de ventas.
  assert.deepEqual(hrefsCon('despacho', 'logistica'),
    ['/', '/reportes', '/programa', '/misiones', '/almacen/estiba', '/misiones/bloqueos', '/erp/fletes', '/catalogos', '/ajustes-tablero']);
  // Edwin (producción y almacén): pesa y carga; no ve Comercial ni el ERP.
  const edwin = titulos(null, 'produccion', 'almacen');
  assert.deepEqual(edwin, ['Inicio', 'Producción', 'Báscula y almacén', 'Finanzas', 'Configuración']);
  assert.deepEqual(grupo('Finanzas', null, 'produccion', 'almacen'), ['/acopio/cuentas']);
  // Isabel (comercial): solo Comercial, más Cobranzas anterior mientras se cargan los saldos iniciales.
  assert.deepEqual(titulos(null, 'comercial'), ['Inicio', 'Comercial', 'Finanzas']);
  assert.deepEqual(grupo('Finanzas', null, 'comercial'), ['/cobranzas']);
});

test('ERP Finanzas: lo ve el administrador o un cargo de finanzas, no el perfil gerencia sin cargo', () => {
  for (const c of ['gerente_general', 'jefe_adm_financiero', 'auxiliar_adm', 'contadora']) assert.equal(veFinanzasErp(con(c, 'tesoreria')), true, c);
  assert.equal(veFinanzasErp(con(null, 'administrador')), true);
  for (const c of [null, 'despacho', 'comercial']) assert.equal(veFinanzasErp(con(c, 'gerencia')), false, String(c));
  const erp = (cargo: string | null, ...p: Perfil[]) => gruposPara(con(cargo, ...p)).flatMap((g) => g.enlaces).filter((e) => e.seccion === '/erp');
  // Quien firma entra por «Por aprobar»; la contadora, por «Deudas y saldos».
  assert.deepEqual(erp('gerente_general', 'administrador').map((e) => [e.href, e.texto]), [['/erp/firmas', 'ERP Finanzas']]);
  assert.deepEqual(erp('contadora', 'tesoreria').map((e) => e.href), ['/erp']);
  assert.deepEqual(erp(null, 'gerencia'), []);
  assert.deepEqual(erp('despacho', 'logistica'), [], 'despacho ve Fletes por pagar en su grupo, no el ERP completo');
  // Fuera del ERP quedan los enlaces antiguos de Finanzas.
  for (const h of ['/finanzas', '/finanzas/terceros', '/finanzas/compras', '/tesoreria', '/catalogos/cuentas-bancarias']) {
    assert.ok(!hrefsCon('gerente_general', 'administrador').includes(h), h);
  }
  // Finanzas: ERP primero, Tipo de cambio se queda, Cobranzas como «anterior».
  assert.deepEqual(gruposPara(con('gerente_general', 'administrador')).find((g) => g.titulo === 'Finanzas')!.enlaces.map((e) => e.texto),
    ['ERP Finanzas', 'Tipo de cambio', 'Cobranzas anterior (consulta)', 'Pagos a productores']);
});

test('pestañas del ERP según el cargo', () => {
  const pestanas = (cargo: string | null, ...p: Perfil[]) => erpGruposPara(con(cargo, ...p)).map((g) => [g.titulo, g.enlaces.map((e) => e.href)]);
  const gg = pestanas('gerente_general', 'administrador');
  assert.deepEqual(gg.map(([t]) => t), ['Bandeja', 'Por pagar', 'Por cobrar', 'Caja y bancos', 'Posición y cierre', 'Terceros']);
  // La contadora registra pero no firma: su bandeja no tiene «Por aprobar».
  assert.deepEqual(pestanas('contadora', 'tesoreria')[0], ['Bandeja', ['/erp']]);
  // Despacho: solo fletes y control de despacho.
  assert.deepEqual(pestanas('despacho', 'logistica'), [['Por pagar', ['/erp/fletes']], ['Por cobrar', ['/erp/despacho']]]);
  // Gerencia sin cargo: solo Ventas locales (aprueba descuentos y créditos de la venta local).
  assert.deepEqual(pestanas(null, 'gerencia'), [['Por cobrar', ['/erp/ventas-locales']]]);
  // Una ruta por pantalla, sin repetir.
  const todas = ERP_GRUPOS.flatMap((g) => g.enlaces.map((e) => e.href));
  assert.equal(new Set(todas).size, todas.length);
});

test('la cuenta del guardia solo ve Portería; comercial no la ve', () => {
  assert.deepEqual(hrefs('porteria'), ['/porteria']);
  assert.deepEqual(barraPara(de('porteria')).map((e) => e.href), ['/porteria']);
  assert.ok(!hrefs('comercial').includes('/porteria'));
  assert.ok(hrefs('almacen').includes('/porteria'));
});

test('Comercio Exterior solo ve Expedientes en el menú anterior', () => {
  assert.deepEqual(hrefs('comercio_exterior'), ['/expedientes']);
  assert.deepEqual(barraPara(de('comercio_exterior')).map((e) => e.href), ['/expedientes']);
});

test('la cuenta planta solo ve Turnos y Envasado', () => {
  assert.deepEqual(hrefs('planta'), ['/planta', '/planta/envasar-silo']);
  assert.equal(activoDe('/planta/turno/3', gruposPara(de('planta')).flatMap((g) => g.enlaces)), '/planta');
  assert.equal(activoDe('/planta/envasar-silo', gruposPara(de('planta')).flatMap((g) => g.enlaces)), '/planta/envasar-silo');
});

test('sección activa: la ruta más larga gana', () => {
  const e = gruposPara(con('gerente_general', 'administrador')).flatMap((g) => g.enlaces);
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
  assert.equal(activoDe('/catalogos/cuentas-bancarias', e), '/catalogos');
  assert.equal(activoDe('/precios/mercado', e), '/precios');
  assert.equal(activoDe('/comercial/llamadas', e), '/comercial/atencion');
  for (const r of ['/erp', '/erp/pagos', '/erp/pagos/x', '/erp/conciliacion']) assert.equal(activoDe(r, e), '/erp/firmas', r);
  assert.equal(activoDe('/erpx', e), null);
  assert.equal(activoDe('/pedidosx', e), null);
});

test('barra inferior del celular según el perfil principal (plan v2)', () => {
  const barra = (cargo: string | null, ...p: Perfil[]) => barraPara(con(cargo, ...p)).map((e) => e.href);
  assert.deepEqual(barra('gerente_general', 'administrador'), ['/', '/comercial/whatsapp', '/misiones', '/erp/firmas']);
  assert.deepEqual(barra('despacho', 'logistica'), ['/programa', '/misiones', '/almacen/estiba', '/erp/fletes']);
  assert.deepEqual(barra(null, 'gerencia'), ['/', '/pendientes', '/pedidos', '/reportes']);
  assert.deepEqual(barra(null, 'comercial'), ['/comercial/whatsapp', '/pedidos', '/pedidos/cotizaciones', '/comercial/tareas']);
  assert.deepEqual(barra(null, 'produccion', 'almacen'), ['/produccion/turnos', '/produccion/recepciones', '/lotes', '/produccion/envasado']);
  assert.deepEqual(barra('contadora', 'tesoreria'), ['/erp', '/erp/pagos', '/erp/cuentas', '/tipo-cambio']);
  // Sin cargo del ERP, tesorería no ve sus pantallas: la barra omite lo que no ve.
  assert.deepEqual(barra(null, 'tesoreria'), ['/tipo-cambio']);
  assert.deepEqual(barra(null, 'planta'), ['/planta', '/planta/envasar-silo']);
});

test('barra inferior: el acceso activo es la pantalla más precisa; «Más» no repite lo de la barra', () => {
  const p = con('gerente_general', 'administrador');
  const fijos = barraPara(p);
  assert.equal(activoEnBarra('/erp/firmas', p, fijos), '/erp/firmas');
  assert.equal(activoEnBarra('/erp/pagos', p, fijos), null, 'Pagos no está en la barra del administrador: queda en «Más»');
  assert.equal(activoEnBarra('/misiones/12', p, fijos), '/misiones');
  const c = con('contadora', 'tesoreria');
  assert.equal(activoEnBarra('/erp/pagos/123', c, barraPara(c)), '/erp/pagos');
  assert.equal(activoEnBarra('/erp/cobros', c, barraPara(c)), null);
  // «ERP Finanzas» y «Por aprobar» van a la misma ruta pero son dos accesos distintos.
  const erp = gruposPara(p).flatMap((g) => g.enlaces).find((e) => e.texto === 'ERP Finanzas')!;
  const aprobar = fijos.find((e) => e.href === '/erp/firmas')!;
  assert.equal(erp.href, aprobar.href);
  assert.equal(mismoEnlace(erp, aprobar), false);
  assert.equal(mismoEnlace(aprobar, { ...aprobar }), true);
});

test('grupos plegados por defecto solo con menú largo', () => {
  assert.deepEqual(plegadosPorDefecto(gruposPara(con('gerente_general', 'administrador'))), ['Control de producción', 'Configuración']);
  assert.deepEqual(plegadosPorDefecto(gruposPara(con(null, 'gerencia'))), ['Control de producción']);
  assert.deepEqual(plegadosPorDefecto(gruposPara(con(null, 'produccion', 'almacen'))), []);
  assert.deepEqual(plegadosPorDefecto(gruposPara(con('contadora', 'tesoreria'))), []);
});

test('etiqueta nuevo con fecha límite', () => {
  const erp = gruposPara(con('gerente_general', 'administrador')).flatMap((g) => g.enlaces).find((e) => e.texto === 'ERP Finanzas')!;
  assert.equal(esNuevo(erp, '2026-12-16'), true);
  assert.equal(esNuevo(erp, '2027-01-12'), false);
  const tablero = gruposPara(con('gerente_general', 'administrador'))[0]!.enlaces[0]!;
  assert.equal(esNuevo(tablero, '2026-12-16'), false);
});

test('buscador Ctrl K: sin acentos, por nombre, palabras clave o grupo, y cada pantalla del ERP', () => {
  const g = gruposBuscador(con('gerente_general', 'administrador'));
  const b = (t: string) => buscarEnlaces(g, t).map((r) => r.href);
  assert.equal(b('cobr')[0], '/erp/cobros');
  assert.ok(b('cobr').includes('/cobranzas'));
  assert.equal(b('saldo inicial')[0], '/erp/cobros');
  assert.equal(b('almacen')[0], '/almacen');
  assert.equal(b('BALANCE')[0], '/produccion/balance');
  assert.equal(b('concilia')[0], '/erp/conciliacion');
  assert.equal(b('flete')[0], '/erp/fletes');
  assert.equal(b('avisos')[0], '/ajustes-tablero');
  assert.ok(b('silos').includes('/produccion/silos'));
  assert.ok(b('envios').includes('/programa'));
  assert.ok(b('finanzas').includes('/tipo-cambio'));
  assert.deepEqual(b('zzz'), []);
  assert.equal(b('envas')[0], '/produccion/envasado');
  assert.equal(b('trazab')[0], '/produccion/trazabilidad');
  assert.equal(b('empresa')[0], '/empresa');
  // Nadie encuentra lo que no ve.
  assert.deepEqual(buscarEnlaces(gruposBuscador(con('contadora', 'tesoreria')), 'usuarios'), []);
  assert.equal(buscarEnlaces(gruposBuscador(con('despacho', 'logistica')), 'ventas').length, 0);
  assert.equal(buscarEnlaces(gruposBuscador(con(null, 'gerencia')), 'concilia').length, 0);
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
  assert.equal(sinWa.length, hrefs('administrador').length - 3); // incluye «Datos de la empresa» (Fase 0 B), que no es de ningún módulo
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
  const produccion = gruposPara(permisosDe(['gerencia'], ['planta'])).map((g) => g.titulo);
  assert.ok(!produccion.includes('Control de producción'), 'sin planta no hay control de producción');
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
  // Va en Báscula y almacén.
  const planta = gruposPara(permisosDe(['produccion'])).find((g) => g.titulo === 'Báscula y almacén')!.enlaces.map((e) => e.href);
  assert.equal(planta.at(-1), '/acopio');
  assert.equal(activoDe('/acopio/productores', gruposPara(permisosDe(['produccion'])).flatMap((g) => g.enlaces)), '/acopio');
});

test('lista de módulos apagados desde configuracion_modulos', () => {
  // Sin la tabla (o sin poder leerla): los módulos de siempre cuentan prendidos; el acopio y la gestión documental, apagados.
  assert.deepEqual(modulosApagadosDe(null), ['acopio', 'gestion_documental']);
  assert.deepEqual(modulosApagadosDe([]), ['acopio', 'gestion_documental']);
  assert.deepEqual(modulosApagadosDe([{ modulo: 'whatsapp', activo: true }]), ['acopio', 'gestion_documental']);
  assert.deepEqual(modulosApagadosDe([{ modulo: 'whatsapp', activo: false }, { modulo: 'otro', activo: false }, { modulo: 'planta', activo: null }]), ['acopio', 'whatsapp', 'gestion_documental']);
  assert.deepEqual(modulosApagadosDe([{ modulo: 'acopio', activo: true }]), ['gestion_documental']);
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

test('comercial registra terceros clientes (pedido de Ronald 2026-12-17)', () => {
  // Comercial sin cargo de finanzas: «Clientes (terceros)» en su grupo y solo la pestaña Terceros dentro del ERP.
  assert.ok(grupo('Comercial', null, 'comercial').includes('/erp/terceros'));
  assert.deepEqual(erpGruposPara(con(null, 'comercial')).map((g) => [g.titulo, g.enlaces.map((e) => e.href)]), [['Por cobrar', ['/erp/ventas-locales']], ['Terceros', ['/erp/terceros']]]);
  assert.deepEqual(erpGruposPara(con('comercial', 'gerencia')).map((g) => g.titulo), ['Por cobrar', 'Terceros']);
  assert.equal(veFinanzasErp(con(null, 'comercial')), false, 'no abre el resto del ERP');
  // Quien ya ve el ERP completo no tiene el enlace repetido en Comercial.
  assert.ok(!grupo('Comercial', 'contadora', 'logistica', 'comercial', 'tesoreria').includes('/erp/terceros'));
  assert.ok(!grupo('Comercial', 'gerente_general', 'administrador', 'comercial').includes('/erp/terceros'));
  // Los demás perfiles sin cargo siguen sin verlo.
  for (const p of ['logistica', 'gerencia', 'produccion', 'almacen'] as Perfil[]) assert.ok(!hrefs(p).includes('/erp/terceros'), p);
  // En la barra del celular y en Ctrl K aparece una sola vez.
  const enCtrlK = gruposBuscador(con(null, 'comercial')).flatMap((g) => g.enlaces).filter((e) => e.href === '/erp/terceros');
  assert.equal(enCtrlK.length, 1);
  assert.equal(activoDe('/erp/terceros/nuevo', gruposPara(con(null, 'comercial')).flatMap((g) => g.enlaces)), '/erp/terceros');
});

test('venta local (VL2): vendedor y gerencia la ven en Comercial; finanzas, dentro del ERP', () => {
  assert.ok(grupo('Comercial', null, 'comercial').includes('/erp/ventas-locales'));
  assert.ok(grupo('Comercial', null, 'gerencia').includes('/erp/ventas-locales'));
  assert.ok(!grupo('Comercial', 'contadora', 'tesoreria', 'comercial').includes('/erp/ventas-locales'), 'finanzas la ve en el ERP');
  assert.ok(erpGruposPara(con('contadora', 'tesoreria')).flatMap((g) => g.enlaces).some((e) => e.href === '/erp/ventas-locales'));
  for (const p of ['logistica', 'produccion', 'almacen', 'porteria'] as Perfil[]) assert.ok(!hrefs(p).includes('/erp/ventas-locales'), p);
  // «Ventas locales» no marca «Ventas y facturas» (la ruta empieza igual).
  const erp = erpGruposPara(con('contadora', 'tesoreria')).flatMap((g) => g.enlaces);
  assert.equal(activoDe('/erp/ventas-locales/precios', erp), '/erp/ventas-locales');
  assert.equal(activoDe('/erp/ventas', erp), '/erp/ventas');
  // VL3: la caja de ventas locales es su propia pestaña (Caja y bancos) y gana a «Ventas locales».
  assert.equal(activoDe('/erp/ventas-locales/caja', erp), '/erp/ventas-locales/caja');
  assert.ok(!erpGruposPara(con(null, 'comercial')).flatMap((g) => g.enlaces).some((e) => e.href === '/erp/ventas-locales/caja'));
});
