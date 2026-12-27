import Link from 'next/link';
import type { ReactNode } from 'react';
import { ESTADO_CALIDAD, FILTROS_PT, SECTOR, textoEvidencia, totalKg, type FiltroPT, type Sector, type Ubicacion } from '@/lib/panel/almacen';
import type { Busqueda } from '@/lib/panel/inventarios';
import { cifra } from '@/lib/panel/modelo';
import { fechaBo } from '@/lib/fechas';
import { Ventana } from './Capacidad';

/** Inventarios y Calidad (01.03). Solo dibuja: las cuentas vienen de lib/panel. Ningún enlace registra, libera, cuenta ni ajusta. */
const Renglon = ({ t, children }: { t: string; children: ReactNode }) => <div className="rg-renglon"><dt>{t}</dt><dd>{children}</dd></div>;
/** Esquema de la planta por sectores. No es un plano a escala: el ERP no guarda coordenadas. */
export function Mapa({ us, sectores, verLotes }: { us: Ubicacion[]; sectores: Sector[]; verLotes: (u: Ubicacion) => string | null }) {
  const ss = sectores.map((s) => ({ s, xs: us.filter((u) => u.sector === s) })).filter((x) => x.xs.length);
  return (
    <section className="pg-seccion" aria-labelledby="pi-mapa">
      <header><h2 id="pi-mapa">Mapa de la planta</h2></header>
      <p className="pg-nota">Esquema por sectores, no un plano a escala. Toque una ubicación para ver sus lotes, su último control físico y su espacio.</p>
      <div className="pi-mapa">{ss.map(({ s, xs }) => (
        <div key={s} className={`pi-sector ${s}`}>
          <h3>{SECTOR[s]}<small>{cifra(totalKg(xs), 'kg')} en libros</small></h3>
          <ul>{xs.map((u) => { const espera = u.estados.filter((e) => e.estado !== 'liberado'), lotes = verLotes(u); return (
            <li key={u.id}>
              <Ventana titulo={u.nombre === u.codigo ? u.codigo : `${u.codigo}, ${u.nombre}`} clase={`pi-sitio${u.exceso > 0 ? ' lleno' : ''}`} etiqueta={`${u.codigo}: ${cifra(u.kg, 'kg')} en libros${u.pct === null ? '' : `, ${cifra(u.pct, '%')} de su capacidad`}${espera.length ? ', con producto sin liberar' : ''}`}
                abrir={<>{u.pct === null ? <span className="pi-bulto" aria-hidden="true" /> : <span className="rg-tanque" aria-hidden="true"><i className={u.exceso > 0 ? 'alerta' : u.pct >= 90 ? 'atencion' : ''} style={{ height: `${Math.min(100, u.pct)}%` }} /></span>}<strong>{u.codigo}</strong><span>{cifra(u.kg, 'kg')}</span><small>{u.exceso > 0 ? '▲ Sobre su capacidad' : espera.length ? '! Sin liberar' : !u.kg ? (u.cubierto ? 'Vacía, comprobada' : 'Sin saldo') : u.cubierto ? '✓ Medida' : 'Sin medición vigente'}</small></>}>
                <dl>
                  <Renglon t="En libros">{cifra(u.kg, 'kg')}</Renglon>
                  <Renglon t="Último control físico">{textoEvidencia(u)}</Renglon>
                  <Renglon t="Capacidad nominal">{u.capacidad === null ? 'Sin cargar' : cifra(u.capacidad, 'kg')}</Renglon>
                  {u.libre !== null && <Renglon t="Espacio en libros">{cifra(u.libre, 'kg')}</Renglon>}
                  {u.exceso > 0 && <Renglon t="Sobre su capacidad">{cifra(u.exceso, 'kg')}. No se descuenta de otro silo</Renglon>}
                  {u.estados.map((e) => <Renglon key={e.estado} t={ESTADO_CALIDAD[e.estado]}>{cifra(e.kg, 'kg')}</Renglon>)}
                </dl>
                {u.virtual && <p className="pg-nota">Ubicación virtual: junta lo que está en big bags por la planta. Cada bolsa se cuenta una sola vez, donde esté.</p>}
                {u.lotes.length > 0 && <ul className="pi-lotes" aria-label="Lotes">{u.lotes.slice(0, 12).map((l) => <li key={l.id}><Link href={`/lotes/${l.id}`}>{l.codigo}</Link><span>{l.producto}</span><span>{cifra(l.kg, 'kg')}</span></li>)}</ul>}
                {u.lotes.length > 12 && <p className="pg-nota">Y {u.lotes.length - 12} lotes más en la tabla.</p>}
                <div className="pg-accesos">{lotes && <Link className="boton secundario" href={lotes}>Ver sus lotes</Link>}{!['naves'].includes(u.sector) && <Link className="boton secundario" href="/produccion/silos">Abrir silos</Link>}</div>
              </Ventana>
            </li>
          ); })}</ul>
        </div>
      ))}</div>
    </section>
  );
}

export function FiltroTerminados({ actual, lugar, ir }: { actual: FiltroPT; lugar?: string; ir: (f: FiltroPT, lugar?: string) => string }) {
  return <nav className="pc-accesos" aria-label="Qué lotes mostrar">{FILTROS_PT.map((x) => <Link key={x.id} href={ir(x.id, lugar)} aria-current={actual === x.id ? 'page' : undefined}>{x.texto}</Link>)}{lugar && <Link href={ir(actual)} aria-label={`Quitar el filtro de ${lugar}`}>{lugar} <span aria-hidden="true">✕</span></Link>}</nav>;
}

export function Buscador({ b, fijos, ir }: { b: Busqueda | null; fijos: Record<string, string>; ir: (lote: string) => string }) {
  return (
    <section className="pg-seccion">
      <form className="pg-pregunta" action="/inicio" role="search">
        {Object.entries({ vista: 'inventario', acceso: 'trazabilidad', ...fijos }).map(([k, v]) => <input key={k} type="hidden" name={k} value={v} />)}
        <input name="lote" defaultValue={b?.texto ?? ''} maxLength={60} minLength={2} aria-label="Lote, proveedor o cliente" placeholder="Lote, proveedor o cliente" required /><button className="boton">Buscar</button>
      </form>
      {b?.error && <p className="aviso-alerta" role="alert">No se pudo leer la cadena. Vuelva a intentar.</p>}
      {b?.parcial && <p className="aviso-alerta" role="alert">No se pudo buscar por proveedor o cliente: aquí van solo los lotes por su código.</p>}
      {b && !b.cadena && !b.error && !b.opciones.length && !b.personas.length && <p className="pg-vacio" role="status">{b.texto.length < 2 ? 'Escriba por lo menos dos letras.' : `Nada coincide con «${b.texto}». Revise el código en la etiqueta.`}</p>}
      {b && !b.cadena && b.opciones.length > 0 && <div className="pg-bloque"><h3>Elija el lote</h3><ul className="pi-lotes">{b.opciones.map((o) => <li key={o.id}><Link href={ir(o.codigo)}>{o.codigo}</Link><span>{o.producto}</span></li>)}</ul>{b.opciones.length === 20 && <p className="pg-nota">Se muestran los 20 más nuevos: escriba más del código.</p>}</div>}
      {b?.personas.map((x) => <div key={`${x.que}${x.nombre}`} className="pg-bloque"><h3>{x.nombre}<small>{x.que === 'proveedor' ? ' · Lotes que trajo' : ' · Lotes que recibió'}</small></h3><ul className="pi-lotes">{x.lotes.slice(0, 20).map((l) => <li key={l.id}><Link href={ir(l.codigo)}>{l.codigo}</Link><span>{fechaBo(l.fecha)}</span></li>)}</ul>{x.lotes.length > 20 && <p className="pg-nota">Se muestran 20 de {x.lotes.length}, los más nuevos primero.</p>}</div>)}
    </section>
  );
}
