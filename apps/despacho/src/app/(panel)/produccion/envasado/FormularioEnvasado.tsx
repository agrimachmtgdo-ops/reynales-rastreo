'use client';
import { useActionState, useEffect, useState } from 'react';
import { envasarDesdeSilo } from './acciones';
import CamposFirma from '@/app/planta/CamposFirma';
import { nuevoUid } from '@/app/planta/Teclado';
import { PRESENTACIONES } from '@/lib/turnos';
import { codigoPt, leerCantidad } from '@/lib/envasadoSilo';
import type { ResultadoFormulario as Resultado } from '@/componentes/errorCampo';

/** Lote con harina en el silo, sin su saldo: el conteo es a ciegas y el saldo no llega al navegador. */
export interface LoteAbierto { codigo: string; fecha_produccion: string }
export interface SiloHarina { id: string; codigo: string; nombre: string | null; linea_id: string; linea: string; lotes: LoteAbierto[] }
export interface ProductoHarina { id: string; nombre: string; linea_id: string }

const n0 = (n: number) => Math.round(n).toLocaleString('es-BO');
const fechaCorta = (d: string) => d.split('-').reverse().slice(0, 2).join('/');
const PRES = PRESENTACIONES.filter((p) => p.id !== 'granel');

/** «yyyy-mm-ddThh:mm» de ahora en La Paz (UTC−4) para el campo de fecha y hora. */
function ahoraLaPaz(): string {
  return new Date(Date.now() - 4 * 3_600_000).toISOString().slice(0, 16);
}

/**
 * Obs. 44, 48, 49 y 57 · Envasado desde silo (diseño Subframe «Envasar desde silo»): silo, presentación y cantidad,
 * destino con nave; a la derecha el resumen y la firma. No recibe saldos: el conteo es a ciegas.
 * En el celular, una columna y el botón principal fijo abajo.
 */
export default function FormularioEnvasado({ silos, lecturaFallida = false, productos, jefes, naves, siloInicial, codigoPtActivo, codigosPt }: {
  silos: SiloHarina[]; lecturaFallida?: boolean; productos: ProductoHarina[]; jefes: { id: string; nombre: string }[]; naves: string[];
  siloInicial?: string; codigoPtActivo: boolean; codigosPt: string[];
}) {
  const [estado, accion, pendiente] = useActionState<Resultado | null, FormData>(envasarDesdeSilo, null);
  const [uid, setUid] = useState(nuevoUid);
  const conLotes = silos.filter((s) => s.lotes.length);
  const [siloId, setSiloId] = useState(siloInicial ?? (conLotes.length === 1 ? conLotes[0]!.id : ''));
  const silo = silos.find((s) => s.id === siloId);
  const deLinea = productos.filter((p) => p.linea_id === silo?.linea_id);
  const [productoId, setProductoId] = useState('');
  const producto = deLinea.find((p) => p.id === productoId) ?? (deLinea.length === 1 ? deLinea[0] : undefined);
  const [pres, setPres] = useState<string>('saco_50');
  const [unidades, setUnidades] = useState('');
  const [balanza, setBalanza] = useState('');
  const [fecha, setFecha] = useState(ahoraLaPaz);
  const [vacio, setVacio] = useState(false);
  // Conteo a ciegas: el número se confirma (y queda fijo); si se vuelve a contar, también es sin ver el saldo.
  const [confirmado, setConfirmado] = useState(false);
  const [primerConteo, setPrimerConteo] = useState<string | null>(null);
  const [recuentos, setRecuentos] = useState(0);
  const p = PRES.find((x) => x.id === pres)!;
  const n = Math.floor(leerCantidad(unidades));
  const kgBalanza = pres === 'big_bag_1200' ? leerCantidad(balanza) : 0;
  const kg = kgBalanza || n * (p.kg ?? 0);
  const contado = confirmado && kg > 0;
  const origen = silo?.lotes[0];
  const codigoNuevo = codigoPtActivo && origen ? codigoPt(origen.codigo, codigosPt) : null;
  const unidadTxt = p.unidad === 'big bags' ? (n === 1 ? 'big bag' : 'big bags') : n === 1 ? 'saco' : 'sacos';
  const listo = Boolean(silo && producto && contado);
  const textoBoton = pendiente ? 'Registrando…' : kg > 0 && !confirmado ? 'Confirme el conteo primero' : kg > 0 ? `Registrar envasado · ${n0(kg)} kg` : 'Registrar envasado';

  // Registrado: nuevo identificador y cantidad en blanco para el siguiente envasado.
  useEffect(() => {
    if (estado?.ok) {
      setUid(nuevoUid()); setUnidades(''); setBalanza(''); setFecha(ahoraLaPaz()); setVacio(false);
      setConfirmado(false); setPrimerConteo(null); setRecuentos(0);
    }
  }, [estado]);

  return (
    <form action={accion} className="ev-form">
      <input type="hidden" name="uid" value={uid} />
      <input type="hidden" name="silo_id" value={siloId} />
      <input type="hidden" name="producto_id" value={producto?.id ?? ''} />
      <input type="hidden" name="presentacion" value={pres} />
      <input type="hidden" name="conteo_confirmado" value={confirmado ? '1' : ''} />
      <input type="hidden" name="primer_conteo" value={primerConteo ?? ''} />
      <input type="hidden" name="recuentos" value={recuentos} />

      <div className="ev-columna">
        <section className="ev-tarjeta" aria-labelledby="ev-t1">
          <h2 id="ev-t1" className="ev-titulo"><span className="ev-num">1</span>¿De qué silo sale?</h2>
          {lecturaFallida && (
            <div role="alert" className="mensaje-error">No se pudo leer qué lotes hay en los silos. No significa que estén vacíos: vuelva a cargar la página antes de envasar.</div>
          )}
          <div className="ev-silos">
            {silos.map((s) => {
              const primero = s.lotes[0];
              return (
                <button key={s.id} type="button" className={`ev-silo${siloId === s.id ? ' activo' : ''}`} aria-pressed={siloId === s.id}
                  disabled={!s.lotes.length} onClick={() => { setSiloId(s.id); setProductoId(''); }}>
                  <span className="ev-silo-cod">{s.codigo}</span>
                  <strong>{lecturaFallida ? 'Sin información' : s.lotes.length ? 'Con saldo registrado' : 'Sin saldo registrado'}</strong>
                  <span className="ev-silo-lote">{primero ? `${primero.codigo} · ${fechaCorta(primero.fecha_produccion)}${s.lotes.length > 1 ? ` +${s.lotes.length - 1}` : ''}` : lecturaFallida ? 'No se pudo leer' : 'Sin lote con saldo'}</span>
                </button>
              );
            })}
            {silos.length === 0 && <p className="ev-ayuda">No hay silos de producto de una línea con producción estimada (Catálogos › Planta › Silos).</p>}
          </div>
          {!lecturaFallida && silos.some((s) => !s.lotes.length) && (
            <p className="ev-ayuda">«Sin saldo registrado» no quiere decir vacío. Si ese silo tiene harina, avise a Producción: falta cargar un turno o conciliar.</p>
          )}
          {silo && silo.lotes.length > 1 && (
            <p className="ev-ayuda">Sale primero el lote más antiguo: {silo.lotes.map((l) => `${l.codigo} (${fechaCorta(l.fecha_produccion)})`).join(' · ')}</p>
          )}
          {deLinea.length > 1 && (
            <div className="ev-grupo">
              <span className="ev-etiqueta">Producto</span>
              <div className="ev-alternar" role="group" aria-label="Producto">
                {deLinea.map((x) => (
                  <button key={x.id} type="button" className={producto?.id === x.id ? 'activo' : undefined} aria-pressed={producto?.id === x.id}
                    onClick={() => setProductoId(x.id)}>{x.nombre}</button>
                ))}
              </div>
            </div>
          )}
        </section>

        <section className="ev-tarjeta" aria-labelledby="ev-t2">
          <h2 id="ev-t2" className="ev-titulo"><span className="ev-num">2</span>Presentación y cantidad</h2>
          <div className="ev-alternar" role="group" aria-label="Presentación">
            {PRES.map((x) => (
              <button key={x.id} type="button" className={pres === x.id ? 'activo' : undefined} aria-pressed={pres === x.id}
                disabled={confirmado} onClick={() => setPres(x.id)}>{x.texto}</button>
            ))}
          </div>
          <div className="ev-campos3">
            <label>{p.unidad === 'big bags' ? 'Big bags' : 'Sacos'}
              <input name="unidades" inputMode="numeric" required value={unidades} onChange={(e) => setUnidades(e.target.value)} placeholder="Lo contado"
                readOnly={confirmado} />
              {silo && !contado && <span className="ev-ayuda">Cuente, escriba lo contado y confirme. No use un número calculado ni el de otro envasado.</span>}
            </label>
            {pres === 'big_bag_1200' ? (
              <label>Peso real de balanza (kg)
                <input name="kg_balanza" inputMode="decimal" value={balanza} onChange={(e) => setBalanza(e.target.value)} placeholder="Opcional · ej. 2.410" readOnly={confirmado} />
              </label>
            ) : (
              <label>Peso por saco<input value={`${p.kg} kg`} readOnly tabIndex={-1} className="ev-solo-lectura" /></label>
            )}
            <label>¿Cuándo se envasó?
              <input type="datetime-local" name="envasado_en" required value={fecha} onChange={(e) => setFecha(e.target.value)} />
              <span className="ev-ayuda">La hora real, no la de este registro.</span>
            </label>
          </div>
          {silo && (
            <div className="ev-conteo">
              {!confirmado ? (
                <button type="button" className="boton secundario" disabled={!(kg > 0)}
                  onClick={() => { setConfirmado(true); if (primerConteo == null) setPrimerConteo(unidades.trim()); }}>
                  Confirmar conteo{n > 0 ? ` · ${n.toLocaleString('es-BO')} ${unidadTxt}` : ''}
                </button>
              ) : (
                <p className="ev-ayuda">Conteo confirmado: {n.toLocaleString('es-BO')} {unidadTxt}.{' '}
                  <button type="button" className="enlace-archivo" onClick={() => { setConfirmado(false); setUnidades(''); setBalanza(''); setRecuentos((x) => x + 1); }}>
                    Volver a contar</button>
                  {' '}(queda anotado el primer conteo)</p>
              )}
            </div>
          )}
          {silo && (
            <label className="ev-vacio">
              <input type="checkbox" name="silo_vacio" value="1" checked={vacio} onChange={(e) => setVacio(e.target.checked)} />
              <span><strong>¿El silo quedó vacío?</strong> Márquelo solo si no queda harina en {silo.codigo}: el lote del silo se cierra con lo contado y sale el kg/h real de las extrusoras.</span>
            </label>
          )}
        </section>

        <section className="ev-tarjeta" aria-labelledby="ev-t3">
          <h2 id="ev-t3" className="ev-titulo"><span className="ev-num">3</span>Destino</h2>
          <div className="ev-campos3">
            <label>Nave o ubicación
              <input name="nave" maxLength={40} list="ev-naves" placeholder="Ej. Nave 2" autoComplete="off" />
              <datalist id="ev-naves">{naves.map((x) => <option key={x} value={x} />)}</datalist>
              <span className="ev-ayuda">Opcional: dónde quedan los sacos.</span>
            </label>
            <label>Destino<input name="destino" maxLength={120} placeholder="Ej. Pedido de Molinorte" /></label>
            <label>Nota<input name="nota" maxLength={500} placeholder="Opcional" /></label>
          </div>
          {origen && (
            <p className="ev-linea-lote">
              <span>Lote de sacos que se creará:</span>{' '}
              <strong className="ev-codigo">{codigoNuevo ?? 'código del día'}</strong>
              {' · '}sale del lote de silo <span className="ev-codigo">{origen.codigo}</span>
              {' · '}fecha de producción {fechaCorta(origen.fecha_produccion)}
            </p>
          )}
        </section>
      </div>

      <aside className="ev-lateral">
        <section className="ev-tarjeta ev-resumen" aria-labelledby="ev-res">
          <h2 id="ev-res" className="ev-sobretitulo">Resumen</h2>
          <div className="ev-sale">
            <span>Sale del silo</span>
            <strong>{n0(kg)} kg</strong>
            <span className="ev-ayuda">{n > 0 ? `${n.toLocaleString('es-BO')} ${unidadTxt}${kgBalanza ? ' · peso de balanza' : ` × ${n0(p.kg ?? 0)} kg`}` : 'Escriba la cantidad'}</span>
          </div>
          {silo && contado && <p className="ev-ayuda">Al registrar se compara con el sistema. Si no coincide, gerencia recibe un aviso.</p>}
        </section>

        <section className="ev-tarjeta ev-firmar" aria-labelledby="ev-firma">
          <h2 id="ev-firma" className="ev-sobretitulo">Firmar</h2>
          <CamposFirma jefes={jefes} />
          {estado && <div role="status" className={estado.ok ? 'mensaje-ok' : 'mensaje-error'}>{estado.mensaje}</div>}
          <div className="ev-accion">
            <button type="submit" className="boton ev-boton" disabled={pendiente || !listo}>{textoBoton}</button>
          </div>
        </section>
      </aside>
    </form>
  );
}
