'use client';
import Link from 'next/link';
import type { ReactNode } from 'react';
import { balanceJornada, CATEGORIAS, categoriaDe, dia, kilos, METODO_CONSUMO, momento, numero } from '@/lib/analisis';
import type { Destino, Expediente, Incidencia, Ingreso, Jornada, OrigenLote, TipoOrigen } from '@/lib/analisisHistorial';
import { Etiqueta, Fila } from './piezas';

/** Bloques del expediente (AN-05): origen, producción, destinos e incidencias. Proyectan lo registrado en cada módulo, sin copiarlo. */
export interface P { x: Expediente; n: (id: string | null | undefined) => string }
export const ESTADO: Record<string, string> = { en_produccion: 'En producción', en_analisis: 'En análisis', liberado: 'Liberado', retenido: 'Retenido', rechazado: 'Rechazado', en_reproceso: 'Reproceso' };
const MOV: Record<string, string> = { produccion: 'Producción', inventario_inicial: 'Inventario inicial', ajuste: 'Ajuste de almacén', consumo: 'Consumo', traslado: 'Traslado', separacion: 'Separación', rechazo: 'Rechazo', correccion: 'Corrección', recepcion: 'Recepción', carga: 'Carga', devolucion: 'Devolución' };
export const suma = (a: number[]) => a.reduce((x, y) => x + Number(y), 0);
export const plural = (n: number, a: string, b: string) => `${n} ${n === 1 ? a : b}`;
export const signo = (n: number) => `${n > 0 ? '+' : '−'}${kilos(Math.abs(n))}`;
const de = (e: string) => (ESTADO[e] ?? e).toLowerCase();
export const Cap = ({ children }: { children: ReactNode }) => <div className="cap">{children}</div>;
export const Nota = ({ children, tono = '' }: { children: ReactNode; tono?: string }) => <div className={`hint ${tono}`}>{children}</div>;
export const Fuente = ({ href, children = 'Consultar el registro de origen' }: { href: string; children?: ReactNode }) => <p className="plain"><Link className="caseLink" href={href}>{children} ›</Link></p>;

// ── Origen ──
/** Quién decidió el ingreso, cuándo y dónde quedó: la misma lectura de Recepción. Una contradicción se muestra con sus evidencias. */
function DecisionIngreso({ i, n }: { i: Ingreso | null; n: P['n'] }) {
  if (!i) return <>Ingreso sin decisión registrada</>;
  const linea = (e: { fuente: string | null; en: string | null; usuario: string | null }) => [e.fuente, e.en && momento(e.en), e.fuente && n(e.usuario)].filter(Boolean).join(' · ');
  if (!i.revisar) return <>Ingreso: {i.texto.toLowerCase()}{i.fuente ? ` · ${linea(i)}` : ''}</>;
  return <><Etiqueta t="Revisar origen" /> {i.revisar}{i.evidencias.map((e, k) => <span key={k}><br />{e.texto} · {linea(e)}{e.motivo ? ` · ${e.motivo}` : ''}</span>)}</>;
}
const GRUPO: [TipoOrigen, string][] = [['externo', 'Compras externas'], ['silo', 'Harina de silo'], ['subproducto', 'Subproductos propios'], ['reproceso', 'Reprocesos'], ['inventario', 'Inventario inicial'], ['sin_vinculo', 'Origen sin vincular']];
function datosOrigen(o: OrigenLote, n: P['n']): ReactNode {
  const exp = <Link href={`/calidad/historial?lote=${o.id}`}>Ver expediente</Link>; const g = o.generador;
  switch (o.tipo) {
    case 'externo': return <>{[o.proveedor ?? 'Proveedor sin registrar', o.fecha && dia(o.fecha), o.guia && `Guía ${o.guia}`, o.ticket && `Ticket ${o.ticket}`, o.placa, (o.recepciones ?? 1) > 1 && `${o.recepciones} recepciones en el lote`].filter(Boolean).join(' · ')}<br /><DecisionIngreso i={o.ingreso} n={n} />{o.recepcion_id && <> · <Link href={`/calidad/recepcion?r=${o.recepcion_id}`}>Ver recepción</Link></>}</>;
    case 'subproducto': return !g?.vinculo ? 'El turno que lo generó no está vinculado. No se deduce por coincidencias.' : <>{[g.linea, g.fecha && dia(g.fecha), g.turno].filter(Boolean).join(' · ')}{g.lotes.length > 0 && <> · Junto con {g.lotes.map((l, i) => <span key={l.id}>{i > 0 && ', '}<Link href={`/calidad/historial?lote=${l.id}`}>{l.codigo}</Link></span>)}</>}
      <br />Generado {kilos(g.generado_kg)} · Reutilizado {kilos(g.reutilizado_kg)} · Saldo {kilos(g.saldo_kg)}
      <br />{g.control ? `Control de aptitud: ${g.control.decision === 'apto' ? 'apto' : 'no apto'} · ${momento(g.control.en)} · ${n(g.control.usuario)}${g.control.nota ? ` · ${g.control.nota}` : ''}` : 'Sin control de aptitud registrado'}</>;
    case 'silo': return <>{ESTADO[o.estado] ?? o.estado} · {exp}</>;
    case 'reproceso': return <>Producto propio que vuelve al proceso · {exp}</>;
    case 'inventario': return `Del inventario inicial, sin recepción${o.fecha ? ` · ${dia(o.fecha)}` : ''}`;
    default: return 'Sin recepción ni turno de origen registrados.';
  }
}
export const origenPropio = (x: Expediente) => x.origen.filter((o) => !x.silo.some((s) => s.id === o.id));
export function Origen({ x, n }: P) {
  const filas = origenPropio(x);
  return <>{x.silo.length > 0 && <Cap>Harina de silo</Cap>}{x.silo.map((s) => <Fila key={s.id} t={<>{s.codigo} · Silo de origen</>} h={<>{ESTADO[s.estado] ?? s.estado} · Saldo {kilos(s.saldo)} · <Link href={`/calidad/historial?lote=${s.id}`}>Ver expediente</Link></>}>{kilos(s.kg)}</Fila>)}
    {filas.length ? <>{GRUPO.map(([t, nombre]) => { const g = filas.filter((o) => (o.tipo ?? 'externo') === t); return g.length > 0 && <div key={t}><Cap>{nombre}{g.length > 1 ? ` · ${kilos(suma(g.map((o) => o.kg)))}` : ''}</Cap>{g.map((o) => <Fila key={o.id} t={`${o.codigo} · ${o.producto}`} h={datosOrigen(o, n)}>{kilos(o.kg)}</Fila>)}</div>; })}
      <Fila t={x.hermanos.length ? 'Total compartido de origen' : 'Total de origen'} h="Kilos que usó la producción, no el total recibido o generado">{kilos(suma(filas.map((o) => o.kg)))}</Fila></>
      : !x.silo.length && <Nota tono="warn">Sin recepciones vinculadas. El origen se completa al declarar los consumos del turno.</Nota>}<Fuente href={`/produccion/trazabilidad?lote=${x.lote.id}`}>Consultar la trazabilidad del turno</Fuente></>;
}

// ── Producción ──
const DESTINO_SUB: Record<string, string> = { his_ext: 'Para reutilizar como HIS-EXT', descarte: 'Descarte', reproceso: 'Para reproceso' };
const METODOS = Object.keys(METODO_CONSUMO) as (keyof typeof METODO_CONSUMO)[];
/** La jornada, una sola vez: lo que consumió, lo que produjo y lo que los registros no explican. */
function JornadaDetalle({ j, n, lote }: { j: Jornada; n: P['n']; lote: string }) {
  const dif = balanceJornada(j); const lineas = [...new Set(j.turnos.map((t) => t.linea))].join(', '); const varios = j.productos.length > 1;
  const met = METODOS.map((m) => ({ m, kg: suma(j.consumos.filter((c) => c.metodo === m).map((c) => c.kg)) })).filter((y) => y.kg > 0);
  return <><Cap>{j.jornada ? 'Jornada' : 'Turno'} {[...new Set(j.turnos.map((t) => dia(t.fecha)))].join(', ')} · {lineas} · {j.turnos.map((t) => t.nombre ?? 'Turno').join(', ')}</Cap>
    <details><summary>Consumo{varios ? ' compartido' : ''} · {kilos(j.consumo_kg)}</summary>{met.length > 1 && <small>{met.map((y) => `${METODO_CONSUMO[y.m]} ${kilos(y.kg)}`).join(' · ')}</small>}
      {j.consumos.map((c, i) => <Fila key={i} t={c.producto} h={<>{[METODO_CONSUMO[c.metodo], c.fuente, c.fundamento, c.lotes.map((l) => l.codigo).join(', ')].filter(Boolean).join(' · ')}<br />Registró {n(c.registrado_por)} · {momento(c.registrado_en)}</>}>{kilos(c.kg)}</Fila>)}{!j.consumos.length && <Nota tono="warn">Sin consumo declarado en el turno.</Nota>}</details>
    {j.productos.map((p) => <Fila key={p.id} t={p.id === lote ? p.codigo : <Link href={`/calidad/historial?lote=${p.id}`}>{p.codigo}</Link>} h={[p.producto, p.estimado && 'Peso estimado', varios && p.id === lote && 'Este lote'].filter(Boolean).join(' · ')}>{kilos(p.kg)}</Fila>)}{varios && <Fila t="Producto terminado de la jornada">{kilos(j.producto_kg)}</Fila>}
    {j.subproductos.length > 0 && <details><summary>Subproductos y descartes · {kilos(j.subproducto_kg)}</summary>{[...j.subproductos].sort((a, b) => (a.destino ?? '').localeCompare(b.destino ?? '') * -1 || b.kg - a.kg).map((s, i) => <Fila key={i} t={s.motivo} h={[DESTINO_SUB[s.destino ?? ''] ?? 'Destino sin registrar', s.clasificacion === 'merma_real' && 'Pérdida comprobada', s.codigo].filter(Boolean).join(' · ')}>{kilos(s.kg)}</Fila>)}</details>}
    {j.consumo_kg > 0 && (Math.abs(dif) < 0.05 ? <Fila t="Diferencia pendiente" h="Los registros explican todo el consumo">{kilos(0)}</Fila> : <Fila t={dif > 0 ? 'Diferencia pendiente de explicar' : 'Producido por encima del consumo'} h="No se clasifica como merma">{kilos(Math.abs(dif))}</Fila>)}
    {j.formulas.map((f) => <details key={f.id}><summary>Fórmula del turno · {f.codigo} v{f.version} <Etiqueta t={(f.ingredientes ?? []).some((y) => y.fuera) || f.fuera_de_formula.length ? 'Con diferencias' : 'Sin observaciones'} /></summary>
      {(f.ingredientes ?? []).map((y) => <Fila key={y.producto_id} t={y.nombre} h={`Fórmula ${numero(y.pct, 1)} % · ${y.estimado ? 'Estimado' : 'Registrado'} ${kilos(y.kg)}${y.fuera ? ' · Fuera de tolerancia' : ''}`}>{y.pct_ejecutado === null ? 'Sin dato' : `${numero(y.pct_ejecutado, 1)} %`}</Fila>)}{f.fuera_de_formula.map((y) => <Fila key={y.nombre} t={y.nombre} h="No figura en la fórmula">{kilos(y.kg)}</Fila>)}<small>Desde {momento(f.desde)}{f.hasta ? ` hasta ${momento(f.hasta)}` : ''}. La comparación no corrige consumos.</small></details>)}
    {!j.formulas.length && !/soya/i.test(lineas) && j.consumo_kg > 0 && <Nota>El turno no tiene una fórmula registrada: el consumo no se compara.</Nota>}</>;
}
export function Produccion({ x, n }: P) {
  const m = x.movimientos.filter((y) => !['carga', 'devolucion'].includes(y.tipo));
  return <>{x.silo.length > 0 && <><Cap>Granel de origen</Cap>{x.silo.map((s) => <Fila key={s.id} t={s.codigo} h={`Saldo del lote de origen ${kilos(s.saldo)}`}>{kilos(s.kg)}</Fila>)}</>}{x.jornadas.map((j, i) => <JornadaDetalle key={i} j={j} n={n} lote={x.lote.id} />)}<Cap>{x.lote.codigo}</Cap>
    {m.length ? m.map((y) => <Fila key={y.id} t={MOV[y.tipo] ?? 'Anulación'} h={[momento(y.en), y.unidades ? plural(Math.abs(y.unidades), 'unidad', 'unidades') : null, y.motivo, n(y.usuario)].filter(Boolean).join(' · ')}>{signo(y.kg)}</Fila>) : <p>Sin movimientos de producción registrados.</p>}<Fila t="Producido según el lote">{kilos(x.lote.kg)}</Fila>
    {x.hermanos.length > 0 && !x.jornadas.length && <><Cap>Otros lotes de la misma jornada</Cap>{x.hermanos.map((h) => <Fila key={h.id} t={<Link href={`/calidad/historial?lote=${h.id}`}>{h.codigo}</Link>} h={h.producto}>{kilos(h.kg)}</Fila>)}</>}<Fuente href={`/lotes/${x.lote.id}`}>Consultar la ficha del lote</Fuente></>;
}

// ── Calidad ──
/** Liberación original, cobertura de hoy y aptitud por pedido: tres respuestas distintas. */
export function TresRespuestas({ x, n }: P) {
  const f = x.calidad?.ficha; const l = f?.liberacion; if (!f || x.lote.estado !== 'liberado') return null; const r = f.revision ?? [];
  return <>{l && <Fila t="Liberación original" h={[l.historica && 'Anterior a este módulo', l.motivo, l.automatico ? 'Automático' : n(l.usuario)].filter(Boolean).join(' · ')}>{momento(l.en)}</Fila>}{l?.revisada && <Fila t="Liberación revisada" h={`${l.revisada.motivo} · ${n(l.revisada.usuario)}`}>{momento(l.revisada.en)}</Fila>}
    <Fila t="Cobertura de la producción vigente" h={r.length ? r.map((y, i) => <span key={i}>{i > 0 && <br />}{y.lote_id !== x.lote.id ? `Silo ${y.lote}: ` : ''}{y.motivo}</span>) : 'Sin observaciones'}><Etiqueta t={r.length ? 'Por revisar' : 'Completo'} /></Fila>
    <Fila t="Aptitud para pedidos" h={f.aptitud.length ? f.aptitud.map((y, i) => <span key={i}>{i > 0 && <br />}{y.quien}: {y.falta ?? `${y.nombre} · Cumple`}</span>) : 'Sin requisitos especiales'}>{f.aptitud.length ? <Etiqueta t={f.aptitud.some((y) => y.falta) ? 'Revisar por pedido' : 'Completo'} /> : '—'}</Fila></>;
}
/** Hora de la toma y del registro por separado. La que falta se dice; no se completa. */
export const horasMuestra = (r: { tomada_en: string | null; creado_en: string; tardio_motivo?: string | null; usuario: { nombre: string } | null }) => [r.tomada_en ? `Toma ${momento(r.tomada_en)}` : 'Hora de toma sin registrar', `Registro ${momento(r.creado_en)}`, r.usuario?.nombre ?? 'Sin nombre registrado', r.tardio_motivo && `Tardío: ${r.tardio_motivo}`].filter(Boolean).join(' · ');

// ── Destinos ──
const estadoDestino = (d: Destino) => (d.efectiva ? (d.estado_al_salir === 'liberado' ? 'Salida registrada' : 'Salió sin liberar') : d.pendiente === 'puerta' ? 'Puerta sin marcar' : d.pendiente === 'nota' ? 'Salida sin marcar' : d.pendiente === 'anterior' ? 'Anterior a Portería' : 'En planta');
/** Cada hecho con su hora y su registro. Solo la carga descuenta existencias. */
function DestinoDetalle({ d }: { d: Destino }) {
  return <details><summary>{d.cliente ?? 'Destino reservado'} · {d.placa ?? 'Sin placa'} · {kilos(d.kg)} <Etiqueta t={estadoDestino(d)} /></summary>
    <Fila t="Carga y descuento en Kardex" h={[momento(d.primera), d.documento, d.unidades && plural(d.unidades, 'unidad', 'unidades'), `Lote ${de(d.estado_al_cargar)} al cargar`].filter(Boolean).join(' · ')}>−{kilos(d.cargado_kg)}</Fila>{d.devuelto_kg > 0 && <Fila t="Devuelto de este despacho" h="Compensa solo su propia carga">+{kilos(d.devuelto_kg)}</Fila>}
    <Fila t="Cierre de carga">{d.cierre_carga ? momento(d.cierre_carga) : 'Sin registro'}</Fila>{!d.nota_venta_id && <Fila t="Viaje iniciado" h="Lo avisa la aplicación. No es la salida de Portería.">{d.viaje_desde ? momento(d.viaje_desde) : d.viaje ? 'Sin hora' : 'Sin registro'}</Fila>}
    <Fila t="Salida de Portería" h={[d.pendiente === 'anterior' ? 'Se entregó antes de que Portería marcara salidas: la hora no consta' : !d.efectiva && 'No cuenta como salida hasta confirmarla', d.efectiva && !d.irregular && d.fuente, d.irregular && `Regularización N.º ${d.irregular}, ${d.irregular_estado === 'regularizado' ? 'cerrada' : 'abierta'}`, d.estado_al_salir && `Lote ${de(d.estado_al_salir)} al salir`, d.liberado_despues && `Liberado después, ${momento(d.liberado_despues)}`].filter(Boolean).join(' · ')}>{d.efectiva ? momento(d.efectiva) : 'Sin confirmar'}</Fila>
    <Fila t="Entrega al cliente">{d.entregado ? momento(d.entregado) : 'Sin evidencia'}</Fila></details>;
}
export function Destinos({ x }: P) {
  const dev = suma(x.destinos.map((d) => d.devuelto_kg)); const sin = suma(x.destinos.filter((d) => !d.efectiva && d.pendiente !== 'anterior').map((d) => d.kg));
  if (!x.destinos.length) return <Nota>Sin cargas ni ventas registradas para este lote.</Nota>;
  return <>{x.destinos.map((d) => <DestinoDetalle key={d.clave} d={d} />)}
    {dev > 0 && <><Fila t="Cargas brutas">{kilos(suma(x.destinos.map((d) => d.cargado_kg)))}</Fila><Fila t="Devoluciones">{kilos(dev)}</Fila></>}<Fila t="Descuento neto">{kilos(suma(x.destinos.map((d) => d.kg)))}</Fila>{sin > 0 && <Nota tono="warn">{kilos(sin)} están descontados sin salida confirmada en Portería.</Nota>}<Fuente href={`/lotes/${x.lote.id}`}>Consultar los movimientos del lote</Fuente></>;
}

// ── Incidencias ──
const RUTA: Record<string, (l: string, i: Incidencia) => string> = {
  desviacion: (_, i) => `/calidad/proceso?vista=desviaciones&desviacion=${i.id}`, faltantes: (l) => `/calidad/terminado?lote=${l}`, informes: (l) => `/calidad/laboratorio?lote=${l}`, documental: (l) => `/calidad/laboratorio?lote=${l}`, certificado: (l) => `/calidad/laboratorio?vista=certificados&lote=${l}`, dictamen: (l) => `/calidad/terminado?lote=${l}`,
  revision: (l, i) => `/calidad/terminado?lote=${i.lote_id ?? l}`, puerta: () => '/almacen/salidas', salida: () => '/almacen/salidas', envasado: () => '/produccion/envasado', muestra: () => '/calidad/proceso?vista=historial',
};
const OTRO = { registrado: 'Otra partida', abierto: 'Envasado todavía abierto', terminado_sin_registrar: 'Envasado terminado y sin registrar' } as const;
function detalle(i: Incidencia): string {
  const c = i.cruce; const un = (u: number | null) => (u ? `, ${plural(u, 'unidad', 'unidades')}` : '');
  if (c) return `${c.silo} · ${c.lotes.join(', ')}. Partida de ${momento(c.desde)} a ${momento(c.hasta)}${un(c.unidades)}, registrada ${momento(c.registrado_en)}. ${OTRO[c.otro_tipo]} de ${momento(c.otro_desde)} a ${momento(c.otro_hasta)}${un(c.otro_unidades)}.${c.mismo_responsable ? ` Mismo responsable: ${c.responsable ?? 'sin nombre'}.` : ''}${c.solo_registro ? ' Solo coincide la hora del registro.' : ''}`;
  return i.detalle ?? [i.kg !== undefined ? i.placa ?? 'Sin placa' : null, i.kg !== undefined ? kilos(i.kg) : null, i.en && momento(i.en), i.despues && `Liberado después, ${momento(i.despues)}`].filter(Boolean).join(' · ');
}
/** Encabezado con que una nota queda unida a su incidencia. */
export const rotulo = (i: Incidencia) => `${i.titulo}${i.placa ? ` · ${i.placa}` : ''}`;
export function Incidencias({ x, n, ver, anotar }: P & { ver?: (b: number) => void; anotar?: (i: Incidencia) => void }) {
  const notas = (i: Incidencia) => x.notas.filter((q) => (i.tipo === 'desviacion' ? q.objeto_id === i.id : q.texto.startsWith(`${rotulo(i)}: `)));
  const una = (i: Incidencia) => { const no = notas(i); return <div className="issue" key={i.clave}><hr /><div className="row"><h3 className="grow">{i.titulo}</h3><Etiqueta t={no.length ? 'En seguimiento' : 'Por verificar'} /></div><p>{detalle(i)}</p><b>{i.area}</b><p>{i.accion}</p>{no.map((q) => <Nota key={q.id}>{q.texto.replace(`${rotulo(i)}: `, '')} · {n(q.usuario)} · {momento(q.en)}</Nota>)}
    {ver && <div className="row"><button type="button" onClick={() => ver(i.bloque)}>Ver evidencia</button>{RUTA[i.tipo] && <Link className="bt" href={RUTA[i.tipo]!(x.lote.id, i)}>Resolver en su origen</Link>}{anotar && <button type="button" onClick={() => anotar(i)}>Añadir nota</button>}</div>}</div>; };
  return <>{!x.incidencias.length ? <Nota>Sin incidencias abiertas en este expediente.</Nota> : CATEGORIAS.map(([k, nombre, texto]) => { const g = x.incidencias.filter((i) => categoriaDe(i) === k); return (g.length > 0 || k === 'operativa') && <div key={k}><Cap>{nombre} · {g.length}</Cap><small>{g.length ? texto : 'Sin incidencias operativas abiertas. Quedan requisitos por completar.'}</small>{g.map(una)}</div>; })}
    {x.antecedentes.length > 0 && <details><summary>Resueltas · {x.antecedentes.length}</summary>{x.antecedentes.map((a, i) => <Fila key={i} t={a.titulo} h={[a.detalle, n(a.usuario)].filter(Boolean).join(' · ')}>{momento(a.en)}</Fila>)}</details>}</>;
}
