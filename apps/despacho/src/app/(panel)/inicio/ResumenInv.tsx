'use client';
import Link from 'next/link';
import { useRouter } from 'next/navigation';
import { useEffect, useState, type ReactNode } from 'react';
import { useEmpresa } from '@/componentes/EmpresaContexto';
import { fechaBo, fechaHoraBo } from '@/lib/fechas';
import { DETALLES_INV, NIVEL_ASUNTO, type AsuntoInv, type DetalleInv } from '@/lib/panel/inventarios';
import { SECTOR } from '@/lib/panel/almacen';
import { EVIDENCIA, PORCION, PRECEDENCIA, autonomia, brechas, pendienteDe, proyectado, textoAutonomia } from '@/lib/panel/reglasInv';
import { GRUPO, PASO, type Escenario, type Grupo, type PosicionVista, type VistaInv } from '@/lib/panel/resumenInv';
import { Ventana } from './Capacidad';
import { Actualizacion } from './Simulacion';

/** Resumen de Inventarios y Calidad (01.03-A). Dibuja la instantánea que arma el servidor; los seis detalles son parte del Resumen. Ningún botón registra, libera, reserva, cuenta ni ajusta. */
const MIN = 60_000, es = (x: number, d: number) => x.toLocaleString('es-BO', { maximumFractionDigits: d }), pct = (x: number | null) => (x === null ? 'Sin base' : `${es(x, 1)} %`), n = (x: number, uno: string, varios: string) => `${x} ${x === 1 ? uno : varios}`;
type Kg = (x: number | null, falta?: string) => string;
/** En toneladas se ven hasta tres decimales; en kilos, los que tenga el registro. */
const formato = (t: boolean): Kg => (x, falta = 'Sin dato') => (x === null ? falta : `${t ? es(x / 1000, 3) : es(x, 1)}\u00a0${t ? 't' : 'kg'}`);
/** Los textos que arma el servidor llevan kilos: aquí se pasan a la unidad elegida. */
const enUnidad = (s: string, t: boolean) => (t ? s.replace(/(-?\d[\d.]*(?:,\d+)?) kg/g, (_, x: string) => `${es(Number(x.replaceAll('.', '').replace(',', '.')) / 1000, 3)} t`) : s);

const Linea = ({ t, children, tono }: { t: ReactNode; children: ReactNode; tono?: 'atencion' | 'alerta' }) => <div className="rg-renglon"><dt>{t}</dt><dd className={tono}>{children}</dd></div>;
const Caja = ({ id, titulo, ver, nota, children }: { id: string; titulo: string; ver?: ReactNode; nota?: ReactNode; children: ReactNode }) => <section className="rg-decidir ri-caja" aria-labelledby={`ri-${id}`}><header><h2 id={`ri-${id}`}>{titulo}</h2>{ver}</header>{nota && <p className="pg-nota">{nota}</p>}{children}</section>;
interface Col { t: string; der?: boolean }
/** Tabla que en el celular se lee como tarjetas. */
function Tabla({ titulo, cols, filas, vacio = 'Nada que mostrar.' }: { titulo: string; cols: Col[]; filas: ReactNode[][]; vacio?: string }) {
  return !filas.length ? <p className="pg-vacio">{vacio}</p> : (
    <div className="tabla-desplazable" tabIndex={0} role="region" aria-label={titulo}><table className={`pg-tabla pg-apilable${cols.length > 7 ? ' pg-ancha' : ''}`}>
      <thead><tr>{cols.map((c) => <th key={c.t} scope="col" className={c.der ? 'der' : undefined}>{c.t}</th>)}</tr></thead>
      <tbody>{filas.map((f, i) => <tr key={i}>{f.map((c, k) => <td key={k} data-t={cols[k]!.t} className={cols[k]!.der ? 'der' : undefined}>{c}</td>)}</tr>)}</tbody>
    </table></div>
  );
}
const Marca = ({ tono, children }: { tono: 'bien' | 'atencion' | 'alerta'; children: ReactNode }) => <span className={`pg-tono ${tono}`}><span aria-hidden="true">{tono === 'bien' ? '✓' : tono === 'alerta' ? '▲' : '!'}</span> {children}</span>;
const diferencia = (d: { kg: number; pct: number | null } | null, kg: Kg) => (d ? `${d.kg > 0 ? '+' : ''}${kg(d.kg)}${d.pct === null ? '' : `, ${pct(d.pct)}`}` : 'Sin base');

interface Propio { v: VistaInv; kg: Kg; t: boolean; ir: (d: DetalleInv) => void }
/** De dónde sale una tarjeta: cálculo, fuente, hora, método, confianza, lo que no entra y las excepciones. */
function Origen({ filas, ver, texto }: { filas: [string, ReactNode][]; ver: () => void; texto: string }) {
  return <><dl>{filas.map(([a, b]) => <Linea key={a} t={a}>{b}</Linea>)}</dl><button type="button" className="boton" onClick={(e) => { e.currentTarget.closest('dialog')?.close(); ver(); }}>{texto}</button></>;
}
function Tarjetas({ v, kg, ir }: Propio) {
  const c = v.cobertura, t = v.terminado, hora = fechaHoraBo(v.corte), sinNegativos = v.negativos === null ? 'No se pudo comprobar si hay saldos negativos' : v.negativos ? `${n(v.negativos, 'saldo negativo', 'saldos negativos')} por revisar` : 'Sin saldos negativos', sueltos = v.posiciones.filter((p) => p.sinUbicar && p.kg > 0).reduce((s, p) => s + p.lotes.length, 0);
  const tarjeta = (titulo: string, valor: string, lineas: ReactNode[], filas: [string, ReactNode][], destino: DetalleInv, texto: string, clase = '') => (
    <Ventana titulo={titulo} clase={`ri-tarjeta ${clase}`} etiqueta={`${titulo}: ${valor}. Ver de dónde sale`} abrir={<><span className="ri-nombre">{titulo}</span><strong>{valor}</strong>{lineas.map((x, i) => <small key={i}>{x}</small>)}</>}><Origen filas={filas} ver={() => ir(destino)} texto={texto} /></Ventana>
  );
  return (
    <section className="ri-tarjetas" aria-label="El inventario ahora">
      {tarjeta('Inventario contable de productos', kg(v.total), [`${v.lotes} lotes en libros. Incluye lo retenido`, 'Sin envases, repuestos ni producto en proceso'], [['Cálculo', 'Suma del saldo de cada lote, una sola vez'], ['Fuente', 'Lotes y sus movimientos'], ['Hora del dato', hora], ['Método', 'Registrado en libros'], ['Confianza', c.pctKg ? `${pct(c.pctKg)} con medición vigente` : 'Sin medición vigente'], ['No entra', 'Envases, repuestos, producto en proceso y lo ya cargado en camiones'], ['Excepciones', `${sueltos ? `${n(sueltos, 'lote sin ubicación', 'lotes sin ubicación')}. ` : ''}${sinNegativos}`]], 'composicion', 'Ver la composición', 'principal')}
      {tarjeta('Cobertura física vigente', pct(c.pctKg), [`${kg(c.cubierto)} de ${kg(c.kg)}`, `${c.verificadas} de ${n(c.universo, 'ubicación', 'ubicaciones')} con saldo`], [['Cálculo', 'Kilos en libros de lo que se midió, sobre todos los kilos'], ['Qué vale', `Un conteo de hasta ${v.vigencia} días y sin movimientos después`], ['Qué no vale', 'Declarar un silo vacío, estimar a la vista o que nadie haya anotado nada'], ['Fuente', 'Conteos de silos, conteo general y movimientos'], ['Hora del dato', hora], ['Excepciones', `${n(v.posiciones.filter((p) => p.kg > 0 && p.evidencia === 'declarado').length, 'vacío declarado que después recibió producto', 'vacíos declarados que después recibieron producto')}; ${n(c.vacias, 'ubicación sin saldo por comprobar', 'ubicaciones sin saldo por comprobar')}`]], 'corte', 'Ver las mediciones', c.pctKg !== null && c.pctKg >= 95 ? '' : 'atencion')}
      {tarjeta('Producto terminado', kg(t.total), [`Granel ${kg(t.granel)}; envasado ${kg(t.envasado)}`, `Liberado ${kg(t.liberado)}; pendiente ${kg(t.pendiente)}`], [['Cálculo', 'Granel más envasado. Envasar no fabrica: pasa de un lado al otro'], ...t.unidades.map((u): [string, ReactNode] => [u.presentacion, `${es(u.unidades, 0)} unidades, ${kg(u.kg)}`]), ['Peso de los sacos', 'El que lleva cada lote en libros'], ['Fuente', 'Lotes terminados'], ['Hora del dato', hora], ['No entra', 'Lo cargado en camiones: ya se descontó']], 'disponibilidad', 'Ver la disponibilidad')}
      {tarjeta('Pendiente o restringido por Calidad', kg(v.calidad.total), [v.calidad.total ? v.calidad.matriz.filter((m) => m.restringido > 0).map((m) => `${m.nombre} ${kg(m.restringido)}`).join('; ') : 'Nada pendiente en los registros', 'Es parte del inventario contable'], [['Cálculo', 'Cada kilo en un solo estado, aunque tenga varios motivos'], ...PRECEDENCIA.filter((p) => p !== 'liberado').flatMap((p): [string, ReactNode][] => { const x = v.calidad.matriz.reduce((s, m) => s + (m.porEstado[p] ?? 0), 0); return x > 0 ? [[PORCION[p], kg(x)]] : []; }), ['Fuente', 'Estado de cada lote, retenciones y análisis'], ['Hora del dato', hora], ['Confianza', 'Que el ERP lo permita no es un visto bueno de Calidad']], 'calidad', 'Ver los lotes', v.calidad.total ? 'alerta' : '')}
    </section>
  );
}
/** ¿Se puede seguir descargando y despachando? Va antes que cualquier hora de autonomía. */
function Riesgo({ v, kg, ir }: Propio) {
  const s = v.silos, b = v.calidad.bloqueos[1]!, medidos = s?.lista.some((x) => x.fisico !== null);
  return (
    <ul className="ri-riesgo" aria-label="Riesgo inmediato">
      <li className={s?.limite.length ? 'alerta' : ''}><button type="button" onClick={() => ir('silos')}><strong>Descargar harina</strong><span>{!s ? 'No se pudieron leer los silos' : `${s.limite.length ? `${s.limite.join(' y ')} al límite en libros. ` : ''}Espacio en libros: ${kg(s.libre)}`}</span><small>{medidos ? 'Medido solo en parte: compruebe en planta' : 'Sin medición vigente: compruebe el nivel antes de descargar'}</small></button></li>
      <li className={v.calidad.lotes.length ? 'alerta' : ''}><button type="button" onClick={() => ir('calidad')}><strong>Usar o despachar</strong><span>{v.calidad.lotes.length ? `${n(v.calidad.lotes.length, 'lote', 'lotes')} sin liberar, ${kg(v.calidad.total)}` : 'Ningún lote restringido'}</span><small>{b.hoy}{b.tono === 'alerta' ? ': el camión se puede cargar igual' : ''}</small></button></li>
      <li className={s?.sinBase ? 'atencion' : ''}><button type="button" onClick={() => ir('silos')}><strong>Turno de harina</strong><span>{s?.curso ? `Falta anotar unos ${kg(s.curso.kg)}, según sus horas de marcha` : s?.sinBase ? 'Abierto, sin horas de marcha: no se estima' : 'Ninguno abierto'}</span><small>{s?.sinBase ? `${s.sinBase.motivo}. No se suma a los libros` : 'Una estimación nunca se suma a los libros'}</small></button></li>
    </ul>
  );
}
const COLOR: Record<Grupo, string> = { materia_prima: 'g1', aditivo: 'g2', subproducto: 'g3', granel: 'g4', envasado: 'g5', otro: 'g6' };
function Barra({ v, kg }: { v: VistaInv; kg: Kg }) {
  return (
    <>
      <div className="ri-barra" aria-hidden="true">{v.grupos.map((g) => <i key={g.grupo} className={COLOR[g.grupo]} style={{ width: `${g.pct ?? 0}%` }} />)}</div>
      <dl>{v.grupos.map((g) => <Linea key={g.grupo} t={<><i className={`ri-punto ${COLOR[g.grupo]}`} aria-hidden="true" />{g.nombre}</>}>{kg(g.kg)} <small>{pct(g.pct)}</small></Linea>)}<Linea t={<strong>Total en libros</strong>}>{kg(v.total)}</Linea></dl>
    </>
  );
}
function Prioridades({ xs, t, bandeja }: { xs: AsuntoInv[]; t: boolean; bandeja: string }) {
  const [todos, setTodos] = useState(false), ver = todos ? xs : xs.slice(0, 5);
  return (
    <Caja id="asuntos" titulo="Qué resolver primero" ver={<Link className="pg-detalle" href={bandeja}>Ver todos los pendientes</Link>}>
      {!xs.length ? <p className="pg-vacio">Ningún asunto abierto en las cifras de inventario.</p> : <ol className="ri-asuntos">{ver.map((x, i) => (
        <li key={x.id}><Ventana titulo={x.titulo} clase={`pc-caso ${x.clase}`} abrir={<><b aria-hidden="true">{i + 1}</b><span className="rg-asunto"><strong>{x.titulo}</strong><small>{enUnidad(x.dato, t)}</small><small><span className={x.vencido ? 'pg-rojo' : undefined}>{x.plazo}</span> · {x.responsable}</small></span><em aria-hidden="true">›</em></>}>
          <dl><Linea t="Grupo">{NIVEL_ASUNTO[x.nivel]}</Linea><Linea t="Qué se sabe">{enUnidad(x.dato, t)}</Linea><Linea t="Si no se resuelve">{x.consecuencia}</Linea><Linea t="A quién le toca">{x.responsable}</Linea><Linea t="Plazo">{x.plazo}</Linea><Linea t="Control">{x.control}</Linea></dl><Link className="boton" href={x.enlace}>Abrir el respaldo</Link>
        </Ventana></li>
      ))}</ol>}
      {xs.length > 5 && <button type="button" className="boton secundario" onClick={() => setTodos(!todos)}>{todos ? 'Ver solo los primeros 5' : `Ver los ${xs.length}`}</button>}
    </Caja>
  );
}
const rango = (x: { min: number; max: number }, kg: Kg) => (x.max - x.min > 0.05 ? `Por validar: de ${kg(x.min)} a ${kg(x.max)}` : kg(x.min));
function General(p: Propio & { asuntos: AsuntoInv[]; bandeja: string }) {
  const { v, kg, ir } = p, ve = v.ventas, x = v.pasos, falta = v.checklist.filter((q) => q.estado === 'pendiente').length, sin = v.checklist.filter((q) => q.estado === 'sin-comprobar').length;
  const ver = (d: DetalleInv, t: string) => <button type="button" className="pg-detalle ri-ver" onClick={() => ir(d)}>{t}</button>;
  return (
    <>
      <div className="rg-dos"><Prioridades xs={p.asuntos} t={p.t} bandeja={p.bandeja} /><Caja id="composicion" titulo="Composición en libros" ver={ver('composicion', 'Ver ubicaciones')}><Barra v={v} kg={kg} /></Caja></div>
      <div className="rg-dos">
        <Caja id="ofrecer" titulo="Qué se puede ofrecer" ver={ver('disponibilidad', 'Ver supuestos')}>{!ve ? <p className="pg-vacio">No se pudieron leer las existencias o los pedidos: sin dato, no es cero.</p> : <dl>
          <Linea t="En sacos, liberado y sin reserva">{kg(ve.total.sacos - ve.total.restringido - ve.total.reserva)}</Linea><Linea t="Libre para ventas nuevas" tono={ve.total.libre.max > ve.total.libre.min ? 'atencion' : undefined}>{rango(ve.total.libre, kg)}</Linea>
          <Linea t="Falta producir o liberar">{kg(ve.brecha.conLiberado)} en {n(ve.conLiberado.ventas, 'venta', 'ventas')}</Linea><Linea t="Si se libera lo pendiente, falta producir">{kg(ve.brecha.condicionado)} en {n(ve.condicionado.ventas, 'venta', 'ventas')}</Linea>
          <Linea t="Entregas vencidas sin cubrir" tono={ve.conLiberado.vencidas ? 'alerta' : undefined}>{ve.conLiberado.vencidas ? `${ve.conLiberado.vencidas}, desde el ${fechaBo(ve.conLiberado.primera!)}` : 'Ninguna'}</Linea><Linea t="Próxima entrega sin cubrir">{ve.conLiberado.proxima ? fechaBo(ve.conLiberado.proxima) : 'Ninguna'}</Linea></dl>}</Caja>
        <Caja id="corte" titulo={v.previsto ? `Corte del ${fechaHoraBo(v.previsto)}` : 'Próximo conteo general'} ver={ver('corte', 'Ver la preparación')}><dl>
          <Linea t="Ubicaciones comprobadas" tono={v.cobertura.pendientes ? 'atencion' : undefined}>{v.cobertura.verificadas} de {v.cobertura.universo}</Linea><Linea t="Turnos abiertos" tono={!x || x.abiertos ? 'atencion' : undefined}>{x ? x.abiertos : 'Sin dato'}</Linea><Linea t="Documentos por aprobar" tono={!x || x.acciones ? 'atencion' : undefined}>{x ? x.acciones : 'Sin dato'}</Linea>
          <Linea t="Preparación" tono={falta || sin ? 'atencion' : undefined}>{falta} pendientes y {sin} por confirmar</Linea><Linea t="Conteo general">{v.abierto ? `Abierto, corte del ${fechaHoraBo(v.abierto)}` : 'Sin abrir'}</Linea></dl><p className="pg-nota">Esta pantalla no abre el conteo. Quien cuenta no debe verla.</p></Caja>
      </div>
    </>
  );
}
function Posicion({ p, kg }: { p: PosicionVista; kg: Kg }) {
  return (
    <Ventana titulo={p.nombre === p.codigo ? p.codigo : `${p.codigo}, ${p.nombre}`} clase={`ri-sitio${p.sinUbicar ? ' atencion' : ''}`} etiqueta={`${p.codigo}: ${kg(p.kg)} en libros. ${p.kg ? EVIDENCIA[p.evidencia] : 'Sin saldo'}`}
      abrir={<><strong>{p.codigo}</strong><span>{kg(p.kg)}</span><small>{!p.kg ? (p.verificada ? 'Vacía, comprobada' : 'Comprobar vacía') : p.verificada ? '✓ Medida' : 'Sin medición vigente'}</small>{p.restringido > 0 && <small className="pg-rojo">▲ Con producto sin liberar</small>}</>}>
      <dl><Linea t="Sector">{SECTOR[p.sector]}{p.virtual ? ', ubicación virtual' : ''}</Linea><Linea t="Producto">{p.productos || 'Sin saldo'}</Linea><Linea t="En libros">{kg(p.kg)}</Linea><Linea t="Físico vigente">{kg(p.fisico, 'Sin medición')}</Linea><Linea t="Diferencia">{diferencia(p.diferencia, kg)}</Linea><Linea t="Último control">{p.prueba}</Linea>{p.capacidad !== null && <Linea t="Capacidad del catálogo">{kg(p.capacidad)}</Linea>}{p.restringido > 0 && <Linea t="Sin liberar" tono="alerta">{kg(p.restringido)}</Linea>}<Linea t="Qué hacer">{p.accion}</Linea></dl>
      {p.virtual && <p className="pg-nota">Junta los big bags que están por la planta. Cada bolsa se cuenta una sola vez, donde esté.</p>}
      {p.lotes.length > 0 && <ul className="pi-lotes" aria-label="Lotes">{p.lotes.slice(0, 20).map((l) => <li key={l.id}><Link href={`/lotes/${l.id}`}>{l.codigo}</Link><span>{l.producto}{l.restringido ? `, ${l.estado.toLowerCase()}` : ''}</span><span>{kg(l.kg)}</span></li>)}</ul>}{p.lotes.length > 20 && <p className="pg-nota">Y {p.lotes.length - 20} lotes más en Terminados o Materiales.</p>}
      {p.enlace && <Link className="boton secundario" href={p.enlace}>Abrir silos</Link>}
    </Ventana>
  );
}
function Composicion({ v, kg, extra }: Propio & { extra: ReactNode }) {
  const [g, setG] = useState<Grupo | 'todas' | 'sin'>('todas'), xs = v.posiciones.filter((p) => g === 'todas' || (g === 'sin' ? !p.kg || p.sinUbicar : p.grupos.includes(g))), redondeo = Math.abs(v.grupos.reduce((s, x) => s + Math.round(x.kg), 0) - Math.round(v.total));
  return (
    <>
      <Caja id="grupos" titulo="Composición y control físico" nota={`La diferencia compara solo lo que se contó y sigue vigente.${redondeo ? ' Si suma los kilos enteros puede faltar o sobrar uno: es redondeo, los decimales cierran.' : ''}`}><Barra v={v} kg={kg} />
        <Tabla titulo="Composición y control físico" cols={[{ t: 'Grupo' }, { t: 'En libros', der: true }, { t: 'Contado y vigente', der: true }, { t: 'Diferencia', der: true }, { t: 'Calidad pendiente', der: true }, { t: 'Método' }, { t: 'Fecha' }]} filas={[...v.grupos.map((x) => [x.nombre, kg(x.kg), kg(x.fisico, 'Sin medición'), diferencia(x.diferencia, kg), kg(x.calidad), x.metodo, x.fecha ? fechaHoraBo(x.fecha) : '—']), [<strong key="t">Total</strong>, <strong key="k">{kg(v.total)}</strong>, kg(v.grupos.some((x) => x.fisico !== null) ? v.grupos.reduce((s, x) => s + (x.fisico ?? 0), 0) : null, 'Sin medición'), v.grupos.some((x) => x.diferencia) ? `${kg(v.grupos.reduce((s, x) => s + (x.diferencia?.kg ?? 0), 0))}, sobre ${kg(v.grupos.reduce((s, x) => s + x.base, 0))} contados` : 'Sin base', kg(v.calidad.total), '', '']]} />
      </Caja>
      <section className="pg-seccion" aria-labelledby="ri-mapa"><header><h2 id="ri-mapa">Ubicaciones</h2></header><p className="pg-nota">Un esquema por sectores, no un plano. {v.cobertura.universo} con saldo y {v.cobertura.vacias} sin saldo. Toque una para ver sus lotes y su último control.</p>
        <div className="pc-accesos" role="group" aria-label="Qué ubicaciones mostrar">{([['todas', 'Todas'], ...v.grupos.map((x) => [x.grupo, GRUPO[x.grupo]]), ['sin', 'Sin saldo o sin ubicar']] as [typeof g, string][]).map(([k, t]) => <button key={k} type="button" aria-pressed={g === k} onClick={() => setG(k)}>{t}</button>)}</div>
        {!xs.length ? <p className="pg-vacio">Ninguna ubicación en este grupo.</p> : <ul className="ri-sitios">{xs.map((p) => <li key={p.id}><Posicion p={p} kg={kg} /></li>)}</ul>}
      </section>
      <Caja id="aparte" titulo="Fuera de este total"><dl>{v.aparte.map((x) => <Linea key={x.que} t={x.que}>{x.hoy}</Linea>)}</dl></Caja>
      {extra}
    </>
  );
}
function Simulador({ v, kg }: { v: VistaInv; kg: Kg }) {
  const s = v.silos!, maquinas = s.maquinas.length ? s.maquinas : s.nominalHora ? [{ nombre: 'La línea', nominal: s.nominalHora }] : [], inicio = () => ({ horas: maquinas.map((_, i) => String(Math.round((s.curso?.equipos?.length === maquinas.length ? s.curso.equipos[i]!.horas : 0) * 100) / 100)), factor: s.factor === null ? '' : String(Math.round(s.factor * 1000) / 10), envasado: '0', sale: '0' });
  const [x, setX] = useState(inicio), num = (t: string) => (t.trim() === '' ? NaN : Number(t)), hs = x.horas.map(num), f = num(x.factor), e = num(x.envasado), sale = num(x.sale), bien = maquinas.length > 0 && hs.every((h) => h >= 0 && h <= 24) && f >= 0 && f <= 100 && e >= 0 && e <= s.contable && sale >= 0;
  const p = bien ? pendienteDe(hs.map((h, i) => ({ horas: h, nominal: maquinas[i]!.nominal })), f / 100, s.curso?.anotado ?? 0) : null, r = p && proyectado({ contable: s.contable, capacidad: s.contable + s.libre, entradas: p.pendiente, salidas: e }), entra = (maquinas.reduce((a, m) => a + m.nominal, 0) * f) / 100;
  const campo = (t: string, valor: string, poner: (y: string) => void, paso: string, max?: number) => <label key={t}>{t}<input type="number" inputMode="decimal" min="0" max={max} step={paso} value={valor} onChange={(q) => poner(q.target.value)} /></label>;
  return (
    <div className="rg-dos">
      <Caja id="simular" titulo="Probar un escenario" nota="Es una simulación: no cambia saldos ni parámetros y se borra al salir. Escriba solo horas que todavía no están en los libros.">
        <div className="rg-campos">{maquinas.map((m, i) => campo(`${m.nombre}, horas de marcha`, x.horas[i]!, (y) => setX({ ...x, horas: x.horas.map((h, k) => (k === i ? y : h)) }), '0.25', 24))}{campo('Factor, %', x.factor, (y) => setX({ ...x, factor: y }), '1', 100)}{campo('Envasado sin descontar, kg', x.envasado, (y) => setX({ ...x, envasado: y }), '50')}{campo('Envasado que sigue, kg por hora', x.sale, (y) => setX({ ...x, sale: y }), '50')}</div>
        <button type="button" className="boton secundario" onClick={() => setX(inicio())}>Restablecer</button>
      </Caja>
      <Caja id="proyeccion" titulo="Proyección de todos los silos, simulada"><div aria-live="polite">{!p || !r ? <p className="pg-vacio">{maquinas.length ? 'Revise los valores: hasta 24 horas, un factor de 0 a 100 y un envasado que no pase lo que hay en libros.' : 'Falta la capacidad de las máquinas en el catálogo.'}</p> : <>
        <p className="ri-grande">{r.margen < 0 ? 'Faltaría lugar para ' : 'Quedarían '}{kg(Math.abs(r.margen))}</p>
        <dl><Linea t="En libros">{kg(s.contable)}</Linea><Linea t="Entrada estimada sin anotar">+ {kg(p.pendiente)}</Linea>{!!s.curso?.anotado && <Linea t="Ya anotado por el turno, descontado">{kg(s.curso.anotado)}</Linea>}{p.sobra > 0 && <Linea t="El turno anotó más de lo que dan sus horas" tono="alerta">{kg(p.sobra)}</Linea>}<Linea t="Envasado sin descontar">− {kg(e)}</Linea><Linea t="Saldo proyectado">{kg(r.saldo)}</Linea><Linea t="Espacio en libros antes de esto">{kg(s.libre)}</Linea><Linea t="Ritmo supuesto">{kg(entra)} por hora</Linea><Linea t="Tiempo teórico hasta llenar">{textoAutonomia(autonomia(r.margen, entra, sale))}</Linea><Linea t="Hora de referencia">{fechaHoraBo(v.corte)}</Linea></dl></>}</div>
        <p className="pg-nota">No dice a qué silo descargar ni autoriza a llenar. La capacidad y el factor son del catálogo: nadie los midió.</p>
      </Caja>
    </div>
  );
}
function Silos({ v, kg, enlace }: Propio & { enlace: string }) {
  const s = v.silos; if (!s) return <p className="aviso-alerta" role="alert">No se pudieron leer los silos de harina: sin dato, no es cero.</p>;
  return (
    <>
      <Caja id="capacidad" titulo={`Harina, capacidad por silo${s.provisional ? ', provisional' : ''}`} ver={<Link className="pg-detalle" href={enlace}>Abrir Silos</Link>} nota={s.provisional ? 'Nadie comprobó la capacidad útil: se usa la del catálogo.' : undefined}>
        <ul className="ri-silos">{s.lista.map((x) => (
          <li key={x.codigo}><Ventana titulo={x.codigo} clase={`ri-silo${x.pct !== null && x.pct >= 99.95 ? ' lleno' : ''}`} etiqueta={`${x.codigo}: ${pct(x.pct)} ocupado en libros`} abrir={<><strong>{x.codigo}</strong><span className="rg-tanque" aria-hidden="true"><i className={x.pct !== null && x.pct >= 99.95 ? 'alerta' : x.pct !== null && x.pct >= 90 ? 'atencion' : ''} style={{ height: `${Math.min(100, x.pct ?? 0)}%` }} /></span><span>{pct(x.pct)}</span><small>{kg(x.kg)} en libros</small><small>{x.exceso > 0 ? `▲ ${kg(x.exceso)} de más` : `Espacio en libros ${kg(x.libre, 'sin base')}`}</small></>}>
            <dl><Linea t="En libros">{kg(x.kg)}</Linea><Linea t="Capacidad nominal">{kg(x.nominal, 'Sin cargar')}</Linea><Linea t="Capacidad útil comprobada">{kg(x.util, 'Sin comprobar')}</Linea><Linea t="Espacio teórico">{kg(x.libre, 'Sin base')}</Linea>{x.exceso > 0 && <Linea t="Sobre su capacidad" tono="alerta">{kg(x.exceso)}</Linea>}<Linea t="Nivel físico">{kg(x.fisico, 'Sin medición vigente')}</Linea><Linea t="Último control">{x.prueba}</Linea>{x.restringido > 0 && <Linea t="Sin liberar" tono="alerta">{kg(x.restringido)}</Linea>}{x.compatible && <Linea t="No suma espacio">{x.compatible}</Linea>}<Linea t="Qué hacer">{x.accion}</Linea></dl><Link className="boton secundario" href="/produccion/silos/existencias">Abrir silos</Link>
          </Ventana></li>
        ))}</ul>
        <dl><Linea t="Capacidad de referencia">{kg(s.nominal)}</Linea><Linea t="En libros">{kg(s.contable)}</Linea><Linea t="Espacio en libros, silo por silo">{kg(s.libre)}</Linea><Linea t="Sobre la capacidad de su silo" tono={s.exceso > 0 ? 'alerta' : undefined}>{kg(s.exceso)}</Linea><Linea t="Espacio físico comprobado">{s.lista.every((x) => x.fisico !== null) ? kg(s.lista.reduce((a, x) => a + Math.max(0, (x.util ?? x.nominal ?? 0) - x.fisico!), 0)) : 'Sin medición vigente'}</Linea>
          <Linea t="Turno abierto" tono={s.sinBase ? 'atencion' : undefined}>{s.curso ? `${(s.curso.equipos ?? []).map((q) => `${es(q.horas, 1)} h`).join(' y ')} de marcha desde las ${fechaHoraBo(s.curso.desde).slice(11)}: unos ${kg(s.curso.kg)} sin anotar` : s.sinBase ? `Sin base. ${s.sinBase.motivo}` : 'Ninguno'}</Linea></dl>
      </Caja>
      <Simulador key={v.leido} v={v} kg={kg} />
    </>
  );
}
type Hipotesis = 'sin' | 'si' | 'no';
function Disponibilidad({ v, kg, enlace }: Propio & { enlace: string }) {
  const [h, setH] = useState<Hipotesis>('sin'), ve = v.ventas; if (!ve) return <p className="aviso-alerta" role="alert">No se pudieron leer las existencias o los pedidos: sin dato, no es cero.</p>;
  const t = ve.total, x = { demanda: ve.demanda, sacos: ve.cubierto, granel: ve.granel.asignado, pendiente: ve.pedidos.reduce((s, p) => s + p.espera, 0) }, b = brechas({ ...x, incompatible: h === 'no' ? t.condicionado : 0 }), fila = (e: Escenario) => (e.ventas ? `${kg(e.kg)} en ${n(e.ventas, 'venta', 'ventas')}` : 'Nada');
  return (
    <>
      <div className="rg-dos">
        <Caja id="recorrido" titulo="Del terminado a los sacos libres" ver={<Link className="pg-detalle" href={enlace}>Abrir Compromisos</Link>}><dl>
          <Linea t="Terminado en libros">{kg(v.terminado.total)}</Linea><Linea t="A granel: primero hay que envasarlo">− {kg(v.terminado.granel)}</Linea><Linea t="En sacos, pendiente o restringido">− {kg(t.restringido)}</Linea><Linea t="Con reserva formal">− {kg(t.reserva)}</Linea><Linea t="En sacos, liberado y sin reserva">{kg(t.sacos - t.restringido - t.reserva)}</Linea><Linea t="Asignado a pedidos definidos">− {kg(t.asignado)}</Linea><Linea t="Asignado a pedidos por validar" tono={t.condicionado > 0 ? 'atencion' : undefined}>{kg(t.condicionado)}</Linea><Linea t="Libre confirmado">{kg(t.libre.min)}</Linea>
          {t.carga > 0 && <Linea t="Cargado y sin salir, ya descontado">{kg(t.carga)}</Linea>}{t.enRiesgo > 0 && <Linea t="Reserva en riesgo" tono="alerta">{kg(t.enRiesgo)}</Linea>}</dl></Caja>
        <Caja id="hipotesis" titulo="Si los pedidos sin especificar aceptan ese producto" nota="Es una hipótesis: no cambia pedidos ni reservas. La especificación la confirma Comercial en el pedido.">
          <label className="ri-elegir">Compatibilidad<select value={h} onChange={(e) => setH(e.target.value as Hipotesis)}><option value="sin">Sin confirmar</option><option value="si">Les sirve</option><option value="no">No les sirve</option></select></label>
          <div aria-live="polite"><p className="ri-grande">{h === 'sin' ? rango(t.libre, kg) : kg(h === 'si' ? t.libre.min : t.libre.max)}</p><dl><Linea t="Libre para ventas nuevas">{h === 'sin' ? (t.condicionado > 0 ? 'No prometer hasta validar' : 'Confirmado') : 'Bajo esta hipótesis'}</Linea><Linea t="Falta producir o liberar">{kg(b.conLiberado)}</Linea><Linea t="Falta producir, si se libera lo pendiente">{kg(b.condicionado)}</Linea></dl></div></Caja>
      </div>
      <Caja id="productos" titulo="Por producto, en sacos"><Tabla titulo="Por producto, en sacos" vacio="No hay producto en sacos." cols={[{ t: 'Producto' }, { t: 'En libros', der: true }, { t: 'Restringido', der: true }, { t: 'Reserva formal', der: true }, { t: 'Asignado', der: true }, { t: 'Por validar', der: true }, { t: 'Libre', der: true }]} filas={ve.productos.map((p) => [p.producto, kg(p.sacos), kg(p.restringido), kg(p.reserva), kg(p.asignado), kg(p.condicionado), rango(p.libre, kg)])} /></Caja>
      <Caja id="horizontes" titulo="Demanda por fecha" nota="Acumulado: el de 30 días incluye al de 7 y lo vencido entra en todos. No se suman."><Tabla titulo="Demanda por fecha" cols={[{ t: 'Hasta' }, { t: 'Ventas', der: true }, { t: 'Por entregar', der: true }, { t: 'Falta producir o liberar', der: true }, { t: 'Falta producir, si se libera', der: true }, { t: 'Primera afectada' }, { t: 'Próxima afectada' }]} filas={ve.horizontes.map((q) => [`${q.dias} días`, q.ventas, kg(q.demanda), fila(q.conLiberado), fila(q.condicionado), q.conLiberado.primera ? `${fechaBo(q.conLiberado.primera)}${q.conLiberado.vencidas ? ', vencida' : ''}` : '—', q.conLiberado.proxima ? fechaBo(q.conLiberado.proxima) : '—'])} /></Caja>
      <Caja id="pedidos" titulo="Pedido por pedido" nota="La fecha es la carga planificada o, si no hay, la entrega acordada. El reparto lo hace el módulo de existencias: cada kilo va a una sola venta."><Tabla titulo="Pedido por pedido" vacio="Sin ventas abiertas." cols={[{ t: 'Entrega' }, { t: 'Venta' }, { t: 'Cliente' }, { t: 'Producto' }, { t: 'Por entregar', der: true }, { t: 'En sacos', der: true }, { t: 'Falta envasar', der: true }, { t: 'Espera dictamen', der: true }, { t: 'Falta producir', der: true }, { t: 'Especificación' }]}
        filas={ve.pedidos.map((p) => [p.vencida ? <Marca key="f" tono="alerta">{fechaBo(p.fecha)}, vencida</Marca> : fechaBo(p.fecha), p.enlace ? <Link key="v" href={p.enlace}>{p.venta}</Link> : p.venta, p.cliente ?? 'Sin dato', `${p.producto}${p.presentacion ? `, ${p.presentacion.toLowerCase()}` : ''}`, kg(p.demanda), `${kg(p.reserva + p.asignado)}${p.reserva ? `, ${kg(p.reserva)} con reserva` : ''}`, kg(p.envasar), kg(p.espera), kg(p.producir), p.porValidar.length ? <Marca key="e" tono="atencion">Falta {p.porValidar.join(' y ')}</Marca> : 'Definida'])} /></Caja>
    </>
  );
}
function Calidad({ v, kg, enlace }: Propio & { enlace: string }) {
  const c = v.calidad, usados = PRECEDENCIA.filter((p) => p !== 'liberado' && c.matriz.some((m) => m.porEstado[p]));
  return (
    <>
      <Caja id="estados" titulo="Estados, sin repetir kilos" ver={<Link className="pg-detalle" href={enlace}>Abrir Calidad</Link>} nota="Un kilo con dos motivos aparece una vez, en el más grave. El orden es una propuesta que confirma Calidad."><Tabla titulo="Estados, sin repetir kilos" cols={[{ t: 'Grupo' }, { t: 'Liberado', der: true }, ...usados.map((p) => ({ t: PORCION[p], der: true })), { t: 'Pendiente o restringido', der: true }]} filas={c.matriz.map((m) => [m.nombre, kg(m.porEstado.liberado ?? 0), ...usados.map((p) => kg(m.porEstado[p] ?? 0)), <strong key="r">{kg(m.restringido)}</strong>])} /></Caja>
      <Caja id="lotes" titulo="Lotes que hay que separar"><Tabla titulo="Lotes que hay que separar" vacio="Ningún lote pendiente ni restringido en los registros." cols={[{ t: 'Lote' }, { t: 'Producto' }, { t: 'Dónde' }, { t: 'Kilos', der: true }, { t: 'Estado' }, { t: 'Alcance' }, { t: 'Análisis' }]} filas={c.lotes.map((l) => [<Link key="l" href={`/lotes/${l.id}`}>{l.codigo}</Link>, l.producto, l.donde, kg(l.kg), <Marca key="e" tono={['En análisis', 'Sin análisis'].includes(l.estado) ? 'atencion' : 'alerta'}>{l.estado}{l.motivos.length ? `, y ${l.motivos.join(', ').toLowerCase()}` : ''}</Marca>, l.amparo, l.analisis])} /></Caja>
      <Caja id="bloqueos" titulo="Qué impide el ERP y qué solo avisa" nota="Que el sistema permita algo no es una autorización de Calidad. Desde aquí no se activa nada."><Tabla titulo="Qué impide el ERP y qué solo avisa" cols={[{ t: 'Situación' }, { t: 'Hoy' }, { t: 'Qué pasa' }]} filas={c.bloqueos.map((b) => [b.que, <Marca key="b" tono={b.tono}>{b.hoy}</Marca>, b.nota])} /></Caja>
      <Caja id="adiciones" titulo="Producto anotado después de liberar" nota="Se muestra el registro original y su anulación. Lo anulado no cuenta como producto de hoy.">{c.adiciones === null ? <p className="pg-vacio">No se pudieron leer: sin dato, no es ninguno.</p> : <Tabla titulo="Producto anotado después de liberar" vacio="Ninguno, entre los lotes con saldo." cols={[{ t: 'Lote' }, { t: 'Se anotó' }, { t: 'Kilos', der: true }, { t: 'Se anuló' }, { t: 'Vigente', der: true }, { t: 'Qué hacer' }]} filas={c.adiciones.map((a) => [<Link key="l" href={`/lotes/${a.id}`}>{a.lote}</Link>, fechaHoraBo(a.en), kg(a.kg), a.anulada ? fechaHoraBo(a.anulada.en) : 'No', kg(a.vigente), a.que])} />}</Caja>
    </>
  );
}
function Corte({ v, kg, conteo, trazabilidad }: Propio & { conteo: string; trazabilidad: string }) {
  const x = v.pasos, c = v.cobertura, deVacio = v.posiciones.filter((p) => p.kg > 0 && p.evidencia === 'declarado').length, tono = { listo: 'bien', pendiente: 'alerta', 'sin-comprobar': 'atencion', 'no-aplica': 'bien' } as const;
  return (
    <>
      <p className="aviso-alerta">Vista de Gerencia: no abre conteos ni habilita ajustes. Quien cuenta trabaja con una hoja sin saldos y no debe ver esta pantalla.</p>
      <div className="rg-dos">
        <Caja id="pendientes" titulo="Turnos y cierres" nota="Un cierre del día aprueba todos sus turnos: cuenta como un solo documento.">{!x ? <p className="pg-vacio">No se pudieron leer: sin dato, no es ninguno.</p> : <dl><Linea t="Turnos abiertos" tono={x.abiertos ? 'atencion' : undefined}>{x.abiertos}</Linea><Linea t="Turnos cerrados sin aprobar">{x.turnos}{x.conCierre ? `, ${x.conCierre} con su cierre del día` : ''}</Linea><Linea t="Cierres del día sin aprobar">{x.cierres}</Linea><Linea t="Documentos por aprobar" tono={x.acciones ? 'atencion' : undefined}>{x.acciones}</Linea><Linea t="Cierres vencidos, 30 días" tono={x.vencidos ? 'alerta' : undefined}>{x.vencidos}</Linea><Linea t="Conteo general">{v.abierto ? `Abierto, corte del ${fechaHoraBo(v.abierto)}` : 'Sin abrir'}</Linea></dl>}</Caja>
        <Caja id="medicion" titulo="Cuánto se comprobó"><dl><Linea t="Ubicaciones con saldo">{c.universo}</Linea><Linea t="Con medición vigente" tono={c.pendientes ? 'atencion' : undefined}>{c.verificadas} de {c.universo}, {pct(c.pctUbicaciones)}</Linea><Linea t="Kilos cubiertos">{kg(c.cubierto)} de {kg(c.kg)}, {pct(c.pctKg)}</Linea><Linea t="Se declararon vacías y después recibieron producto">{deVacio}</Linea><Linea t="Sin saldo, por comprobar">{c.vacias}</Linea></dl></Caja>
      </div>
      <Caja id="checklist" titulo={v.previsto ? `Preparación del corte del ${fechaHoraBo(v.previsto)}` : 'Preparación del conteo general'} ver={<Link className="pg-detalle" href={conteo}>Abrir Conteo</Link>} nota="Lo que el ERP no puede ver queda «Pendiente de confirmar». Que no haya un aviso no prueba que esté hecho."><Tabla titulo="Preparación del corte" cols={[{ t: 'A quién le toca' }, { t: 'Comprobación' }, { t: 'Hoy' }, { t: 'Estado' }]} filas={v.checklist.map((q) => [q.quien, q.enlace ? <Link key="q" href={q.enlace}>{q.que}</Link> : q.que, q.hoy, <Marca key="e" tono={tono[q.estado]}>{PASO[q.estado]}</Marca>])} /></Caja>
      <Caja id="mediciones" titulo="Control de cada ubicación"><Tabla titulo="Control de cada ubicación" cols={[{ t: 'Ubicación' }, { t: 'En libros', der: true }, { t: 'Último control' }, { t: 'Diferencia', der: true }, { t: 'Qué hacer' }]} filas={v.posiciones.map((p) => [p.codigo, kg(p.kg), p.verificada ? <Marca key="m" tono="bien">{p.prueba}</Marca> : p.prueba, diferencia(p.diferencia, kg), p.accion])} /></Caja>
      <Caja id="confianza" titulo="Análisis y trazabilidad" ver={<Link className="pg-detalle" href={trazabilidad}>Abrir Trazabilidad</Link>}><Tabla titulo="Análisis y trazabilidad" cols={[{ t: 'Qué se comprobó' }, { t: 'Lotes', der: true }, { t: 'Qué quiere decir' }]} filas={v.respaldo.map((r) => [r.que, r.conformes === null || !r.de ? 'Sin base' : `${r.conformes} de ${r.de}`, r.nota])} /></Caja>
    </>
  );
}

export interface Enlaces { silos: string; calidad: string; compromisos: string; conteo: string; trazabilidad: string; pendientes: string }
export default function ResumenInv({ v: ahora, asuntos: deAhora, inicial, enlaces, planta, children }: { v: VistaInv; asuntos: AsuntoInv[]; inicial: DetalleInv; enlaces: Enlaces; planta: string; children: ReactNode }) {
  const [fijo, setFijo] = useState<{ v: VistaInv; asuntos: AsuntoInv[] } | null>(null), [t, setT] = useState(false), [d, setD] = useState<DetalleInv>(inicial), empresa = useEmpresa().nombre_corto, { refresh } = useRouter(), v = fijo?.v ?? ahora, asuntos = fijo?.asuntos ?? deAhora, kg = formato(t);
  // Con el corte congelado se sigue preguntando al servidor: si se abre un conteo, deja de mandar saldos y esta pantalla se retira con lo que tenía.
  useEffect(() => { if (!fijo) return; const i = setInterval(refresh, 5 * MIN); return () => clearInterval(i); }, [fijo, refresh]);
  const ir = (x: DetalleInv) => { setD(x); document.getElementById('ri-detalles')?.scrollIntoView({ block: 'start' }); }, p: Propio = { v, kg, t, ir }, nombre = DETALLES_INV.find((x) => x.id === d)!.texto;
  return (
    <div className="ri">
      <div className="ri-estado">
        <p><span className={`ri-modo${fijo ? ' fijo' : ''}`}>{fijo ? 'Corte congelado' : 'Ahora'}</span> <strong>Libros al {fechaHoraBo(v.corte)}</strong>, hora de Bolivia. {v.pendientes.length ? <span className="pg-rojo">Fuentes sin leer: {v.pendientes.join(', ')}.</span> : 'Todas las fuentes leídas.'}{v.desfase > 60 && <span className="pg-rojo"> Las fuentes se leyeron con {es(v.desfase / 60, 0)} min de diferencia.</span>}</p>
        <div className="ri-botones"><div className="ri-unidad" role="group" aria-label="Unidad"><button type="button" aria-pressed={!t} onClick={() => setT(false)}>kg</button><button type="button" aria-pressed={t} onClick={() => setT(true)}>t</button></div><button type="button" className="boton secundario" aria-pressed={!!fijo} onClick={() => setFijo(fijo ? null : { v: ahora, asuntos: deAhora })}>{fijo ? 'Volver a ahora' : 'Congelar esta consulta'}</button><button type="button" className="boton secundario" onClick={() => window.print()}>Imprimir</button></div>
      </div>
      {fijo ? <p className="pg-nota" role="status">Se conserva lo que se leyó a esa hora, solo en esta pantalla. No es el corte del inventario oficial ni abre un conteo.</p> : <Actualizacion leido={v.leido} corte={fechaHoraBo(v.leido).slice(11)} />}
      <p className="ri-impreso">{empresa}, planta {planta}. Inventarios y Calidad, {nombre}. {fijo ? 'Corte congelado de' : 'Consulta de'} los libros al {fechaHoraBo(v.corte)}, hora de Bolivia. Kilos en libros: no reemplazan un conteo. Uso de Gerencia.</p>
      <Tarjetas {...p} />
      <Riesgo {...p} />
      <div className="pc-accesos ri-detalles" id="ri-detalles" role="group" aria-label="Detalle del Resumen">{DETALLES_INV.map((x) => <button key={x.id} type="button" aria-pressed={d === x.id} onClick={() => setD(x.id)}>{x.texto}</button>)}</div>
      {d === 'resumen' ? <General {...p} asuntos={asuntos} bandeja={enlaces.pendientes} /> : d === 'composicion' ? <Composicion {...p} extra={fijo ? null : children} /> : d === 'silos' ? <Silos {...p} enlace={enlaces.silos} /> : d === 'disponibilidad' ? <Disponibilidad {...p} enlace={enlaces.compromisos} /> : d === 'calidad' ? <Calidad {...p} enlace={enlaces.calidad} /> : <Corte {...p} conteo={enlaces.conteo} trazabilidad={enlaces.trazabilidad} />}
      <p className="pg-nota ri-historia">No se puede consultar una fecha pasada: el ERP no guarda en qué ubicación ni en qué estado de Calidad estaba cada lote ese día.</p>
    </div>
  );
}
