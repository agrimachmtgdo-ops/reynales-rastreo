'use client';
import { startTransition, useActionState, useEffect, useRef, useState, type DragEvent, type FormEvent, type ReactNode } from 'react';
import { useRouter } from 'next/navigation';
import Link from 'next/link';
import { nombrePais } from '@reynales/shared';
import { useErrorCampo, validarObligatorios } from './errorCampo';
import SelectorArchivo from './SelectorArchivo';
import {
  CLAVES_DESPACHO, estadoDocumentos, sugerirDesdeNombre, TIPO_DOCUMENTO, type ClaveDocumento, type DatosDocumento,
} from '@/lib/documentos';
import { subirDocumento, textoEstado, type EstadoSubida } from '@/lib/subir';

interface Resultado {
  ok: boolean;
  mensaje: string;
  campo?: string;
  errorCampo?: string;
  misionId?: string;
  codigo?: string;
  aviso?: 'factura_repetida';
}

interface Fila {
  id: string;
  clave: ClaveDocumento;
  numero: string;
  archivos: File[];
  estado: EstadoSubida | null;
}

/** Campos de la misión que se llenan con el número del documento (un solo ingreso). */
const CAMPO_DE: Partial<Record<ClaveDocumento, string>> = { factura: 'factura', dex: 'dex', guia: 'guia' };
const nuevaFila = (clave: ClaveDocumento = 'factura', numero = '', archivos: File[] = []): Fila =>
  ({ id: crypto.randomUUID(), clave, numero, archivos, estado: null });

/**
 * «Nueva misión» con documentos: primero se crea la misión y luego se suben los archivos a
 * su carpeta privada, cada uno con su avance. Si un archivo falla, la misión ya quedó creada:
 * se puede reintentar aquí mismo o subirlo después desde el detalle.
 */
export default function FormularioNuevaMision({
  accion,
  registrar,
  destinos,
  envio,
  resto,
}: {
  accion: (previo: Resultado | null, datos: FormData) => Promise<Resultado>;
  registrar: (misionId: string, datos: DatosDocumento) => Promise<{ ok: boolean; mensaje: string }>;
  destinos: { id: string; pais: string }[];
  /** Campos del envío (van antes de los documentos). */
  envio: ReactNode;
  /** Transbordo y primer camión (van después de los documentos). */
  resto: ReactNode;
}) {
  const router = useRouter();
  const formulario = useRef<HTMLFormElement>(null);
  const [estado, enviar, pendiente] = useActionState(accion, null);
  const [filas, setFilas] = useState<Fila[]>([nuevaFila()]);
  const [pais, setPais] = useState<string | null>(null);
  const [creada, setCreada] = useState<{ id: string; codigo: string } | null>(null);
  const [subiendo, setSubiendo] = useState(false);
  const [avisoDocs, setAvisoDocs] = useState<string | null>(null);
  const [arrastrando, setArrastrando] = useState(false);
  const [pedirFacturaIgual, setPedirFacturaIgual] = useState(false);
  const [resumen, setResumen] = useState<Resumen>(RESUMEN_VACIO);
  const [claveAlta] = useState(() => crypto.randomUUID());
  useErrorCampo(formulario, estado);

  /** Lee el formulario para el resumen lateral (después de que React vuelva a dibujar los campos dependientes). */
  function leerResumen() {
    requestAnimationFrame(() => {
      const f = formulario.current;
      if (!f) return;
      const texto = (n: string) => {
        const c = f.elements.namedItem(n) as HTMLSelectElement | HTMLInputElement | null;
        if (!c || !c.value) return '';
        return c instanceof HTMLSelectElement ? (c.selectedOptions[0]?.text ?? '') : c.value.trim();
      };
      const transbordo = (f.elements.namedItem('con_transbordo') as HTMLInputElement | null)?.checked ?? false;
      setResumen({
        cliente: texto('cliente_id'), origen: texto('origen_id'), destino: texto('destino_id').replace(/ \((\w\w)\)$/, ''),
        producto: texto('producto_id'), toneladas: texto('tonelaje_objetivo'), entrega: texto('entrega_comprometida'),
        transbordo, chofer: texto('conductor_id'), placa: texto('vehiculo_id'), transportista: texto('transportista_id'),
      });
    });
  }
  useEffect(leerResumen, []);

  const cambiarFila = (id: string, cambios: Partial<Fila>) =>
    setFilas((lista) => lista.map((f) => (f.id === id ? { ...f, ...cambios } : f)));
  const valorCampo = (nombre: string) =>
    (formulario.current?.elements.namedItem(nombre) as HTMLInputElement | null)?.value.trim() ?? '';

  // Al elegir el tipo, el número se toma del campo de la misión si ya está escrito (un solo ingreso).
  function elegirTipo(fila: Fila, clave: ClaveDocumento) {
    const campo = CAMPO_DE[clave];
    cambiarFila(fila.id, { clave, numero: fila.numero || (campo ? valorCampo(campo) : '') });
  }

  function agregarArchivosSueltos(lista: FileList | null) {
    if (!lista || lista.length === 0) return;
    const nuevas = Array.from(lista).map((a) => {
      const s = sugerirDesdeNombre(a.name);
      return nuevaFila(s.clave, s.numero, [a]);
    });
    // Reemplaza la fila vacía inicial si no tiene nada.
    setFilas((actual) => [...actual.filter((f) => f.archivos.length > 0 || f.numero), ...nuevas]);
  }

  function alSoltar(e: DragEvent<HTMLDivElement>) {
    e.preventDefault();
    setArrastrando(false);
    agregarArchivosSueltos(e.dataTransfer.files);
  }

  async function subirPendientes(misionId: string, codigo: string) {
    setSubiendo(true);
    setAvisoDocs(null);
    const pendientes = filas.filter((f) => f.archivos.length > 0 && f.estado?.fase !== 'listo');
    pendientes.forEach((f) => cambiarFila(f.id, { estado: { fase: 'en_cola' } }));
    let fallidos = 0;
    for (const f of pendientes) {
      const ok = await subirDocumento({
        misionId, archivos: f.archivos, clave: f.clave, numero: f.numero,
        registrar: (d) => registrar(misionId, d),
        alCambiar: (e) => cambiarFila(f.id, { estado: e }),
      });
      if (!ok) fallidos++;
    }
    setSubiendo(false);
    if (fallidos === 0) {
      router.push(`/misiones/${misionId}`);
    } else {
      setAvisoDocs(`La misión ${codigo} ya está creada, pero ${fallidos === 1 ? '1 documento no se subió' : `${fallidos} documentos no se subieron`}. `
        + 'Pulse «Reintentar» o súbalo después desde el detalle de la misión.');
    }
  }

  // Cuando la misión queda creada, se suben los documentos (aunque haya fallado un paso posterior).
  useEffect(() => {
    if (estado?.aviso === 'factura_repetida') setPedirFacturaIgual(true);
    if (!estado?.misionId || creada) return;
    const nueva = { id: estado.misionId, codigo: estado.codigo ?? '' };
    setCreada(nueva);
    const conArchivo = filas.some((f) => f.archivos.length > 0);
    if (!conArchivo && estado.ok) router.push(`/misiones/${nueva.id}`);
    else if (conArchivo) void subirPendientes(nueva.id, nueva.codigo);
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [estado]);

  function alEnviar(e: FormEvent<HTMLFormElement>) {
    e.preventDefault();
    if (creada || pendiente || subiendo) return;
    const form = e.currentTarget;
    setAvisoDocs(null);
    if (!validarObligatorios(form)) return;
    const sinArchivo = filas.findIndex((f) => f.archivos.length === 0 && f.numero.trim() !== '');
    if (sinArchivo >= 0) {
      setAvisoDocs(`Al documento ${sinArchivo + 1} (${TIPO_DOCUMENTO[filas[sinArchivo]!.clave]}) le falta el archivo. Agréguelo o quite la fila.`);
      return;
    }
    // Un solo ingreso: el número del documento completa el campo vacío de la misión.
    for (const f of filas) {
      const campo = CAMPO_DE[f.clave];
      const control = campo ? (form.elements.namedItem(campo) as HTMLInputElement | null) : null;
      if (control && !control.value.trim() && f.numero.trim()) control.value = f.numero.trim();
    }
    startTransition(() => enviar(new FormData(form)));
  }

  const requeridos = estadoDocumentos(filas.filter((f) => f.archivos.length > 0).map((f) => f.clave), pais);
  const conArchivo = filas.filter((f) => f.archivos.length > 0);
  const listos = conArchivo.filter((f) => f.estado?.fase === 'listo').length;
  const bloqueado = pendiente || subiendo || creada !== null;

  const faltanObligatorios = requeridos.filter((r) => r.obligatorio && !r.tiene);
  const listoEnvio = !!(resumen.cliente && resumen.origen && resumen.destino);
  const listoCamion = !!(resumen.chofer && resumen.placa);

  return (
    <form
      ref={formulario}
      onSubmit={alEnviar}
      noValidate
      className="formulario-pedido formulario-mision"
      onChange={(e) => {
        const t = e.target as unknown as HTMLSelectElement;
        if (t.name === 'destino_id') setPais(destinos.find((d) => d.id === t.value)?.pais ?? null);
        leerResumen();
      }}
    >
      <div className="campos-pedido">
      {/* Clave del formulario: si se envía dos veces, la base devuelve la misma misión. */}
      <input type="hidden" name="clave_alta" value={claveAlta} />
      {estado && !(estado.ok && creada) && (
        <div role="status" className={estado.ok ? 'mensaje-ok' : 'mensaje-error'}>{estado.mensaje}</div>
      )}
      {envio}
      {pais && !['BO', 'PE', 'CL'].includes(pais) && (
        <p className="tarjeta-aviso alerta" role="status">
          El destino está en {nombrePais(pais)}. Los camiones suelen entregar en el puerto o la frontera (ej. Arica).
          ¿Seguro que el camión llega hasta aquí? Si no, elija como destino el puerto o la frontera de entrega.
        </p>
      )}

      <fieldset className="seccion-pedido">
        <CabezaSeccion numero={2} titulo="Documentos" detalle="Números y archivos de la factura, la guía y la DEX. Puede completarlos más tarde."
          extra={pais ? (
            faltanObligatorios.length === 0
              ? <span className="chip-mision m-verde">✓ Completos</span>
              : <span className="chip-mision m-dorado">Falta: {faltanObligatorios.map((r) => r.nombre).join(' y ')}</span>
          ) : null} />
        <div className="rejilla rejilla-3">
          <label><span className="etiqueta-campo">N.º de factura</span><input name="factura" autoComplete="off" placeholder="Ej.: 001-4523" /></label>
          <label><span className="etiqueta-campo">N.º de guía</span><input name="guia" autoComplete="off" /></label>
          <label><span className="etiqueta-campo">N.º de DEX</span><input name="dex" autoComplete="off" /></label>
        </div>
        {pedirFacturaIgual && !creada && (
          <label className="casilla"><input type="checkbox" name="factura_igual" /> Factura repetida: crear igual</label>
        )}

        <p className="lista-requeridos" aria-live="polite">
          {pais ? <>Archivos para {nombrePais(pais)}: </> : <>Elija el destino para ver los archivos requeridos: </>}
          {requeridos.map((r) => (
            <span key={r.clave} className={`requerido-chip${r.tiene ? ' listo' : ''}`}>
              {r.tiene ? '✓ ' : ''}{r.nombre}{r.obligatorio ? '' : ' (opcional)'}
            </span>
          ))}
        </p>

        <div
          className={`zona-soltar${arrastrando ? ' activa' : ''}`}
          onDragOver={(e) => { e.preventDefault(); setArrastrando(true); }}
          onDragLeave={() => setArrastrando(false)}
          onDrop={alSoltar}
        >
          <p style={{ margin: 0 }}>
            Arrastre aquí los archivos (PDF o fotos), o{' '}
            <label className="enlace-archivo">
              elíjalos
              <input type="file" accept="image/*,application/pdf" multiple hidden disabled={bloqueado}
                onChange={(e) => { agregarArchivosSueltos(e.target.files); e.target.value = ''; }} />
            </label>
            . El tipo se sugiere por el nombre del archivo; revíselo.
          </p>
        </div>

        {conArchivo.length > 0 && (subiendo || creada) && (
          <p role="status"><strong>{listos} de {conArchivo.length} documentos subidos</strong></p>
        )}

        <ol className="filas-documento">
          {filas.map((f, i) => (
            <li key={f.id} className="fila-documento">
              <div className="rejilla">
                <label>
                  Documento {i + 1}
                  <select value={f.clave} onChange={(e) => elegirTipo(f, e.target.value as ClaveDocumento)}
                    disabled={bloqueado || f.estado?.fase === 'listo'}>
                    {CLAVES_DESPACHO.map((c) => <option key={c} value={c}>{TIPO_DOCUMENTO[c]}</option>)}
                  </select>
                </label>
                <label>
                  Número <span className="ayuda">(opcional)</span>
                  <input value={f.numero} onChange={(e) => cambiarFila(f.id, { numero: e.target.value })} autoComplete="off"
                    disabled={bloqueado || f.estado?.fase === 'listo'} />
                </label>
              </div>
              <SelectorArchivo archivos={f.archivos} alCambiar={(archivos) => cambiarFila(f.id, { archivos })}
                deshabilitado={bloqueado || f.estado?.fase === 'listo'} />
              <div className="fila-documento-pie">
                {f.estado && (
                  <span role="status" className={`estado-subida ${f.estado.fase}`}>
                    {textoEstado(f.estado)}
                    {f.estado.fase === 'subiendo' && <progress max={100} value={f.estado.avance} className="avance" />}
                  </span>
                )}
                {!creada && filas.length > 1 && (
                  <button type="button" className="boton-texto" onClick={() => setFilas((l) => l.filter((x) => x.id !== f.id))}>
                    Quitar documento {i + 1}
                  </button>
                )}
              </div>
            </li>
          ))}
        </ol>
        {!creada && (
          <button type="button" className="boton secundario boton-otro-documento" onClick={() => setFilas((l) => [...l, nuevaFila('dex')])} disabled={bloqueado}>
            + Agregar otro documento
          </button>
        )}
        {avisoDocs && <div role="alert" className="mensaje-error" style={{ marginTop: 12 }}>{avisoDocs}</div>}
      </fieldset>

      {resto}
      </div>

      <aside className="lateral-pedido" aria-label="Resumen de la misión">
        <div className="tarjeta-resumen-pedido">
          <div className="cabeza-resumen" aria-live="polite">
            <span>Resumen de la misión</span>
            <strong>{resumen.origen || resumen.destino ? `${resumen.origen || '…'} → ${resumen.destino || '…'}` : 'Complete los datos'}</strong>
            <small>{resumen.cliente || 'Elija el cliente'}</small>
          </div>
          <dl className="datos-resumen">
            <div><dt>Producto</dt><dd>{resumen.producto || '—'}</dd></div>
            <div><dt>Toneladas previstas</dt><dd>{resumen.toneladas ? `${resumen.toneladas} t` : '—'}</dd></div>
            <div><dt>Entrega comprometida</dt><dd>{resumen.entrega ? fechaHoraCorta(resumen.entrega) : '—'}</dd></div>
            <div><dt>Transbordo</dt><dd>{resumen.transbordo ? 'Sí' : 'No'}</dd></div>
            <div><dt>Camión</dt><dd>{listoCamion ? `${resumen.placa} · ${resumen.chofer}` : '—'}</dd></div>
          </dl>
          <div className="control-resumen">
            <span className="titulo-control">Antes de crear</span>
            <ul>
              <li className={listoEnvio ? 'listo' : undefined}>Cliente, origen y destino</li>
              <li className={resumen.producto ? 'listo' : undefined}>Producto</li>
              <li className={listoCamion ? 'listo' : undefined}>Camión con chofer y placa</li>
              <li className={pais && faltanObligatorios.length === 0 ? 'listo' : 'opcional'}>
                {!pais ? 'Documentos (según el destino)' : faltanObligatorios.length === 0 ? 'Documentos obligatorios'
                  : `${faltanObligatorios.map((r) => r.nombre).join(' y ')} pendiente (puede subirse después)`}
              </li>
            </ul>
          </div>
          <div className="acciones-resumen">
            {creada ? (
              <>
                {!subiendo && conArchivo.some((f) => f.estado?.fase === 'error') && (
                  <button type="button" className="boton" onClick={() => void subirPendientes(creada.id, creada.codigo)}>Reintentar</button>
                )}
                <Link className="boton secundario" href={`/misiones/${creada.id}`}>Ir a la misión {creada.codigo}</Link>
              </>
            ) : (
              <>
                <button className="boton" disabled={bloqueado}>
                  <svg viewBox="0 0 24 24" width="18" height="18" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true"><path d="M5 12l5 5L20 7" /></svg>
                  {pendiente ? 'Creando la misión…' : subiendo ? 'Subiendo documentos…' : 'Crear misión'}
                </button>
                <Link href="/misiones" className="boton-cancelar">Cancelar</Link>
              </>
            )}
          </div>
          <p className="nota-resumen">Se enviará la invitación al chofer por WhatsApp.</p>
        </div>
      </aside>
    </form>
  );
}

interface Resumen {
  cliente: string; origen: string; destino: string; producto: string; toneladas: string; entrega: string;
  transbordo: boolean; chofer: string; placa: string; transportista: string;
}
const RESUMEN_VACIO: Resumen = { cliente: '', origen: '', destino: '', producto: '', toneladas: '', entrega: '', transbordo: false, chofer: '', placa: '', transportista: '' };

/** «2026-12-05T08:00» → «Sáb 5 dic · 08:00» (sin cambiar de zona horaria). */
function fechaHoraCorta(v: string) {
  const [f, h] = v.split('T');
  if (!f) return v;
  const d = new Date(`${f}T12:00:00Z`);
  const dia = d.toLocaleDateString('es-BO', { weekday: 'short', timeZone: 'UTC' }).replace('.', '');
  const mes = d.toLocaleDateString('es-BO', { month: 'short', timeZone: 'UTC' }).replace('.', '');
  return `${dia.charAt(0).toUpperCase()}${dia.slice(1)} ${d.getUTCDate()} ${mes}${h ? ` · ${h.slice(0, 5)}` : ''}`;
}

/** Cabecera numerada de cada sección del formulario de misión. */
export function CabezaSeccion({ numero, titulo, detalle, extra }: { numero: number; titulo: string; detalle: string; extra?: ReactNode }) {
  return (
    <legend>
      <span className="icono-seccion numero-seccion" aria-hidden="true">{numero}</span>
      <span className="texto-seccion"><strong>{titulo}</strong><small>{detalle}</small></span>
      {extra}
    </legend>
  );
}
