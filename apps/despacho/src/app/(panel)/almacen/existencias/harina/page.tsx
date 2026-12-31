import Link from 'next/link';
import AvisoLectura from '@/componentes/AvisoLectura';
import { avisoConteoAbierto, avisoSinAcceso, EnlacePantalla } from '@/componentes/AccesoPantalla';
import { crearClienteServidor } from '@/lib/supabase/server';
import { falloAlmacen } from '@/lib/almacenesServidor';
import { hoyBolivia } from '@/lib/reportes';
import { fechaBo, fechaHoraBo } from '@/lib/fechas';
import { kg } from '@/lib/almacenes';
import { renglones, situacionTexto, type Panorama, type Renglon } from '@/lib/almacenesV22';
import { rangoKg, type ConciliacionHisExt } from '@/lib/conciliacionHis';
import MarcoV22, { Titulo } from '../../v22/Marco';

export const dynamic = 'force-dynamic';
interface Silo { silo_id: string; silo: string; producto: string | null; teorico_kg: number; conteo: { fecha: string; teorico_kg: number; fisico_kg: number; diferencia_kg: number; estado: string; motivo: string | null } | null }
const signo = (n: number) => `${n > 0 ? '+' : n < 0 ? '−' : ''}${kg(Math.abs(n))}`, suma = (a: Renglon[]) => a.reduce((t, x) => t + x.kg, 0);
const Linea = ({ x }: { x: Renglon }) => <div className="line"><div>{x.codigo} · {x.lugar}<small>{[x.detalle, x.metodo, situacionTexto(x)].join(' · ')}</small></div><strong>{kg(x.kg)}</strong></div>;

/** Almacenes › Conciliación de harina: libros, conteo de silos y lo que falta explicar. Solo lectura: no propone ni registra ajustes. */
export default async function PaginaConciliarHarina() {
  const aviso = (await avisoSinAcceso('/almacen/existencias/harina')) ?? (await avisoConteoAbierto('Conciliación de harina'));
  if (aviso) return aviso;
  const s = await crearClienteServidor(), hoy = hoyBolivia(), [pan, sil, his] = await Promise.all([s.rpc('alm_panorama'), s.rpc('silos_conciliacion', { p_desde: `${hoy.slice(0, 8)}01`, p_hasta: hoy }), s.rpc('his_ext_conciliacion')]);
  const p = pan.data as Panorama | null, { dentro, afuera } = p ? renglones(p) : { dentro: [], afuera: [] }, harina = (t: string | null) => /harina/i.test(t ?? ''), filas = dentro.filter((x) => harina(x.producto)), grupos = [...new Set(filas.map((x) => x.producto))];
  const silos = (sil.error ? [] : (sil.data ?? []) as Silo[]).filter((x) => harina(x.producto) && x.conteo && Math.abs(Number(x.conteo.diferencia_kg)) > 0.05), h = his.error ? null : his.data as ConciliacionHisExt | null, fuera = afuera.filter((x) => harina(x.producto));
  return (<><AvisoLectura /><MarcoV22><Titulo texto="Conciliación de harina"><Link className="bt" href="/almacen/existencias">← Volver</Link></Titulo>
    <p><span className="note">Solo lectura</span> &nbsp; Yacuiba · Diferencias por explicar. Ninguna se ajusta ni se compensa desde aquí.</p>
    {pan.error ? <div className="fallo" role="alert">{falloAlmacen('pudieron leer las existencias', pan.error)}</div> : grupos.length === 0 ? <article className="review"><h2>Sin harina en existencias</h2></article> : grupos.map((g) => { const a = filas.filter((x) => x.producto === g), granel = a.filter((x) => x.presentacion === 'granel'), env = a.filter((x) => x.presentacion !== 'granel'), dudosos = env.filter((x) => x.situacion === 'por_contar'); return (
      <article className="review" key={g}><h2>{g} · {fechaHoraBo(p!.corte)}</h2>
        <div className="stock head">Producto<span>Granel</span><span>Envasado</span><span>Saldo ERP</span></div>
        <div className="stock"><div><b>{g}</b><small>Existencias en libros</small></div><span><em className="mini">Granel</em>{kg(suma(granel))}</span><span><em className="mini">Envasado</em>{kg(suma(env))}</span><span><em className="mini">Saldo ERP</em><strong>{kg(suma(a))}</strong></span></div>
        {silos.filter((x) => x.producto === g).map((x) => <div className="hint warn" key={x.silo_id}><b>{x.silo} · Recontar el silo</b><br />El {fechaHoraBo(x.conteo!.fecha)} se anotaron {kg(Number(x.conteo!.fisico_kg))} frente a {kg(Number(x.conteo!.teorico_kg))} en libros. Diferencia de {signo(Number(x.conteo!.diferencia_kg))}. El conteo del silo no confirma el peso de cada lote.</div>)}
        <details><summary>Granel · Composición y respaldo</summary>{granel.map((x) => <Linea key={x.clave} x={x} />)}{!granel.length && <p>Sin granel en libros.</p>}<p>Contrastar el ticket de balanza, la hora efectiva y los movimientos registrados después del corte. Solicitar reconteo independiente.</p></details>
        <details><summary>Envasado · {env.length} {env.length === 1 ? 'ubicación' : 'ubicaciones'}{dudosos.length ? ` y ${kg(suma(dudosos))} por verificar` : ''}</summary>{env.map((x) => <Linea key={x.clave} x={x} />)}{!env.length && <p>Sin envasado en libros.</p>}<p>Contar los sacos completos y pesar cada parcial. Revisar el reparto entre lotes antes de atribuir unidades disponibles.</p></details>
        {fuera.some((x) => x.producto === g) && <details><summary>Fuera del saldo de almacén</summary>{fuera.filter((x) => x.producto === g).map((x) => <div className="line" key={x.clave}><div>{x.codigo}<small>{x.texto}</small></div><strong>{kg(x.kg)}</strong></div>)}</details>}
        <div className="row endL"><Link className="bt" href={`/lotes/movimientos?producto=${a[0]!.grupo}&de=existencias`}>Kardex</Link></div></article>); })}
    {h && Number(h.total_kg) > 0.05 && <article className="review"><h2>Producción · {kg(Number(h.total_kg))} por declarar</h2>{h.turnos.map((t) => <div className="line" key={t.turno_id}><div>{fechaBo(`${t.fecha.slice(0, 10)}T12:00:00Z`)} · {t.turno ?? 'Turno'}<small>{t.responsable ?? 'Sin responsable'}</small></div><strong>{kg(Number(t.pendiente_kg))}</strong></div>)}<p>Saldo de {h.his.silo ?? 'HIS-EXT'} si todo se declara: {rangoKg(h.proyeccion.his_min, h.proyeccion.his_max)}. El envasado cambia la presentación: no se suma como producción adicional.</p></article>}
    <div className="row"><EnlacePantalla href="/produccion/silos/conciliacion" className="bt" soloEnlace>Conciliación por silo</EnlacePantalla></div>
  </MarcoV22></>);
}
