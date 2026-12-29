'use client';
import { useMemo, useState } from 'react';
import Link from 'next/link';
import { PRESENTACIONES, type Presentacion } from '@/lib/lotes';
import FormularioAccion from './FormularioAccion';
import { Req } from './Obligatorio';
import type { Resultado } from '@/app/(panel)/misiones/acciones';

export interface ProductoLote {
  id: string;
  nombre: string;
  vida_util_dias: number | null;
  presentacion: Presentacion;
  /** Número que el sistema pondría hoy (ej. HI-261201-01: año, mes y día). */
  codigoHoy: string;
  control_rojo_fenol: boolean;
  control_fisico: boolean;
}
export interface LoteReciente {
  id: string; producto_id: string; codigo: string; fecha_produccion: string; presentacion: string;
  unidades_producidas: number | null; kg_producidos: number; nave: string | null; estado: string;
}

const OTRA = '__otra';
const fechaCorta = (d: string) => `${d.slice(8)}/${d.slice(5, 7)}/${d.slice(0, 4)}`;
const sumarDias = (d: string, n: number) => {
  const f = new Date(`${d}T12:00:00Z`);
  f.setUTCDate(f.getUTCDate() + n);
  return f.toISOString().slice(0, 10);
};
const kgTexto = (kg: number) => `${kg.toLocaleString('es-BO', { maximumFractionDigits: 1 })} kg`;
const tTexto = (kg: number) => `${(kg / 1000).toLocaleString('es-BO', { minimumFractionDigits: 1, maximumFractionDigits: 1 })} t`;
/** «580» o «1.250,5» → número; null si vacío o no válido. */
function leerCantidad(t: string): number | null {
  const v = t.trim();
  if (!v) return null;
  const n = Number(/^\d{1,3}(\.\d{3})+$/.test(v) ? v.replace(/\./g, '') : v.replace(',', '.'));
  return Number.isFinite(n) && n > 0 ? n : null;
}
const ICONO: Record<Presentacion, string> = { saco_50: '▮', saco_40: '▯', big_bag_1200: '■', granel: '≋' };

/**
 * Formulario «Nuevo lote» (rediseño aprobado en Subframe, lienzo «Rediseño Lotes»):
 * tipo de registro, qué se produjo, cuánto y dónde, y un resumen en vivo con el siguiente paso.
 */
export default function FormularioLote({
  productos, recientes, naves, hoy, productoInicial, inicial, registrar,
}: {
  productos: ProductoLote[];
  recientes: LoteReciente[];
  naves: string[];
  hoy: string;
  productoInicial?: string;
  inicial: boolean;
  registrar: (previo: Resultado | null, f: FormData) => Promise<Resultado>;
}) {
  const [productoId, setProductoId] = useState(productoInicial ?? (productos.length === 1 ? productos[0]!.id : ''));
  const producto = productos.find((p) => p.id === productoId);
  const [esInicial, setEsInicial] = useState(inicial);
  const [pres, setPres] = useState<Presentacion>(producto?.presentacion ?? 'saco_50');
  const [fecha, setFecha] = useState(hoy);
  const [cantidad, setCantidad] = useState('');
  const [nave, setNave] = useState(naves[0] ?? '');
  const [naveOtra, setNaveOtra] = useState('');
  const [codigoManual, setCodigoManual] = useState<string | null>(null);

  const elegirProducto = (id: string) => {
    setProductoId(id);
    const p = productos.find((x) => x.id === id);
    if (p) setPres(p.presentacion);
  };

  const p = PRESENTACIONES.find((x) => x.id === pres)!;
  const granel = pres === 'granel';
  const n = leerCantidad(cantidad);
  const kg = n == null ? null : granel ? n : n * (p.kg ?? 0);
  const enteroMal = n != null && !granel && !Number.isInteger(n);
  // El número exacto lo pone el servidor al guardar; para otra fecha se muestra el prefijo y la fecha.
  const codigoAuto = producto
    ? fecha === hoy ? producto.codigoHoy : `${producto.codigoHoy.split('-')[0]}-${fecha.slice(8)}${fecha.slice(5, 7)}-…`
    : '—';
  const codigo = codigoManual?.trim() ? codigoManual.trim().toUpperCase() : codigoAuto;
  const naveFinal = nave === OTRA ? naveOtra.trim() : nave;
  const vence = producto?.vida_util_dias ? sumarDias(fecha, producto.vida_util_dias) : null;
  const ultimos = useMemo(() => recientes.filter((r) => r.producto_id === productoId).slice(0, 5), [recientes, productoId]);
  const siguiente = esInicial
    ? 'Entra en análisis. Siguiente: lo libera una persona autorizada para Calidad que no sea quien lo registra.'
    : producto?.control_rojo_fenol
      ? 'Siguiente: prueba de rojo fenol cada 2 h y informe del laboratorio para liberar.'
      : producto?.control_fisico
        ? 'Siguiente: control físico y informe del laboratorio para liberar.'
        : 'Siguiente: informe del laboratorio para liberar.';

  return (
    <FormularioAccion accion={registrar} boton="Guardar lote" clase="form-lote-v2">
      <div className="lote-v2-principal">
        <div className="tipo-lote" role="radiogroup" aria-label="Tipo de registro">
          <label className={!esInicial ? 'elegido' : undefined}>
            <input type="radio" name="inicial" value="" checked={!esInicial} onChange={() => setEsInicial(false)} />
            <strong>Producción de hoy</strong>
            <span>Lote recién producido. Queda «En producción» hasta que calidad lo libere.</span>
          </label>
          <label className={esInicial ? 'elegido' : undefined}>
            <input type="radio" name="inicial" value="on" checked={esInicial} onChange={() => setEsInicial(true)} />
            <strong>Inventario inicial</strong>
            <span>Ya estaba en bodega el día de arranque. Entra con su saldo de hoy, en análisis, hasta que Calidad lo respalde.</span>
          </label>
        </div>

        <fieldset className="tarjeta-lote">
          <legend><span className="numero-seccion">1</span> Qué se produjo</legend>
          <div className="rejilla rejilla-2">
            <label><span className="etiqueta-campo">Producto <Req /></span>
              <select name="producto_id" required value={productoId} onChange={(e) => elegirProducto(e.target.value)}>
                <option value="" disabled>Seleccione…</option>
                {productos.map((x) => <option key={x.id} value={x.id}>{x.nombre}</option>)}
              </select>
              <span className="ayuda-campo">
                {!producto ? 'Elija el producto.'
                  : producto.vida_util_dias ? `Vence a los ${producto.vida_util_dias} días · prefijo ${producto.codigoHoy.split('-')[0]}`
                  : <>Sin vida útil: fíjela en <Link href="/catalogos?pestana=productos">Catálogos → Productos</Link>.</>}
              </span>
            </label>
            <label><span className="etiqueta-campo">{esInicial ? 'Fecha de producción del lote' : 'Fecha de producción'} <Req /></span>
              <input name="fecha_produccion" type="date" required max={hoy} value={fecha} onChange={(e) => setFecha(e.target.value || hoy)} />
              <span className="ayuda-campo">{fecha === hoy ? 'Hoy' : fechaCorta(fecha)}</span>
            </label>
          </div>
          <div className="campo-grupo" role="radiogroup" aria-label="Presentación">
            <span className="etiqueta-campo">Presentación <Req /></span>
            <div className="mosaicos-presentacion">
              {PRESENTACIONES.map((x) => (
                <label key={x.id} className={pres === x.id ? 'elegido' : undefined}>
                  <input type="radio" name="presentacion" value={x.id} checked={pres === x.id} onChange={() => setPres(x.id)} required />
                  <span className="icono-presentacion" aria-hidden="true">{ICONO[x.id]}</span>
                  <span>{x.nombre}</span>
                </label>
              ))}
            </div>
          </div>
        </fieldset>

        <fieldset className="tarjeta-lote">
          <legend><span className="numero-seccion">2</span> Cuánto y dónde</legend>
          <label><span className="etiqueta-campo">Cantidad {esInicial ? 'en bodega hoy' : 'producida'} <Req /></span>
            <span className="cantidad-grande">
              <input name="cantidad" inputMode="decimal" required autoComplete="off" placeholder={granel ? '32.000' : '580'}
                value={cantidad} onChange={(e) => setCantidad(e.target.value)} aria-invalid={enteroMal || undefined} />
              <span className="sufijo-cantidad">{p.unidad}</span>
            </span>
            <span className={`ayuda-campo ${enteroMal ? 'texto-rojo' : 'equivalencia'}`}>
              {enteroMal ? 'Los sacos o big bags van en números enteros.'
                : kg != null ? `= ${kgTexto(kg)} (${tTexto(kg)})`
                : granel ? 'En granel escriba los kg.' : `${p.nombre}: se calcula el peso solo.`}
            </span>
          </label>
          <div className="campo-grupo" role="radiogroup" aria-label="Dónde se guarda">
            <span className="etiqueta-campo">Dónde se guarda</span>
            <div className="pastillas">
              {naves.map((x) => (
                <label key={x} className="pastilla">
                  <input type="radio" name="nave" value={x} checked={nave === x} onChange={() => setNave(x)} /><span>{x}</span>
                </label>
              ))}
              <label className="pastilla">
                <input type="radio" name="nave" value={OTRA} checked={nave === OTRA} onChange={() => setNave(OTRA)} /><span>Otra…</span>
              </label>
            </div>
            {nave === OTRA && (
              <input name="nave_otra" maxLength={40} placeholder="Ej. Patio techado" value={naveOtra} onChange={(e) => setNaveOtra(e.target.value)} autoFocus aria-label="Otra nave o ubicación" />
            )}
          </div>
          <div className="campo-grupo">
            <span className="etiqueta-campo">N.º de lote {codigoManual === null && <span className="etiqueta-estado ok">Automático</span>}</span>
            {codigoManual === null ? (
              <span className="codigo-automatico">
                <strong>{codigoAuto}</strong>
                <button type="button" className="boton-enlace" onClick={() => setCodigoManual('')}>Escribir otro</button>
              </span>
            ) : (
              <span className="codigo-automatico">
                <input name="codigo" maxLength={40} autoComplete="off" placeholder={codigoAuto} value={codigoManual}
                  onChange={(e) => setCodigoManual(e.target.value)} style={{ textTransform: 'uppercase' }} autoFocus aria-label="N.º de lote" />
                <button type="button" className="boton-enlace" onClick={() => setCodigoManual(null)}>Usar automático</button>
              </span>
            )}
          </div>
          <label><span className="etiqueta-campo">Observaciones <span className="opcional">(opcional)</span></span>
            <textarea name="observaciones" maxLength={500} rows={2} placeholder="Turno, máquina, novedades…" />
          </label>
        </fieldset>

        {ultimos.length > 0 && (
          <section className="tarjeta-lote ultimos-lotes" aria-label="Últimos lotes">
            <h2>Últimos lotes de {producto?.nombre}</h2>
            <ul>
              {ultimos.map((r) => (
                <li key={r.id}>
                  <Link href={`/lotes/${r.id}`}><strong>{r.codigo}</strong></Link>
                  <span>{fechaCorta(r.fecha_produccion)}</span>
                  <span>{r.unidades_producidas != null ? `${r.unidades_producidas.toLocaleString('es-BO')} u.` : kgTexto(Number(r.kg_producidos))}</span>
                  <span>{r.nave ?? '—'}</span>
                </li>
              ))}
            </ul>
          </section>
        )}
      </div>

      <aside className="resumen-lote" aria-label="Resumen del lote">
        <div className="resumen-lote-cabeza">
          <span>Así quedará</span>
          <strong>{codigo}</strong>
          <small>{n != null && !enteroMal ? `${n.toLocaleString('es-BO')} ${granel ? 'kg' : p.unidad}` : 'Sin cantidad'}{producto ? ` de ${producto.nombre}` : ''}</small>
        </div>
        <dl>
          <div><dt>Peso</dt><dd>{kg != null && !enteroMal ? `${kgTexto(kg)} (${tTexto(kg)})` : '—'}</dd></div>
          <div><dt>Producido</dt><dd>{fechaCorta(fecha)}</dd></div>
          <div><dt>Vence</dt><dd>{vence ? fechaCorta(vence) : 'Sin vida útil'}</dd></div>
          <div><dt>Nave</dt><dd>{naveFinal || '—'}</dd></div>
          <div><dt>Queda como</dt><dd><span className={`etiqueta-estado alerta`}>{esInicial ? 'En análisis' : 'En producción'}</span></dd></div>
        </dl>
        <p className="siguiente-lote">{siguiente}</p>
        <Link href="/lotes" className="boton-cancelar">Cancelar</Link>
      </aside>
    </FormularioAccion>
  );
}
