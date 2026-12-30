'use client';
import { useState } from 'react';
import Link from 'next/link';
import FormularioAccion from './FormularioAccion';
import { Req } from './Obligatorio';
import UltimoBulto from './UltimoBulto';
import { nuevoUid } from '@/app/planta/Teclado';
import type { Resultado } from '@/app/(panel)/misiones/acciones';
import { libreEnUnidad, repartir, saldoEnUnidad as saldoUnidad } from '@/lib/repartoLotes';
import { leerKg } from '@/lib/pesos';
import type { LotePorCargar } from '@/lib/calidadSalidas';
import AvisoLotes from './AvisoLotes';

export interface LoteDisponible {
  id: string; producto_id: string; producto_nombre: string; codigo: string; fecha_produccion: string; vence: string | null;
  presentacion: string; estado: string; saldo_unidades: number | null; saldo_kg: number; nave: string | null;
  libre_kg?: number | null; propio_kg?: number | null;
}

const ESTADO: Record<string, string> = { liberado: 'Liberado', en_produccion: 'En producción', en_analisis: 'En análisis', retenido: 'Retenido' };
const fecha = (d: string | null) => (d ? `${d.slice(8, 10)}/${d.slice(5, 7)}/${d.slice(0, 4)}` : 'sin venc.');
const unidad = (p: string, n?: number | null) => (p === 'granel' ? 'kg' : p === 'big_bag_1200' ? (n === 1 ? 'big bag' : 'big bags') : n === 1 ? 'saco' : 'sacos');
const saldo = (l: LoteDisponible) => l.presentacion === 'granel'
  ? `${Number(l.saldo_kg).toLocaleString('es-BO')} kg`
  : `${(l.saldo_unidades ?? 0).toLocaleString('es-BO')} ${unidad(l.presentacion, l.saldo_unidades)}`;
/** Qué parte del lote no es para este camión, o cuánto tiene reservado. Un lote sin liberar ya lleva su etiqueta. */
const notaLibre = (l: LoteDisponible) => {
  if (l.libre_kg == null || l.estado !== 'liberado') return null;
  const ajeno = saldoUnidad(l) - libreEnUnidad(l);
  const partes = [
    (l.propio_kg ?? 0) > 0 ? 'Reservado para este pedido' : null,
    ajeno > 0 ? `${ajeno.toLocaleString('es-BO')} ${unidad(l.presentacion, ajeno)} sin usar: retenidos o de otra venta` : null,
  ].filter(Boolean);
  return partes.length ? partes.join(' · ') : null;
};
const toneladas = (kg: number) => `${(kg / 1000).toLocaleString('es-BO', { minimumFractionDigits: 1, maximumFractionDigits: 1 })} t`;
/** Cuántos lotes se ven antes de «Ver los restantes». */
const VISIBLES = 5;

interface GrupoProducto { id: string; nombre: string; lotes: LoteDisponible[]; kg: number }

/** Lotes agrupados por producto, en el orden en que llegan (FEFO, liberados primero). */
function agrupar(lotes: LoteDisponible[]): GrupoProducto[] {
  const grupos = new Map<string, GrupoProducto>();
  for (const l of lotes) {
    const g = grupos.get(l.producto_id) ?? { id: l.producto_id, nombre: l.producto_nombre || 'Sin producto', lotes: [], kg: 0 };
    g.lotes.push(l);
    g.kg += Number(l.saldo_kg) || 0;
    grupos.set(l.producto_id, g);
  }
  return [...grupos.values()].sort((a, b) => a.nombre.localeCompare(b.nombre, 'es'));
}

/** El lote que conviene cargar: el primero liberado y sin vencer (la lista ya viene en orden FEFO). */
const sugeridoDe = (lotes: LoteDisponible[], hoy: string) =>
  lotes.find((l) => l.estado === 'liberado' && !(l.vence && l.vence < hoy)) ?? lotes[0];

/**
 * B3: cargar del inventario. Primero se elige el producto (marcado el del pedido). Por defecto se escribe
 * cuánto sube y se reparte solo entre los lotes liberados, primero el que vence antes; «Elegir el lote a mano»
 * carga un solo lote. El saldo baja solo.
 */
export default function CargarDesdeInventario({
  lotes, delPedido, hoy, bloqueo, calidad, excepcion, cargar, ultimos = null,
}: {
  lotes: LoteDisponible[];
  /** Producto de la misión y sus variantes; vacío si la misión no tiene producto. */
  delPedido: string[];
  hoy: string;
  /** Solo si no se pudo leer lo que objeta Calidad: con `calidad`, decide su `impide` (que ya cuenta la excepción). */
  bloqueo: boolean;
  /** Lo que Calidad objeta de cada lote (null si la base aún no lo entrega). */
  calidad?: LotePorCargar[] | null;
  /** Dónde se pide la excepción para este camión. */
  excepcion?: string;
  /** Peso del último bulto ya declarado de cada lote; null si la base todavía no lo lleva. */
  ultimos?: Record<string, number> | null;
  cargar: (previo: Resultado | null, f: FormData) => Promise<Resultado>;
}) {
  const grupos = agrupar(lotes);
  const sinPedido = delPedido.length === 0;
  const principales = sinPedido ? grupos : grupos.filter((g) => delPedido.includes(g.id));
  const otros = sinPedido ? [] : grupos.filter((g) => !delPedido.includes(g.id));
  // Producto marcado de entrada: el del pedido cuyo lote sugerido vence antes (la lista ya viene ordenada).
  const inicial = principales.length > 0
    ? (lotes.find((l) => principales.some((g) => g.id === l.producto_id) && l.estado === 'liberado' && !(l.vence && l.vence < hoy))?.producto_id
      ?? principales[0]!.id)
    : '';
  const [productoElegido, setProductoId] = useState(inicial);
  const [verOtros, setVerOtros] = useState(false);
  // Si el producto se quedó sin saldo (otro camión cargó lo último), volver al inicial.
  const productoId = grupos.some((g) => g.id === productoElegido) ? productoElegido : inicial;
  const grupo = grupos.find((g) => g.id === productoId);
  const sugerido = grupo ? sugeridoDe(grupo.lotes, hoy) : undefined;
  const [loteElegido, setId] = useState(sugerido?.id ?? '');
  const id = grupo?.lotes.some((x) => x.id === loteElegido) ? loteElegido : (sugerido?.id ?? '');
  const [verTodos, setVerTodos] = useState(false);
  const [modo, setModo] = useState<'auto' | 'manual'>('auto');
  const [cantidadTxt, setCantidadTxt] = useState('');
  // La misma carga enviada dos veces (doble toque, señal mala) lleva el mismo identificador y sube una sola vez.
  const [uid, setUid] = useState(nuevoUid);
  const enviar = async (previo: Resultado | null, f: FormData) => {
    const r = await cargar(previo, f);
    if (r.ok) setUid(nuevoUid());
    return r;
  };
  // Tras cargar, el inventario cambia (bajan saldos): se limpia la cantidad escrita.
  const firma = lotes.map((x) => `${x.id}:${x.saldo_kg}`).join('|');
  const [firmaPrevia, setFirmaPrevia] = useState(firma);
  if (firma !== firmaPrevia) { setFirmaPrevia(firma); setCantidadTxt(''); }

  if (lotes.length === 0) {
    return (
      <p className="nota-estimado">
        No hay lotes con saldo en el inventario. <Link href="/lotes/nuevo">Registre el lote</Link> o anótelo a mano más abajo.
      </p>
    );
  }

  const elegirProducto = (g: GrupoProducto) => {
    setProductoId(g.id);
    setId(sugeridoDe(g.lotes, hoy)?.id ?? '');
    setVerTodos(false);
  };
  const cantidadNum = leerKg(cantidadTxt);
  const reparto = grupo ? repartir(grupo.lotes, cantidadNum ?? 0, hoy) : null;
  const tomaDe = new Map((reparto?.lineas ?? []).map((x) => [x.id, x.cantidad]));
  const unidadAuto = reparto?.presentacion ? unidad(reparto.presentacion, 2) : 'sacos';
  const auto = modo === 'auto';
  const l = grupo?.lotes.find((x) => x.id === id);
  const vencido = Boolean(l?.vence && l.vence < hoy);
  const problema = l && (l.estado !== 'liberado' || vencido);
  const objecion = calidad?.find((x) => x.lote_id === l?.id);
  const fueraPedido = Boolean(grupo && !sinPedido && !delPedido.includes(grupo.id));
  const listaLotes = grupo ? (verTodos ? grupo.lotes : grupo.lotes.slice(0, VISIBLES)) : [];
  // Si el lote elegido (o uno del reparto) quedó fuera de los visibles, mostrarlo igual.
  for (const x of grupo?.lotes ?? []) {
    if (!listaLotes.includes(x) && ((!auto && x.id === l?.id) || (auto && tomaDe.has(x.id)))) listaLotes.push(x);
  }
  // Lotes que salen enteros con esta carga: solo en ellos puede ir el último bulto.
  const completos = (grupo?.lotes ?? []).filter((x) => x.presentacion !== 'granel' && saldoUnidad(x) > 0
    && (auto ? tomaDe.get(x.id) === saldoUnidad(x) : x.id === id && cantidadNum === saldoUnidad(x)));
  const restantes = grupo ? grupo.lotes.length - listaLotes.length : 0;

  const mosaico = (g: GrupoProducto) => (
    <label key={g.id} className={g.id === productoId ? 'elegido' : undefined}>
      <input type="radio" name="producto_inventario" value={g.id} checked={g.id === productoId} onChange={() => elegirProducto(g)} />
      <strong>{g.nombre}</strong>
      <span>{g.lotes.length === 1 ? '1 lote' : `${g.lotes.length} lotes`} · {toneladas(g.kg)}</span>
      {g.id === inicial && principales.length > 1 && <em>Vence antes</em>}
    </label>
  );

  return (
    <FormularioAccion accion={enviar} boton="Cargar al camión" clase="form-carga-inventario">
      <input type="hidden" name="uid" value={uid} />
      <fieldset className="carga-inv-paso">
        <legend>
          <span>A · Producto <Req /></span>
          {!sinPedido && principales.length > 0 && (
            <small>Del pedido{principales.length > 1 ? ' (todas sus clases)' : ''}</small>
          )}
        </legend>
        {principales.length > 0 ? (
          <div className="carga-inv-productos">{principales.map(mosaico)}</div>
        ) : (
          <p className="nota-estimado">No hay lotes con saldo del producto del pedido. <Link href="/lotes/nuevo">Registre el lote</Link> o elija otro producto.</p>
        )}
        {otros.length > 0 && (
          verOtros || fueraPedido || principales.length === 0 ? (
            <>
              <p className="carga-inv-subtitulo">Otro producto (fuera del pedido)</p>
              <div className="carga-inv-productos">{otros.map(mosaico)}</div>
            </>
          ) : (
            <button type="button" className="boton-enlace" onClick={() => setVerOtros(true)}>
              + Otro producto (fuera del pedido): {otros.map((g) => g.nombre).join(', ')}
            </button>
          )
        )}
        {fueraPedido && (
          <p className="aviso-fuera" role="alert">{grupo!.nombre} no es el producto del pedido. Revise antes de cargar.</p>
        )}
      </fieldset>
      {grupo && auto && (
        <>
          <input type="hidden" name="modo" value="auto" />
          <label className="carga-inv-cantidad"><span className="etiqueta-campo">B · Cantidad que sube ({unidadAuto}) <Req /></span>
            <input name="cantidad" inputMode="decimal" required autoComplete="off" value={cantidadTxt}
              onChange={(e) => setCantidadTxt(e.target.value)} placeholder={reparto?.presentacion === 'granel' ? 'Ej. 12.500' : 'Ej. 580'} />
            <span className="ayuda-campo">
              Se descuenta solo de los lotes liberados, primero lo reservado para este pedido y luego el que vence antes. Libre para este camión: {(reparto?.disponible ?? 0).toLocaleString('es-BO')} {unidadAuto}.
            </span>
          </label>
          {reparto && reparto.falta > 0 && (
            <p className="aviso-fuera" role="alert">
              Faltan {reparto.falta.toLocaleString('es-BO')} {unidadAuto}: solo hay {reparto.disponible.toLocaleString('es-BO')} libres de {grupo.nombre} para este camión. Baje la cantidad o elija el lote a mano.
            </p>
          )}
          {reparto && reparto.disponible === 0 && (
            <p className="aviso-fuera" role="alert">No queda {grupo.nombre} libre para este camión: lo demás está sin liberar, vencido o reservado para otra venta. Revise Existencias o elija el lote a mano.</p>
          )}
        </>
      )}

      {grupo && (
        <fieldset className="carga-inv-paso">
          <legend>
            <span>{auto ? `C · Se descuenta de estos lotes` : <>B · Lote de {grupo.nombre} <Req /></>}</span>
            <button type="button" className="boton-enlace" onClick={() => setModo(auto ? 'manual' : 'auto')}>
              {auto ? 'Elegir el lote a mano' : 'Repartir solo entre los lotes'}
            </button>
          </legend>
          <div className={`carga-inv-lotes${auto ? ' reparto' : ''}`}>
            {listaLotes.map((x) => {
              const venc = Boolean(x.vence && x.vence < hoy);
              const toma = tomaDe.get(x.id);
              const dato = (
                <>
                  <span className="carga-inv-lote-dato">
                    <strong>{x.codigo}{!auto && x.id === sugerido?.id && <span className="etiqueta carga-inv-sugerido">Sugerido</span>}</strong>
                    <small>Producción {fecha(x.fecha_produccion)} · vence {fecha(x.vence)}{x.nave ? ` · ${x.nave}` : ''}</small>
                    {notaLibre(x) && <small>{notaLibre(x)}</small>}
                  </span>
                  <span className={`etiqueta carga-inv-estado${x.estado === 'liberado' && !venc ? ' ok' : ''}`}>
                    {venc ? 'Vencido' : (ESTADO[x.estado] ?? x.estado)}
                  </span>
                  <span className="carga-inv-saldo">
                    {auto && toma != null
                      ? <>−{toma.toLocaleString('es-BO')}<small>queda {Math.max(0, saldoUnidad(x) - toma).toLocaleString('es-BO')}</small></>
                      : saldo(x)}
                  </span>
                </>
              );
              return auto ? (
                <div key={x.id} className={toma != null ? 'elegido' : undefined}>{dato}</div>
              ) : (
                <label key={x.id} className={x.id === id ? 'elegido' : undefined}>
                  <input type="radio" name="lote_producido_id" value={x.id} required checked={x.id === id} onChange={() => setId(x.id)} />
                  {dato}
                </label>
              );
            })}
          </div>
          {restantes > 0 && (
            <button type="button" className="boton-enlace" onClick={() => setVerTodos(true)}>
              Ver {restantes === 1 ? 'el lote restante' : `los ${restantes} lotes restantes`} de {grupo.nombre}
            </button>
          )}
          {!auto && objecion ? (
            <AvisoLotes titulo={objecion.impide ? 'No se puede cargar' : objecion.excepcion?.estado === 'otorgada' ? 'Se carga con excepción de Gerencia' : 'Sin liberar por Calidad: consulte antes de cargar'}
              objeciones={[objecion]} excepcion={excepcion} />
          ) : !auto && problema && (
            <p className={bloqueo ? 'mensaje-error' : 'aviso-fuera'} role="alert">
              El lote {l.codigo} está {[l.estado !== 'liberado' ? (ESTADO[l.estado] ?? l.estado).toLowerCase() : null, vencido ? 'vencido' : null].filter(Boolean).join(' y ')}.
              {bloqueo ? ' «Calidad obligatoria» está encendida: no se puede cargar.' : ' Se puede cargar, pero quedará una alerta en la misión.'}
            </p>
          )}
        </fieldset>
      )}

      {grupo && !auto && (
        <label className="carga-inv-cantidad"><span className="etiqueta-campo">C · Cantidad que sube ({l ? unidad(l.presentacion, 2) : 'sacos'}) <Req /></span>
          <input type="hidden" name="modo" value="manual" />
          <input name="cantidad" inputMode="decimal" required autoComplete="off" value={cantidadTxt} onChange={(e) => setCantidadTxt(e.target.value)} placeholder={l?.presentacion === 'granel' ? 'Ej. 12.500' : 'Ej. 580'} />
          {l && <span className="ayuda-campo">Saldo del lote {l.codigo}: {saldo(l)}.{l.nave ? ` Está en ${l.nave}.` : ''}</span>}
        </label>
      )}
      {ultimos && completos.map((x) => <UltimoBulto key={x.id} presentacion={x.presentacion} lote={x.codigo} sufijo={`_${x.id}`} declarado={ultimos[x.id] ?? null} />)}
    </FormularioAccion>
  );
}
