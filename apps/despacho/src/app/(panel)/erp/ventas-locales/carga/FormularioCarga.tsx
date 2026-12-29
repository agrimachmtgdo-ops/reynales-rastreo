'use client';
import { useId, useState } from 'react';
import IconoTrazo from '@/componentes/IconoTrazo';
import { fechaCorta } from '@/lib/tesoreria';
import { leerMonto } from '@/lib/erp';
import {
  cuantos, cupoLote, enKilos, existenciaDeLinea, lotesDeLinea, lotesEnteros, motivoCupo, revisarCarga, sugerirFefo, type FilaCarga, type LineaCarga, type LoteCarga,
} from '@/lib/cargaLocal';
import { estibajeNuevo, gruposDeCarga, revisarEstibaje, type Estibaje, type OpcionesEstiba } from '@/lib/estibaLocal';
import { PRESENTACIONES } from '@/lib/ventaLocal';
import EstibajeCarga from '@/componentes/EstibajeCarga';
import UltimoBulto from '@/componentes/UltimoBulto';
import BotonEnviar from '../../Envio';
import { cargarNota } from '../acciones';
import { ICONOS_VL } from '../iconos';

type Fila = FilaCarga & { clave: number };
const conClave = (f: FilaCarga[]): Fila[] => (f.length ? f : [{ lote: '', cantidad: '' }]).map((x, clave) => ({ ...x, clave }));

/**
 * Lotes y cantidades de una nota: una fila por lote, las que hagan falta. Solo se registra cuando cada producto suma lo de
 * la nota. El reparto sugerido (FEFO) no vale hasta que Almacén confirma que es lo que contó en el camión.
 * Después de los lotes va el estibaje: quién cargó. Se pide por producto y se guarda junto con la carga.
 */
export default function FormularioCarga({ id, codigo, volver, lineas, lotes, opciones, ultimos = null }: {
  id: string; codigo: string; volver: string; lineas: LineaCarga[]; lotes: LoteCarga[]; opciones: OpcionesEstiba;
  /** Peso del último bulto ya declarado de cada lote; null si la base todavía no lo lleva. */
  ultimos?: Record<string, number> | null;
}) {
  const base = useId();
  const [filas, setFilas] = useState<Record<string, Fila[]>>(() => Object.fromEntries(lineas.map((l) => [l.linea_id, conClave([])])));
  const [sugerida, setSugerida] = useState(false);
  const [confirmada, setConfirmada] = useState(false);
  const [estibaje, setEstibaje] = useState<Estibaje>(estibajeNuevo);
  // Cualquier cambio pide confirmar de nuevo.
  const poner = (linea: string, f: (v: Fila[]) => Fila[]) => { setFilas((v) => ({ ...v, [linea]: f(v[linea] ?? []) })); setConfirmada(false); };
  const cambiar = (linea: string, clave: number, c: Partial<FilaCarga>) => poner(linea, (v) => v.map((f) => (f.clave === clave ? { ...f, ...c } : f)));
  const agregar = (linea: string) => poner(linea, (v) => [...v, { clave: Math.max(-1, ...v.map((f) => f.clave)) + 1, lote: '', cantidad: '' }]);
  const quitar = (linea: string, clave: number) => poner(linea, (v) => v.filter((f) => f.clave !== clave));
  const sugerir = () => {
    const s = sugerirFefo(lineas, lotes);
    setFilas(Object.fromEntries(lineas.map((l) => [l.linea_id, conClave(s[l.linea_id] ?? [])])));
    setSugerida(true);
    setConfirmada(false);
  };
  const r = revisarCarga(lineas, filas, lotes);
  const grupos = gruposDeCarga(lineas);
  // Lotes que salen enteros con esta nota: solo en ellos puede ir el último bulto.
  const enteros = ultimos ? lotesEnteros(lineas, filas, lotes) : [];
  const re = revisarEstibaje(estibaje, grupos, opciones);
  const hayDisponible = lineas.some((l) => existenciaDeLinea(l, lineas, lotes).disponible > 0);

  return (
    // React vacía el formulario después de enviarlo; si la base rechaza la carga, lo contado debe seguir escrito.
    <form action={cargarNota} onReset={(e) => e.preventDefault()}>
      <input type="hidden" name="id" value={id} /><input type="hidden" name="codigo" value={codigo} />
      <input type="hidden" name="volver" value={volver} /><input type="hidden" name="sugerida" value={sugerida ? 'si' : 'no'} />
      <div className="vl-sugerir">
        <button type="button" className="boton secundario boton-chico" onClick={sugerir} disabled={!hayDisponible}>Sugerir distribución</button>
        <span className="ayuda">Primero el lote que vence antes. Reemplaza lo escrito.</span>
      </div>
      {lineas.map((l) => {
        const opciones = lotesDeLinea(l, lotes);
        const conCupo = opciones.filter((x) => cupoLote(x) > 0).length;
        const escritas = filas[l.linea_id] ?? [];
        const rl = r.lineas[l.linea_id]!;
        const { disponible, faltante } = existenciaDeLinea(l, lineas, lotes);
        const cifra = (texto: string, n: number, clase?: string) => (
          <div><dt>{texto}</dt><dd className={clase}>{cuantos(n, l.presentacion)}<small>{enKilos(n, l.presentacion)}</small></dd></div>
        );
        return (
          <div key={l.linea_id} className="vl-producto" role="group" aria-label={l.producto}>
            <input type="hidden" name="linea" value={l.linea_id} />
            <div className="vl-producto-cabeza">
              <div><strong>{l.producto}</strong><span className="erp-secundario">{PRESENTACIONES[l.presentacion] ?? l.presentacion}</span></div>
              <dl aria-live="polite">
                {cifra('Solicitado', Number(l.sacos))}
                {cifra('Seleccionado', rl.total)}
                {cifra(rl.falta < 0 ? 'Sobra' : 'Pendiente', Math.abs(rl.falta), rl.falta === 0 ? 'vl-completo' : 'vl-falta')}
              </dl>
            </div>
            {faltante > 0 ? (
              <p className="mensaje-aviso">Existencia disponible: {cuantos(disponible, l.presentacion)}. Faltan {cuantos(faltante, l.presentacion)} para completar la nota: no se puede registrar hasta que esa cantidad esté liberada y sin reservar.</p>
            ) : null}
            {escritas.map((f, k) => {
              const aviso = rl.avisos[k];
              const idAyuda = `${base}-${l.linea_id}-${f.clave}`;
              const tomados = new Set(escritas.filter((x) => x.clave !== f.clave).map((x) => x.lote));
              const lote = opciones.find((x) => x.id === f.lote);
              const escrito = leerMonto(f.cantidad);
              return (
                <div key={f.clave} className="vl-lote">
                  <div>
                    <select name={`lote_${l.linea_id}`} value={lote?.id ?? ''} onChange={(e) => cambiar(l.linea_id, f.clave, { lote: e.target.value })} aria-label={`Lote ${k + 1} de ${l.producto}`}>
                      <option value="">{opciones.length ? 'Elija el lote…' : 'No hay lotes con saldo'}</option>
                      {opciones.map((x) => (
                        <option key={x.id} value={x.id} disabled={x.id !== f.lote && (tomados.has(x.id) || cupoLote(x) === 0)}>
                          {x.codigo} · {x.impedimento ? x.impedimento.toLowerCase() : `${cuantos(cupoLote(x), x.presentacion)} disponibles`}{x.vence ? ` · vence ${fechaCorta(x.vence)}` : ''}
                        </option>
                      ))}
                    </select>
                    {aviso ? <small id={idAyuda} className="vl-falta" role="alert">{aviso}</small>
                      : lote ? <small id={idAyuda}>Disponible: {cuantos(cupoLote(lote), l.presentacion)}{l.presentacion === 'granel' ? '' : ` (${enKilos(cupoLote(lote), l.presentacion)})`}{motivoCupo(lote) ? ` · ${motivoCupo(lote)}` : ''}</small> : null}
                  </div>
                  <div className="vl-lote-cantidad">
                    <input name={`sacos_${l.linea_id}`} inputMode="numeric" autoComplete="off" className="vl-num" placeholder={l.presentacion === 'granel' ? 'Kilos' : 'Sacos'}
                      value={f.cantidad} onChange={(e) => cambiar(l.linea_id, f.clave, { cantidad: e.target.value })}
                      aria-label={`${l.presentacion === 'granel' ? 'Kilos pesados' : 'Sacos contados'} del lote ${k + 1} de ${l.producto}`} aria-invalid={aviso ? true : undefined} aria-describedby={aviso || lote ? idAyuda : undefined} />
                    <small>{escrito !== null && escrito > 0 ? enKilos(escrito, l.presentacion) : ''}</small>
                  </div>
                  <button type="button" className="vl-quitar" onClick={() => quitar(l.linea_id, f.clave)} hidden={escritas.length === 1} aria-label={`Quitar el lote ${k + 1} de ${l.producto}`} title="Quitar">
                    <IconoTrazo d={ICONOS_VL.basura} tamano={16} />
                  </button>
                </div>
              );
            })}
            <div className="vl-sugerir">
              <button type="button" className="boton secundario boton-chico" onClick={() => agregar(l.linea_id)} disabled={escritas.length >= conCupo}>Agregar lote</button>
              {escritas.length >= conCupo ? <span className="ayuda">No hay más lotes disponibles.</span> : null}
            </div>
          </div>
        );
      })}
      {enteros.map((x) => <UltimoBulto key={x.id} presentacion={x.presentacion} lote={x.codigo} sufijo={`_${x.id}`} declarado={ultimos?.[x.id] ?? null} />)}
      {sugerida ? (
        <label className="vl-confirma">
          <input type="checkbox" name="confirmada" value="si" checked={confirmada} disabled={!r.completa} onChange={(e) => setConfirmada(e.target.checked)} />
          <span>Conté la carga en el camión y coincide, lote por lote, con estas cantidades.</span>
        </label>
      ) : null}
      <EstibajeCarga valor={estibaje} poner={setEstibaje} revision={re} grupos={grupos} opciones={opciones} />
      <input type="hidden" name="estibaje" value={JSON.stringify(re.datos)} />
      <div className="vl-carga-pie">
        {!r.completa ? <span className="ayuda">Se registra cuando cada producto suma lo de la nota.</span>
          : sugerida && !confirmada ? <span className="ayuda">Falta confirmar lo contado.</span>
            : re.error ? <span className="ayuda">{re.error}</span> : null}
        <BotonEnviar texto="Registrar carga" disabled={!r.completa || (sugerida && !confirmada) || re.error !== null} />
      </div>
    </form>
  );
}
