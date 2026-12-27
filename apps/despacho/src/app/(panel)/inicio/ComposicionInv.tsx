'use client';
import Link from 'next/link';
import { useEffect, useRef, useState, type ReactNode } from 'react';
import { fechaBo, fechaHoraBo } from '@/lib/fechas';
import { textoImporte, textoRitmo } from '@/lib/panel/inventarios';
import { SECTOR } from '@/lib/panel/almacen';
import { EVIDENCIA, alcance, compraDe, fechasParejas, parejo, proyectarInsumo, type Proyeccion, type TipoCosto, type Valuado } from '@/lib/panel/reglasInv';
import { sinConfirmar, textoFaltante, GRUPO, diasSeguros, textoCobertura, textoDias, textoMedido, type FichaLote, type Grupo, type Insumo, type PosicionVista, type PresentacionVista, type VistaInv } from '@/lib/panel/resumenInv';
import { Ventana } from './Capacidad';
import { COLOR, Caja, Linea, Lote, Marca, Tabla, diferencia, es, n, pct, type Foco, type Kg, type Propio } from './PiezasInv';

/** Composición del inventario (01.03-A, revisión 2): categoría, producto, clase, presentación, ubicación, lote y movimientos, siempre sobre el mismo corte. */
export const unidadesDe = (p: Pick<PresentacionVista, 'unidades' | 'unidad'>) => (p.unidades === null ? 'A granel' : `${es(p.unidades, 0)} ${p.unidad}`);

/** Cada categoría lleva a su detalle. Con un saldo negativo la barra engañaría: no se dibuja. */
export function Categorias({ v, kg, ir }: Pick<Propio, 'v' | 'kg' | 'ir'>) {
  return (
    <>
      {!v.conciliacion.negativos.lotes && <div className="ri-barra" aria-hidden="true">{v.grupos.map((g) => <i key={g.grupo} className={COLOR[g.grupo]} style={{ width: `${g.pct ?? 0}%` }} />)}</div>}
      <ul className="ri-filas">{v.grupos.map((g) => <li key={g.grupo}><button type="button" onClick={() => ir('composicion', { grupo: g.grupo })}><i className={`ri-punto ${COLOR[g.grupo]}`} aria-hidden="true" /><span>{g.nombre}<small>{pct(g.pct)} del inventario{g.calidad > 0 ? `; ${kg(g.calidad)} sin liberar` : ''}</small></span><b>{kg(g.kg)}</b></button></li>)}</ul>
      <dl><Linea t={<strong>Total en libros</strong>}>{kg(v.total)}</Linea>{v.conciliacion.negativos.lotes > 0 && <Linea t="Incluye saldos negativos por corregir" tono="alerta">{kg(v.conciliacion.negativos.kg)}</Linea>}</dl>
    </>
  );
}
/** Los terminados, cada uno con su total. Estar envasado no los hace el mismo producto. */
export function Terminados({ v, kg, ir }: Pick<Propio, 'v' | 'kg' | 'ir'>) {
  const xs = v.productos.filter((p) => p.grupo === 'terminado');
  return (
    <>
      <ul className="ri-filas ri-terminados">{xs.map((p) => (
        <li key={p.id}><button type="button" onClick={() => ir('composicion', { grupo: 'terminado', producto: p.id })}><span>{p.nombre}{p.restringido > 0 && <small className="pg-rojo">▲ {kg(p.restringido)} sin liberar</small>}</span><b>{kg(p.kg)}</b></button>
          <ul className="ri-partes">{p.presentaciones.map((q) => <li key={q.presentacion}><span>{q.presentacion}</span><b>{kg(q.kg)}</b>{q.unidades !== null && <small>{unidadesDe(q)}</small>}</li>)}{!p.kg && <li><span>Sin saldo en libros</span></li>}</ul>
          {p.clases.length > 1 && <ul className="ri-clases" aria-label={`Clases de ${p.nombre}`}>{p.clases.map((c) => <li key={c.clase} className={c.falta ? 'atencion' : undefined}>{c.clase} <b>{kg(c.kg)}</b></li>)}</ul>}
        </li>
      ))}</ul>
      <dl><Linea t="Total terminado">{kg(v.terminado.total)}</Linea><Linea t="De eso, envasado">{kg(v.terminado.envasado)}{v.terminado.unidades.length ? `, ${v.terminado.unidades.map((u) => `${es(u.unidades, 0)} ${u.presentacion.toLowerCase()}`).join(' y ')}` : ''}</Linea></dl>
    </>
  );
}

/** La ficha de un lote. Una sola para toda la pantalla: al cerrar, el foco vuelve a donde se abrió. */
export function Ficha({ f, kg, cerrar, planta, sinCosto }: { f: FichaLote | null; kg: Kg; cerrar: () => void; planta: string; /** Quien la abre no leyó costos: no se dice nada de ellos. */ sinCosto?: boolean }) {
  const d = useRef<HTMLDialogElement>(null);
  useEffect(() => { if (f && !d.current?.open) d.current?.showModal(); }, [f]);
  return (
    <dialog ref={d} className="rg-ventana ri-ficha" aria-label={f ? `Lote ${f.codigo}` : 'Lote'} onClose={cerrar} onClick={(e) => { if (e.target === d.current) d.current?.close(); }}>
      {f && <><header><h3>{f.codigo}</h3><button type="button" className="boton secundario" onClick={() => d.current?.close()}>Cerrar</button></header>
        <p className="pg-nota">{f.producto}. Planta {planta}.</p>
        <dl>
          <Linea t="En libros">{kg(f.kg)}</Linea><Linea t="Clase">{f.clase}</Linea><Linea t="Presentación">{f.presentacion}{f.unidades !== null ? `, ${es(f.unidades, 0)} ${f.unidad}` : ''}</Linea>{f.nominal !== null && f.unidades !== null && <Linea t="Peso de cada bulto" tono={f.diferencia ? 'atencion' : undefined}>{f.diferencia ? `Los libros dan ${kg(f.diferencia)} frente al nominal de ${es(f.nominal, 0)} kg` : `Nominal, ${es(f.nominal, 0)} kg`}</Linea>}<Linea t="Dónde">{f.donde}</Linea><Linea t="Desde">{fechaBo(f.fecha)}{f.vence ? `; vence el ${fechaBo(f.vence)}` : ''}</Linea>
          <Linea t="Origen">{f.origen}</Linea>{f.recepciones === null ? <Linea t="Recepción">No se pudo leer</Linea> : f.recepciones.map((r, i) => <Linea key={i} t={`Recepción del ${fechaHoraBo(r.fecha)}`}>{r.proveedor}{r.neto !== null ? `, ${kg(r.neto)} netos` : ''}{r.guia ? `, guía ${r.guia}` : ''}{r.control ? '' : '. Sin control de entrada anotado'}</Linea>)}
          <Linea t="Estado registrado" tono={f.restringido > 0 ? 'alerta' : undefined}>{f.estado}{f.causas.length > 1 ? `: ${f.causas.join(', ').toLowerCase()}` : ''}</Linea>{f.restringido > 0 && f.restringido < f.kg && <Linea t="De eso, sin liberar">{kg(f.restringido)}</Linea>}<Linea t="Análisis" tono={f.hayAnalisis === false ? 'atencion' : undefined}>{f.analisis}</Linea><Linea t="Cantidad que cubre">{f.cubre}</Linea><Linea t="Última decisión">{f.decision ? `${fechaHoraBo(f.decision.en)}, ${f.decision.quien}${f.decision.motivo ? `. ${f.decision.motivo}` : ''}` : 'Ninguna: conserva el estado con que entró'}</Linea><Linea t="Última entrada vigente">{f.ultimaEntrada ? fechaHoraBo(f.ultimaEntrada) : 'Sin dato'}</Linea>
          <Linea t="Medición vigente">{kg(f.fisico, 'Ninguna')}</Linea><Linea t="Control de su ubicación">{f.prueba}</Linea>{f.diferenciaFisica && <Linea t="Diferencia">{diferencia(f.diferenciaFisica, kg)}</Linea>}{!!f.reservado && <Linea t="Con reserva formal">{kg(f.reservado)}</Linea>}
          {!sinCosto && <Linea t={f.costo?.tipo === 'referencia' ? 'Costo de referencia' : 'Costo'}>{f.costo && f.costo.precio_t > 0 ? `${textoImporte({ moneda: f.costo.moneda, importe: f.costo.precio_t / 1000 })} por kilo. ${f.costo.de}${f.costo.tipo === 'referencia' ? '. No es el costo de este lote' : ', de este lote'}` : 'Pendiente de valorar'}</Linea>}
        </dl>
        <h4>Movimientos</h4>
        {f.movimientos === null ? <p className="pg-vacio">No se pudieron leer: sin dato, no es ninguno.</p> : <><ul className="pi-lotes" aria-label="Movimientos">{f.movimientos.slice(0, 40).map((m, i) => <li key={i}><span>{fechaHoraBo(m.en)}</span><span>{m.que}{m.corrige ? ', con su corrección' : ''}</span><span>{m.kg > 0 ? '+' : ''}{kg(m.kg)}</span></li>)}</ul>{f.movimientos.length > 40 && <p className="pg-nota">Y {f.movimientos.length - 40} más antiguos en la ficha del lote.</p>}<p className="pg-nota">{f.cuadre ? <span className="pg-rojo">El saldo difiere en {kg(f.cuadre)} de la suma de sus movimientos.</span> : 'La suma de sus movimientos da el saldo en libros.'}</p></>}
        <Link className="boton secundario" href={`/lotes/${f.id}`}>Abrir la ficha del lote</Link></>}
    </dialog>
  );
}
function Posicion({ p, kg }: { p: PosicionVista; kg: Kg }) {
  return (
    <Ventana titulo={p.nombre === p.codigo ? p.codigo : `${p.codigo}, ${p.nombre}`} clase={`ri-sitio${p.sinUbicar ? ' atencion' : ''}`} etiqueta={`${p.codigo}: ${kg(p.kg)} en libros. ${p.kg ? EVIDENCIA[p.evidencia] : 'Sin saldo'}`}
      abrir={<><strong>{p.codigo}</strong><span>{kg(p.kg)}</span><small>{!p.kg ? (p.verificada ? 'Vacía, comprobada' : 'Comprobar vacía') : p.verificada ? '✓ Medida' : p.cubierto > 0 ? `Medida en parte, ${kg(p.cubierto)}` : 'Sin medición vigente'}</small>{p.restringido > 0 && <small className="pg-rojo">▲ Con producto sin liberar</small>}</>}>
      <dl><Linea t="Sector">{SECTOR[p.sector]}{p.virtual ? ', ubicación virtual' : ''}</Linea><Linea t="Producto">{p.productos || 'Sin saldo'}</Linea><Linea t="En libros">{kg(p.kg)}</Linea><Linea t="Físico vigente">{kg(p.fisico, 'Sin medición')}{p.enParte ? ', solo de los lotes contados' : ''}</Linea><Linea t="Diferencia">{diferencia(p.diferencia, kg)}</Linea><Linea t="Último control">{p.prueba}</Linea>{p.motivo && <Linea t="Por qué no vale hoy">{p.motivo}</Linea>}<Linea t="Responsable">{p.responsable ?? 'Sin dato'}</Linea><Linea t="Método">{p.metodo ?? 'Sin dato'}</Linea><Linea t="Movimientos después">{p.posteriores === null ? 'Sin dato' : p.posteriores}</Linea>{p.capacidad !== null && <Linea t="Capacidad del catálogo">{kg(p.capacidad)}</Linea>}{p.restringido > 0 && <Linea t="Sin liberar" tono="alerta">{kg(p.restringido)}</Linea>}<Linea t="Qué hacer">{p.accion}</Linea></dl>
      {p.virtual && <p className="pg-nota">Junta los big bags que están por la planta. Cada bolsa se cuenta una sola vez, donde esté. El ERP lleva sus kilos, no cuántas son.</p>}
      {p.lotes.length > 0 && <ul className="pi-lotes" aria-label="Lotes">{p.lotes.map((l) => <li key={l.id}><Lote id={l.id}>{l.codigo}</Lote><span>{l.producto}{l.restringido ? `, ${l.estado.toLowerCase()}` : ''}</span><span>{kg(l.kg)}</span></li>)}</ul>}
      {p.enlace && <Link className="boton secundario" href={p.enlace}>Abrir silos</Link>}
    </Ventana>
  );
}

/** Tres fechas distintas, siempre en el mismo orden: llegar al mínimo, quedarse en cero y no cubrir un día. */
const Fechas = ({ p, seguridad }: { p: Proyeccion; seguridad: number | null }) => (
  <><small className="ri-bajo">Stock de seguridad: {seguridad === null ? 'sin fijar' : p.seguridad ? `llega el ${fechaBo(p.seguridad)}` : 'no llega'}</small><small className="ri-bajo">Se agota: {p.agota ? fechaBo(p.agota) : 'no se agota'}</small><small className="ri-bajo">Primer día con faltante: {p.faltante ? fechaBo(p.faltante) : 'ninguno'}</small></>
);
/** Autonomía y reposición. El cálculo del ERP va arriba; lo que se escriba abajo es una suposición. */
function Abastecimiento({ v, kg }: { v: VistaInv; kg: Kg }) {
  const xs = v.insumos, comprados = xs?.filter((x) => x.grupo !== 'subproducto') ?? [], [id, setId] = useState(comprados[0]?.id ?? ''), m = comprados.find((x) => x.id === id) ?? comprados[0];
  if (!xs) return <Caja id="abastecimiento" titulo="Abastecimiento"><p className="pg-vacio">No se pudieron leer los consumos: sin dato, no es cero.</p></Caja>;
  return (
    <>
      <Caja id="abastecimiento" titulo="Abastecimiento de insumos" nota={`${textoRitmo(v)} El ERP no guarda plazos de entrega: cuándo pedir se calcula abajo, con el plazo que usted escriba.`}>
        <Tabla titulo="Abastecimiento de insumos" vacio="Ningún insumo con saldo ni consumo." cols={[{ t: 'Insumo' }, { t: 'Uso autorizado' }, { t: 'Proveedor' }, { t: 'Restringido', der: true }, { t: 'Comprometido', der: true }, { t: 'Utilizable', der: true }, { t: 'Por día', der: true }, { t: 'Al ritmo registrado' }, { t: 'Según el plan' }, { t: 'Compra' }]}
          filas={xs.map((x) => [<><strong>{x.nombre}</strong><small className="ri-bajo">{x.sitios.join(', ') || 'Sin saldo'}</small><small className="ri-bajo">En libros: {kg(x.kg)}</small></>, <>{x.usos.join(' y ') || <Marca tono="atencion">Sin uso anotado</Marca>}{x.usado.some((u) => !x.usos.includes(u)) && <small className="ri-bajo">En los últimos 30 días también lo usó: {x.usado.filter((u) => !x.usos.includes(u)).join(', ')}</small>}</>, x.proveedores.join(', ') || 'Sin dato', kg(x.restringido),
            !x.comprometido ? <Marca tono="atencion">No se pudo leer: no está descontado</Marca> : <>{kg(x.comprometido.total)}{x.comprometido.total > 0 && <small className="ri-bajo">{kg(x.comprometido.reservado)} reservados y {kg(x.comprometido.asignado)} vendidos sin reservar</small>}{x.comprometido.enRiesgo > 0 && <small className="ri-bajo"><Marca tono="alerta">{kg(x.comprometido.enRiesgo)} reservados que no están libres</Marca></small>}</>,
            <>{kg(x.utilizable)}{x.aptitud.porValidar > 0 && <small className="ri-bajo"><Marca tono="atencion">Por validar para producir: {kg(x.aptitud.porValidar)}</Marca></small>}<small className="ri-bajo">{textoMedido(x.medido, kg)}</small></>, x.ritmo ? <>{kg(Math.round(x.ritmo.diario * 10) / 10)}<small className="ri-bajo">{x.ritmo.kg > 0 ? `${es((x.ritmo.medido / x.ritmo.kg) * 100, 0)} % anotado por el turno, ${es((x.ritmo.estimado / x.ritmo.kg) * 100, 0)} % por receta` : `Sin consumo registrado${x.ritmo.inciertos ? `; ${n(x.ritmo.inciertos, 'día pendiente', 'días pendientes')} de comprobación` : ''}`}</small></> : 'Sin registro',
            x.historico.tipo === 'dias' && x.fechas ? <><Marca tono={(diasSeguros(x.firme ?? x) ?? 0) < 7 ? 'alerta' : (diasSeguros(x.firme ?? x) ?? 0) < 14 || x.firme ? 'atencion' : 'bien'}>{textoDias(x.firme ?? x)}</Marca>{x.firme && <small className="ri-bajo">Con lo confirmado para producir{sinConfirmar(x) ? ': riesgo inmediato' : ''}. Primer faltante: {textoFaltante(x.firme)}</small>}{x.firme && <small className="ri-bajo">Si Calidad libera lo pendiente: {textoDias(x)}</small>}<Fechas p={x.fechas} seguridad={x.seguridad} />{x.prudente && <small className="ri-bajo">Si hubo consumo en {n(x.ritmo!.inciertos, 'día sin registro', 'días sin registro')}, primer faltante: {x.prudente.faltante ? fechaBo(x.prudente.faltante) : 'ninguno'}</small>}</> : x.historico.tipo === 'sin-consumo' ? <>Sin consumo registrado{x.ritmo?.inciertos ? <small className="ri-bajo">{n(x.ritmo.inciertos, 'día pendiente', 'días pendientes')} de comprobación</small> : null}</> : 'Sin base',
            x.plan ? <>{x.plan.falta > 0 ? <Marca tono="alerta">Faltan {kg(x.plan.falta)}</Marca> : `Cubierto hasta el ${fechaBo(x.plan.hasta!)}`}<Fechas p={x.plan} seguridad={x.seguridad} /></> : <>Sin plan<small className="ri-bajo">{x.sinPlan}</small></>,
            x.grupo === 'subproducto' ? 'No se compra: sale de la planta' : !x.compra ? 'Sin base' : !x.compra.necesaria ? (x.firme ? 'Depende de lo que Calidad decida' : 'No hace falta en ese plazo') : <>{x.plan && kg(x.plan.comprar)}<small className="ri-bajo">Liberado en planta el {fechaBo(x.compra.necesaria)} a más tardar{x.firme ? ', si Calidad libera lo pendiente' : ''}</small></>])} />
      </Caja>
      {m && <Reposicion key={`${m.id}${v.leido}`} m={m} xs={comprados} elegir={setId} kg={kg} hoy={v.hoy} />}
    </>
  );
}
function Reposicion({ m, xs, elegir, kg, hoy }: { m: Insumo; xs: Insumo[]; elegir: (id: string) => void; kg: Kg; hoy: string }) {
  const inicio = { diario: m.ritmo && m.ritmo.diario > 0 ? String(Math.round(m.ritmo.diario)) : '', dias: '14', seguridad: m.seguridad === null ? '' : String(m.seguridad), ingresos: '', llega: '', plazo: '', control: '0' };
  const [x, setX] = useState(inicio), num = (t: string) => (t.trim() === '' ? null : Number(t)), diario = num(x.diario), dias = num(x.dias), seguridad = num(x.seguridad), entra = num(x.ingresos) ?? 0, plazo = num(x.plazo), sinFecha = entra > 0 && !x.llega, vieja = entra > 0 && !!x.llega && x.llega <= hoy;
  const ingresos = entra > 0 && x.llega > hoy ? [{ fecha: x.llega, kg: entra }] : [], vale = diario !== null && diario > 0 && dias !== null && dias > 0 && [seguridad ?? 0, entra, plazo ?? 0, num(x.control) ?? 0].every((y) => y >= 0);
  const p = vale ? fechasParejas(m.utilizable, diario, hoy, ingresos, seguridad) : null, enPlazo = vale ? proyectarInsumo({ utilizable: m.utilizable, demanda: parejo(diario, hoy, dias), ingresos, seguridad, hoy }) : null, firme = vale && m.firme ? proyectarInsumo({ utilizable: m.aptitud.confirmado, demanda: parejo(diario, hoy, dias), ingresos, seguridad, hoy }) : null, compra = p && compraDe(p, { hoy, plazo, control: num(x.control) ?? 0 }), alcanza = alcance(m.utilizable, vale ? diario : null, hoy);
  const campo = (t: string, k: keyof typeof inicio, tipo: 'number' | 'date' = 'number') => <label>{t}<input type={tipo} {...(tipo === 'number' ? { inputMode: 'decimal' as const, min: '0', step: '1' } : {})} value={x[k]} onChange={(e) => setX({ ...x, [k]: e.target.value })} /></label>;
  return (
    <div className="rg-dos">
      <Caja id="reponer" titulo="Probar una compra" nota="Es una simulación: no pide ni registra nada y se borra al salir. Los 14 días son solo un ejemplo.">
        <label className="ri-elegir">Insumo<select value={m.id} onChange={(e) => elegir(e.target.value)}>{xs.map((y) => <option key={y.id} value={y.id}>{y.nombre}</option>)}</select></label>
        <div className="rg-campos">{campo('Consumo previsto, kg por día', 'diario')}{campo('Días por cubrir', 'dias')}{campo('Stock de seguridad, kg', 'seguridad')}{campo('Ingreso confirmado, kg', 'ingresos')}{campo('Fecha en que llega ese ingreso', 'llega', 'date')}{campo('Días que tarda la entrega', 'plazo')}{campo('Días de control al recibir', 'control')}</div>
        <button type="button" className="boton secundario" onClick={() => setX(inicio)}>Restablecer</button>
      </Caja>
      <Caja id="reponer-resultado" titulo="Resultado, simulado"><div aria-live="polite"><p className="ri-grande">{!enPlazo || !p || !compra ? 'Escriba un consumo y los días por cubrir' : firme ? 'Primero, la decisión de Calidad' : enPlazo.comprar > 0 ? `Comprar ${kg(enPlazo.comprar)}` : 'No hace falta comprar para esos días'}</p>
        {firme && <dl><Linea t="Pendiente de Calidad" tono="atencion">{kg(m.aptitud.porValidar)}</Linea>{firme.comprar > 0 && <Linea t="Mínimo que debe liberar Calidad" tono="atencion">{kg(Math.min(firme.comprar, m.aptitud.porValidar))}<small className="ri-bajo">{firme.comprar > m.aptitud.porValidar ? 'Es todo lo pendiente y no alcanza' : 'Con eso no hace falta comprar para esos días'}. Disponible el {fechaBo(compraDe(firme, { hoy, plazo: null, control: 0 }).necesaria!)} a más tardar</small></Linea>}<Linea t="Necesidad mínima condicionada">{kg(enPlazo!.comprar)}<small className="ri-bajo">Si Calidad libera todo lo pendiente</small></Linea><Linea t="Necesidad de contingencia" tono={firme.comprar > 0 ? 'alerta' : undefined}>{kg(firme.comprar)}<small className="ri-bajo">Si no libera nada{firme.faltante ? `; faltaría desde el ${fechaBo(firme.faltante)}` : ''}. La diferencia no es una compra</small></Linea></dl>}
        {(sinFecha || vieja) && <p className="aviso-alerta">{sinFecha ? 'Falta la fecha del ingreso: todavía no está contado.' : 'Un ingreso con fecha de hoy o anterior no se cuenta: ya está en libros o no llegó.'}</p>}
        <dl><Linea t={m.firme ? 'Utilizable en libros, si Calidad libera lo pendiente' : 'Utilizable en libros'}>{kg(m.utilizable)}{alcanza.tipo === 'dias' ? `, ${es(alcanza.dias, 1)} días sin nada más` : ''}</Linea>
          <Linea t="Llega al stock de seguridad">{seguridad === null ? 'Falta fijarlo' : !p ? 'Sin base' : p.seguridad ? fechaBo(p.seguridad) : 'No llega'}</Linea><Linea t="Se agota">{!p ? 'Sin base' : p.agota ? fechaBo(p.agota) : 'No se agota'}</Linea><Linea t="Primer día con faltante">{!p ? 'Sin base' : p.faltante ? fechaBo(p.faltante) : 'Ninguno'}</Linea>
          <Linea t="Pedir a más tardar" tono={compra?.limite && compra.limite < hoy ? 'alerta' : undefined}>{!compra ? 'Sin base' : !compra.necesaria ? 'Sin fecha: no falta' : !compra.limite ? 'Falta el plazo de entrega' : compra.limite < hoy ? `${fechaBo(compra.limite)}, ya pasó` : fechaBo(compra.limite)}</Linea>
          {compra?.limite && <Linea t="Si se pide hoy, está liberado el" tono={compra.tarde ? 'alerta' : undefined}>{fechaBo(compra.llegada!)}{compra.tarde ? `: ${n(compra.tarde, 'día', 'días')} con faltante` : ''}</Linea>}
          <Linea t="Stock de seguridad del catálogo">{kg(m.seguridad, 'Nadie lo fijó')}</Linea><Linea t="Arribos programados, próximos 14 días">{m.programados.length ? m.programados.map((q) => `${kg(q.kg)} el ${fechaBo(q.fecha)}`).join('; ') : 'Ninguno'}{m.atrasado > 0 ? `; ${kg(m.atrasado)} con la fecha pasada y sin recibir` : ''}</Linea></dl></div>
        <p className="pg-nota">Supone un consumo parejo desde mañana y que lo de los libros está en planta. El ERP no guarda si un arribo está confirmado ni cuánto tarda cada proveedor: por eso los arribos se muestran, pero solo cuenta el ingreso que usted escriba.</p></Caja>
    </div>
  );
}
const importesDe = (i: Valuado['importes'], t: TipoCosto) => i.filter((y) => y.tipo === t).map((y) => textoImporte(y)).join('; ');
/** Tres situaciones que no se suman: el costo del propio lote, el último aprobado de su producto usado como referencia y lo que no tiene ninguno. */
function Valor({ v, kg }: { v: VistaInv; kg: Kg }) {
  const x = v.valor, t = x?.total; if (!x) return null;
  const fila = (importes: string, k: number, de: string) => (k > 0 ? <>{importes}<small className="ri-bajo">{kg(k)}. {de}</small></> : '—');
  return (
    <Caja id="valor" titulo={t?.pendiente && t.importes.length ? 'Valor parcial' : 'Valor del inventario'} nota="Solo costos aprobados. No se usa el precio de venta, no se extiende el costo de un producto a otro y no se suma lo que tiene costo propio con lo que usa una referencia.">
      {!x.acceso ? <p className="pg-vacio">Su cargo no ve costos.</p> : !x.leido || !t ? <p className="pg-vacio">No se pudieron leer los costos: sin dato, no es cero.</p> : <>
        <dl><Linea t={<>Costo específico del lote<small className="ri-bajo">El de su propia compra</small></>}>{t.conLote ? `${importesDe(t.importes, 'lote')}, de ${kg(t.conLote)} (${pct(t.pctLote)})` : 'Ningún lote'}</Linea>
          <Linea t={<>Último costo aprobado, como referencia<small className="ri-bajo">Del último cierre aprobado de su producto: no es el costo de estos lotes</small></>}>{t.conReferencia ? `${importesDe(t.importes, 'referencia')}, de ${kg(t.conReferencia)} (${pct(t.pctReferencia)})` : 'Ningún producto'}</Linea>
          <Linea t="Pendiente de valorar" tono={t.pendiente > 0 ? 'atencion' : undefined}>{kg(t.pendiente)}</Linea></dl>
        <Tabla titulo="Valor por producto" cols={[{ t: 'Producto' }, { t: 'Categoría' }, { t: 'Costo específico del lote', der: true }, { t: 'Costo de referencia', der: true }, { t: 'Pendiente', der: true }]} filas={x.filas.map((f) => [f.producto, f.grupo, fila(importesDe(f.importes, 'lote'), f.conLote, f.deLote), fila(importesDe(f.importes, 'referencia'), f.conReferencia, f.deReferencia), f.pendiente > 0 ? <Marca tono="atencion">{kg(f.pendiente)}</Marca> : kg(0)])} /></>}
    </Caja>
  );
}

const TODAS = '';
export function Composicion({ v, kg, foco, extra }: Propio & { foco: Foco; extra: ReactNode }) {
  const [g, setG] = useState<string>(foco.grupo ?? TODAS), [lugar, setLugar] = useState<string>(foco.lugar ?? TODAS), fs = v.fichas.filter((f) => (!g || f.grupo === g) && (!lugar || f.posicion === lugar)), sub = fs.reduce((s, f) => s + f.kg, 0), filtrado = !!g || !!lugar, sitios = v.posiciones.filter((p) => (!g || p.grupos.includes(g as Grupo)) && (!lugar || p.id === lugar)), con = v.conciliacion;
  const productos = v.productos.map((p) => ({ p, fs: fs.filter((f) => f.grupo === p.grupo && p.lotes.includes(f.id)) })).filter((x) => x.fs.length);
  useEffect(() => { if (foco.producto) document.getElementById(`ri-p-${foco.producto}`)?.scrollIntoView({ block: 'start' }); }, [foco.producto]);
  return (
    <>
      <Caja id="grupos" titulo="Composición en libros">
        <div className="ri-filtros"><label className="ri-elegir">Categoría<select value={g} onChange={(e) => { setG(e.target.value); setLugar(TODAS); }}><option value={TODAS}>Todas</option>{v.grupos.map((x) => <option key={x.grupo} value={x.grupo}>{x.nombre}</option>)}</select></label>
          <label className="ri-elegir">Ubicación<select value={lugar} onChange={(e) => setLugar(e.target.value)}><option value={TODAS}>Todas</option>{v.posiciones.filter((p) => p.kg > 0 && (!g || p.grupos.includes(g as Grupo))).map((p) => <option key={p.id} value={p.id}>{p.codigo}</option>)}</select></label>
          <p aria-live="polite">{filtrado ? <>Subtotal del filtro<strong>{kg(sub)}</strong><small>de {kg(v.total)} en toda la planta</small></> : <>Total en libros<strong>{kg(v.total)}</strong><small>{n(v.lotes, 'lote', 'lotes')}</small></>}</p>
          {filtrado && <button type="button" className="boton secundario" onClick={() => { setG(TODAS); setLugar(TODAS); }}>Ver todo</button>}</div>
        {productos.map(({ p, fs: xs }) => { const q = xs.reduce((s, f) => s + f.kg, 0); return (
          <details key={`${p.grupo}${p.id}`} id={`ri-p-${p.id}`} className="ri-producto" open={foco.producto === p.id || (filtrado && productos.length === 1)}>
            <summary><i className={`ri-punto ${COLOR[p.grupo]}`} aria-hidden="true" /><span><strong>{p.nombre}</strong><small>{GRUPO[p.grupo]}{p.catalogo ? `. En el catálogo: ${p.catalogo}` : ''}. {n(xs.length, 'lote', 'lotes')}</small></span><b>{kg(q)}</b></summary>
            {!lugar && <><dl><Linea t="Liberado">{kg(p.porEstado.liberado ?? 0)}</Linea>{p.restringido > 0 && <Linea t="Pendiente o restringido" tono="alerta">{kg(p.restringido)}</Linea>}<Linea t="Liberado sin ningún análisis" tono={p.sinAnalisis ? 'atencion' : undefined}>{kg(p.sinAnalisis)}</Linea><Linea t="Control físico">{textoMedido(p.medido, kg)}{p.medido.diferencia ? `. Diferencia: ${kg(p.medido.diferencia.kg)}` : ''}</Linea></dl>
              <Tabla titulo={`${p.nombre}, por clase y presentación`} cols={[{ t: 'Clase' }, { t: 'Presentación' }, { t: 'Unidades', der: true }, { t: 'Peso del bulto' }, { t: 'En libros', der: true }]} filas={p.clases.flatMap((c) => c.presentaciones.map((y) => [c.falta ? <Marca tono="atencion">{c.clase}</Marca> : c.clase, y.presentacion, unidadesDe(y), y.nominal === null ? '—' : y.unidades === null ? 'Faltan las unidades' : y.diferencia ? <Marca tono="atencion">{kg(y.diferencia)} frente al nominal</Marca> : `Nominal, ${es(y.nominal, 0)} kg`, kg(y.kg)]))} /></>}
            <Tabla titulo={`${p.nombre}, lote por lote`} cols={[{ t: 'Lote' }, { t: 'Clase' }, { t: 'Presentación' }, { t: 'Unidades', der: true }, { t: 'Ubicación' }, { t: 'En libros', der: true }, { t: 'Estado' }, { t: 'Origen' }]} filas={xs.map((f) => [<Lote key="l" id={f.id}>{f.codigo}</Lote>, f.clase, f.presentacion, unidadesDe(f), f.donde, kg(f.kg), f.restringido > 0 ? <Marca tono="alerta">{f.estado}</Marca> : f.hayAnalisis === false ? <Marca tono="atencion">{f.estado}, sin análisis</Marca> : f.estado, f.recepciones?.map((r) => r.proveedor).join(', ') || f.origen])} />
          </details>); })}
        {!productos.length && <p className="pg-vacio">Ningún lote con ese filtro.</p>}
      </Caja>
      <Caja id="cuadra" titulo="El mismo total por cuatro caminos" nota={con.decimales ? `${n(con.decimales, 'lote tiene', 'lotes tienen')} decimales de kilo. Se suman como están: si redondea cada fila puede faltar o sobrar un kilo, y es solo de presentación.` : undefined}><dl>
        <Linea t="Lote por lote">{kg(v.total)}</Linea><Linea t="Por categoría" tono={con.categorias ? 'alerta' : undefined}>{con.categorias ? `Difiere en ${kg(con.categorias)}` : 'Cierra'}</Linea><Linea t="Por ubicación" tono={con.ubicaciones ? 'alerta' : undefined}>{con.ubicaciones ? `Difiere en ${kg(con.ubicaciones)}` : 'Cierra'}</Linea><Linea t="Por movimientos" tono={con.movimientos === null || con.descuadrados.length ? 'alerta' : undefined}>{con.movimientos === null ? 'No se pudieron leer' : con.descuadrados.length ? `No cierra en ${con.descuadrados.slice(0, 5).join(', ')}: ${kg(con.movimientos)}` : 'Cierra en cada lote'}</Linea>{con.negativos.lotes > 0 && <Linea t="Saldos negativos, ya restados" tono="alerta">{kg(con.negativos.kg)} en {n(con.negativos.lotes, 'lote', 'lotes')}</Linea>}</dl></Caja>
      <Caja id="fisico" titulo="Control físico por categoría" nota={`${textoCobertura(v)}. Una medición parcial respalda solo sus kilos, y la diferencia compara nada más que lo medido.`}><Tabla titulo="Control físico por categoría" cols={[{ t: 'Categoría' }, { t: 'En libros', der: true }, { t: 'Medido y vigente', der: true }, { t: 'Respalda', der: true }, { t: 'Diferencia', der: true }, { t: 'Sin liberar', der: true }, { t: 'Método' }, { t: 'Fecha' }]} filas={v.grupos.map((x) => [x.nombre, kg(x.kg), kg(x.fisico, 'Sin medición'), <>{kg(x.medido.cubre)}{x.medido.junto > 0 && <small className="ri-bajo">y {kg(x.medido.junto)} en un silo medido con otra categoría</small>}</>, diferencia(x.diferencia, kg), kg(x.calidad), x.metodo, x.fecha ? fechaHoraBo(x.fecha) : '—'])} /></Caja>
      <section className="pg-seccion" aria-labelledby="ri-mapa"><header><h2 id="ri-mapa">Ubicaciones{filtrado ? ' del filtro' : ''}</h2></header><p className="pg-nota">Un esquema por sectores, no un plano. {v.cobertura.universo} con saldo y {v.cobertura.vacias} sin saldo en toda la planta. Cada una muestra su saldo completo.</p>
        {!sitios.length ? <p className="pg-vacio">Ninguna ubicación con ese filtro.</p> : <ul className="ri-sitios">{sitios.map((p) => <li key={p.id}><Posicion p={p} kg={kg} /></li>)}</ul>}
      </section>
      {!filtrado && <><Abastecimiento v={v} kg={kg} /><Valor v={v} kg={kg} /></>}
      <Caja id="aparte" titulo="Fuera de este total"><dl>{v.aparte.map((x) => <Linea key={x.que} t={x.que}>{x.hoy}</Linea>)}</dl></Caja>
      {extra}
    </>
  );
}
