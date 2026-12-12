'use client';
import Link from 'next/link';
import { startTransition, useActionState, useMemo, useRef, useState, type FormEvent } from 'react';
import { useErrorCampo, validarObligatorios, type ResultadoFormulario as Resultado } from './errorCampo';
import { cuentaBoleta, kgTexto, leerTaraSaco, type PesadaTexto } from '@/lib/acopio';

export interface ProductorOpcion { id: string; codigo: string; nombre: string; documento: string | null; zona: string | null; municipio: string | null }

const Req = () => <><span className="obligatorio" aria-hidden="true">*</span><span className="solo-lector"> (obligatorio)</span></>;
const VACIA: PesadaTexto = { bruto: '', sacos: '' };
const sinTildes = (t: string) => t.normalize('NFD').replace(/[̀-ͯ]/g, '').toLowerCase();

/**
 * Fase 1 · A · Boleta de acopio en la tableta de recepción (mismo diseño que la recepción de soya en sacos):
 * productor, fecha, producto, una fila por pesada de la báscula de plataforma (peso con sacos y cuántos sacos) y el
 * peso de un saco vacío. El neto se ve antes de guardar (con el mismo redondeo); la base redondea los pesos, vuelve a
 * calcularlo y asigna el número. El peso de un saco vacío es el de la configuración: solo el administrador o gerencia
 * (cambiaTara) pueden escribir otro para esta boleta.
 */
export default function FormularioBoletaAcopio({ accion, uid, hoy, productores, productos, productoId, taraSaco, cambiaTara, siguiente }: {
  accion: (previo: Resultado | null, datos: FormData) => Promise<Resultado>;
  uid: string; hoy: string; productores: ProductorOpcion[]; productos: { id: string; nombre: string }[];
  productoId: string; taraSaco: number; cambiaTara: boolean; siguiente: string;
}) {
  const [estado, enviar, pendiente] = useActionState(accion, null);
  const formulario = useRef<HTMLFormElement>(null);
  useErrorCampo(formulario, estado);
  const [buscar, setBuscar] = useState('');
  const [productor, setProductor] = useState('');
  const [producto, setProducto] = useState(productoId);
  const [filas, setFilas] = useState<PesadaTexto[]>([VACIA]);
  const [taraTxt, setTaraTxt] = useState(String(taraSaco).replace('.', ','));

  const p = productores.find((x) => x.id === productor);
  const lista = useMemo(() => {
    const q = sinTildes(buscar.trim());
    const r = q ? productores.filter((x) => sinTildes(`${x.codigo} ${x.nombre} ${x.documento ?? ''} ${x.zona ?? ''}`).includes(q)) : productores;
    // El elegido siempre queda en la lista, aunque el filtro ya no lo encuentre.
    const corta = r.slice(0, 300);
    return p && !corta.includes(p) ? [p, ...corta] : corta;
  }, [buscar, productores, p]);
  const tara = cambiaTara ? leerTaraSaco(taraTxt) : taraSaco;
  const distinta = cambiaTara && tara != null && !Number.isNaN(tara) && Math.round(tara * 1000) !== Math.round(taraSaco * 1000);
  const taraConfig = `${taraSaco.toLocaleString('es-BO', { maximumFractionDigits: 3 })} kg`;
  const c = cuentaBoleta(filas, tara != null && !Number.isNaN(tara) ? tara : null);
  const escrito = filas.some((x) => x.bruto.trim() || x.sacos.trim());
  const faltan = [!productor && 'productor', !producto && 'producto', c.error && 'pesadas sin error'].filter(Boolean) as string[];
  const cambiar = (k: number, campo: keyof PesadaTexto, v: string) => setFilas(filas.map((y, j) => (j === k ? { ...y, [campo]: v } : y)));

  function alEnviar(e: FormEvent<HTMLFormElement>) {
    e.preventDefault();
    if (!validarObligatorios(e.currentTarget)) return;
    const datos = new FormData(e.currentTarget);
    startTransition(() => enviar(datos));
  }

  return (
    <form ref={formulario} onSubmit={alEnviar} noValidate className="rp-form">
      <input type="hidden" name="uid" value={uid} />
      <input type="hidden" name="pesadas" value={JSON.stringify(filas)} />
      <div className="rp-columna">
        {estado && !estado.ok && <div role="alert" className="mensaje-error">{estado.mensaje}</div>}

        <fieldset className="rp-tarjeta rp-seccion">
          <legend className="rp-seccion-titulo"><strong>1 · Productor y entrega</strong></legend>
          <div className="rp-fila">
            <label className="rp-campo rp-crece"><span>Buscar productor</span>
              <input type="search" value={buscar} onChange={(e) => setBuscar(e.target.value)} placeholder="Nombre, código, CI o comunidad" autoComplete="off" /></label>
          </div>
          <div className="rp-fila">
            <label className="rp-campo rp-crece"><span>Productor <Req /></span>
              <select name="proveedor_id" required value={productor} onChange={(e) => setProductor(e.target.value)} className={productor ? '' : 'rp-vacio'}>
                <option value="">{lista.length ? `Elija el productor (${lista.length}${lista.length === 300 ? ' o más' : ''})` : 'Ninguno coincide con la búsqueda'}</option>
                {lista.map((x) => <option key={x.id} value={x.id}>{x.nombre} · {x.codigo}{x.zona ? ` · ${x.zona}` : ''}</option>)}
              </select>
              {p ? <small className="rp-ayuda verde">{[p.documento && `CI o NIT ${p.documento}`, p.zona, p.municipio].filter(Boolean).join(' · ') || p.codigo}</small>
                : <small className="rp-ayuda">¿No está? Cárguelo en <Link href="/acopio/productores">Acopio → Productores</Link>.</small>}
            </label>
          </div>
          <div className="rp-fila">
            <label className="rp-campo rp-corto"><span>Fecha <Req /></span>
              <input type="date" name="fecha" required defaultValue={hoy} max={hoy} /></label>
            <label className="rp-campo rp-crece"><span>Producto <Req /></span>
              <select name="producto_id" required value={producto} onChange={(e) => setProducto(e.target.value)}>
                {productos.map((x) => <option key={x.id} value={x.id}>{x.nombre}</option>)}
              </select></label>
            <label className="rp-campo rp-corto"><span>Placa</span>
              <input name="placa" maxLength={15} autoComplete="off" placeholder="Opcional" className="rp-mayusculas" /></label>
          </div>
        </fieldset>

        <fieldset className="rp-tarjeta rp-seccion">
          <legend className="rp-seccion-titulo"><strong>2 · Pesadas en la báscula de plataforma</strong>
            <small>Una fila por pesada: el peso con los sacos llenos y cuántos sacos se pesaron.</small></legend>
          <div className="md-fila ac-pesada md-encabezado" aria-hidden="true"><span>Peso kg</span><span>Sacos</span><span /></div>
          {filas.map((x, k) => (
            <div key={k} className="md-fila ac-pesada">
              <input inputMode="decimal" aria-label={`Pesada ${k + 1}: peso en kg`} placeholder="Ej. 520,5" value={x.bruto} onChange={(e) => cambiar(k, 'bruto', e.target.value)} />
              <input inputMode="numeric" aria-label={`Pesada ${k + 1}: sacos`} placeholder="Ej. 10" value={x.sacos} onChange={(e) => cambiar(k, 'sacos', e.target.value)} />
              <button type="button" className="boton-texto" aria-label={`Quitar la pesada ${k + 1}`} disabled={filas.length === 1}
                onClick={() => setFilas(filas.filter((_, j) => j !== k))}>Quitar</button>
            </div>
          ))}
          <button type="button" className="boton-texto verde md-agregar" disabled={filas.length >= 200} onClick={() => setFilas([...filas, VACIA])}>+ Agregar pesada</button>
          <div className="rp-fila">
            {cambiaTara ? (
              <label className="rp-campo rp-corto"><span>Peso de un saco vacío (kg) <Req /></span>
                <input name="tara_saco_kg" required inputMode="decimal" value={taraTxt} onChange={(e) => setTaraTxt(e.target.value)} />
                <small className={`rp-ayuda ${distinta ? 'rojo' : ''}`}>{distinta
                  ? `Distinto de la configuración (${taraConfig}): la boleta lo mostrará.`
                  : 'Se descuenta por cada saco. Valor de Configuración; cámbielo solo si estos sacos son distintos.'}</small></label>
            ) : (
              <div className="rp-campo rp-corto"><span>Peso de un saco vacío</span>
                <strong>{taraConfig}</strong>
                <small className="rp-ayuda">Se descuenta por cada saco (Acopio → Configuración). Si estos sacos son distintos, avise a gerencia.</small></div>
            )}
            <label className="rp-campo rp-crece"><span>Observaciones</span>
              <input name="observaciones" maxLength={300} placeholder="Opcional" /></label>
          </div>
          <p className={`rp-ayuda ${c.error && escrito ? 'rojo' : ''}`} role="status">
            {c.error && escrito ? c.error : `Bruto ${kgTexto(c.bruto)} − tara ${kgTexto(c.tara)} (${c.sacos.toLocaleString('es-BO')} sacos) = neto ${kgTexto(c.neto)}`}</p>
        </fieldset>
      </div>

      <aside className="rp-lateral">
        <div className="rp-resumen">
          <div className="rp-resumen-cabeza">
            <small>Boleta que se registrará</small>
            <strong>{siguiente}</strong>
            <span>{p ? p.nombre : 'Elija el productor'}{p?.zona ? ` · ${p.zona}` : ''}</span>
          </div>
          <dl className="rp-resumen-datos">
            <div><dt>Pesadas</dt><dd>{c.pesadas.length} · {c.sacos.toLocaleString('es-BO')} sacos</dd></div>
            <div><dt>Peso bruto</dt><dd>{kgTexto(c.bruto)}</dd></div>
            <div><dt>Tara de sacos</dt><dd>{kgTexto(c.tara)}</dd></div>
            <div><dt>Peso neto</dt><dd className={c.error ? 'falta' : ''}>{c.error ? 'Faltan las pesadas' : kgTexto(c.neto)}</dd></div>
          </dl>
          {faltan.length > 0 && (
            <div className="rp-faltan" role="status">
              <strong>Para guardar falta:</strong>
              <small>{faltan.join(', ').replace(/^./, (x) => x.toUpperCase())}.</small>
            </div>
          )}
          <div className="rp-resumen-botones">
            <button className="boton" disabled={pendiente || faltan.length > 0}>{pendiente ? 'Guardando…' : 'Registrar boleta'}</button>
            <Link href="/acopio" className="boton-cancelar">Cancelar</Link>
            <small className="rp-ayuda rp-centro">El número lo da el sistema al guardar (puede ser otro si se registró otra boleta antes).</small>
          </div>
        </div>
      </aside>
    </form>
  );
}
