'use client';
import { useEffect, useRef, useState, type FormEvent } from 'react';
import { verDocumentosCliente, type DocumentoCliente, type EntregaCliente } from '@/app/seguimiento/[token]/acciones';
import { formatoHora } from '@/lib/tipos';
import IconoSeguimiento from './IconoSeguimiento';
import ListaEmpaque from './ListaEmpaque';
import type { HojaEmpaque } from '@/lib/empaque';
import type { DatosHojaCoa } from '@/lib/coa';
import HojaCoa from './HojaCoa';
import { useEmpresa } from '@/componentes/EmpresaContexto';

const NOMBRE_DOC: Record<string, string> = {
  factura: 'Factura', guia: 'Guía de remisión', dex: 'DEX', certificado_origen: 'Certificado de origen',
  fitosanitario: 'Certificado fitosanitario', certificado_analisis: 'Certificado de análisis', lista_empaque: 'Lista de empaque',
  bl: 'BL (conocimiento de embarque)', guia_firmada: 'Guía firmada',
};
const NOVEDAD: Record<string, string> = {
  sin_novedad: 'Sin novedad', faltante: 'Faltante', dano: 'Daño', humedad: 'Humedad', otra: 'Otra novedad',
};
const kg = (n: number) => `${n.toLocaleString('es-BO', { maximumFractionDigits: 1 })} kg`;

/**
 * Documentos y prueba de entrega para el cliente: se piden con PIN y se ven en un visor dentro de la página,
 * con marca de agua y sin botón de descarga. Cada apertura pide una dirección nueva de 2 minutos.
 */
export default function DocumentosCliente({
  token, hayPin, cantidad, entregas: cantidadEntregas, cliente, zona,
}: { token: string; hayPin: boolean; cantidad: number; entregas: number; cliente: string | null; zona: string }) {
  const empresa = useEmpresa();
  const [pin, setPin] = useState('');
  const [aceptado, setAceptado] = useState<string | null>(null);
  const [docs, setDocs] = useState<DocumentoCliente[] | null>(null);
  const [entregas, setEntregas] = useState<EntregaCliente[]>([]);
  const [empaques, setEmpaques] = useState<HojaEmpaque[]>([]);
  const [coas, setCoas] = useState<DatosHojaCoa[]>([]);
  const [aviso, setAviso] = useState<string | null>(null);
  const [cargando, setCargando] = useState(false);
  const [visor, setVisor] = useState<DocumentoCliente | null>(null);
  const dialogo = useRef<HTMLDialogElement>(null);

  useEffect(() => {
    if (visor) dialogo.current?.showModal();
    else dialogo.current?.close();
  }, [visor]);

  if (!hayPin && cantidad + cantidadEntregas === 0) return null;

  async function pedir(conPin: string) {
    setCargando(true);
    setAviso(null);
    const r = await verDocumentosCliente(token, conPin);
    setCargando(false);
    if (r.estado === 'ok') {
      setAceptado(conPin);
      setDocs(r.documentos);
      setEntregas(r.entregas);
      setEmpaques(r.empaques);
      setCoas(r.coas);
      return r.documentos;
    }
    setAceptado(null);
    setDocs(null);
    if (r.estado === 'pin_incorrecto') setAviso(`PIN incorrecto. Le quedan ${r.restantes} ${r.restantes === 1 ? 'intento' : 'intentos'}.`);
    else if (r.estado === 'bloqueado') setAviso(`Demasiados intentos. Vuelva a intentar después de las ${formatoHora(r.hasta, zona)}.`);
    else if (r.estado === 'sin_pin') setAviso(`Su contacto en ${empresa.nombre_corto} aún no habilitó la consulta de documentos.`);
    else setAviso('No se pudieron mostrar los documentos. Intente de nuevo en unos minutos.');
    return null;
  }

  async function alEnviar(e: FormEvent) {
    e.preventDefault();
    if (!/^\d{6}$/.test(pin.trim())) return setAviso('El PIN tiene 6 dígitos.');
    await pedir(pin.trim());
  }

  // Cada apertura pide direcciones nuevas (las anteriores vencen a los 2 minutos).
  async function abrir(id: string) {
    if (!aceptado) return;
    const nuevos = await pedir(aceptado);
    const d = nuevos?.find((x) => x.id === id);
    if (d?.url) setVisor(d);
    else if (nuevos) setAviso('Este documento no está disponible en este momento.');
  }

  const guiaDe = (asignacion: string) => docs?.find((d) => d.clave === 'guia_firmada' && d.asignacion_id === asignacion);
  const generales = docs?.filter((d) => d.clave !== 'guia_firmada') ?? [];
  const esImagen = (d: DocumentoCliente) => (d.mime ?? '').startsWith('image/');

  return (
    <section className="tarjeta-sgc seg-documentos" aria-labelledby="titulo-documentos">
      <div className="cabeza-documentos-sgc">
        <span className={`icono-documentos-sgc${docs ? ' abierto' : ''}`}><IconoSeguimiento nombre={docs ? 'documento' : 'candado'} /></span>
        <span>
          <h2 id="titulo-documentos">Documentos y entrega</h2>
          <small>
            {[cantidadEntregas > 0 && `Prueba de entrega de ${cantidadEntregas} ${cantidadEntregas === 1 ? 'camión' : 'camiones'}`,
              cantidad > 0 && `${cantidad} ${cantidad === 1 ? 'documento disponible' : 'documentos disponibles'}`].filter(Boolean).join(' · ') || 'Consulta con PIN'}
          </small>
        </span>
      </div>
      {!docs ? (
        hayPin ? (
          <form onSubmit={alEnviar} className="form-pin" noValidate>
            <label htmlFor="pin-cliente" className="etiqueta-campo">PIN de 6 dígitos</label>
            <div className="fila-pin">
              <input id="pin-cliente" inputMode="numeric" autoComplete="one-time-code" maxLength={6} value={pin} placeholder="••••••"
                onChange={(e) => setPin(e.target.value.replace(/\D/g, ''))} aria-describedby="aviso-pin" />
              <button className="boton" disabled={cargando}>{cargando ? 'Verificando…' : 'Ver documentos'}</button>
            </div>
            <p id="aviso-pin" role="status" className={aviso ? 'mensaje-error' : 'solo-lector'}>{aviso}</p>
            <p className="ayuda">El PIN se lo envía su contacto en {empresa.nombre_corto}. Los documentos se muestran solo para consulta.</p>
          </form>
        ) : (
          <p className="ayuda">Su contacto en {empresa.nombre_corto} puede habilitar la consulta de documentos y de la prueba de entrega.</p>
        )
      ) : (
        <>
          {aviso && <p role="status" className="mensaje-error">{aviso}</p>}
          {entregas.length > 0 && (
            <ul className="seg-entregas">
              {entregas.map((e) => {
                const guia = guiaDe(e.asignacion_id);
                return (
                  <li key={e.asignacion_id}>
                    <div className="seg-titulo">
                      <strong>{e.placa}</strong>
                      <span className={`etiqueta ${e.novedad === 'sin_novedad' ? 'entrega-ok' : 'novedad'}`}>{NOVEDAD[e.novedad] ?? e.novedad}</span>
                    </div>
                    <div>Recibió: {e.recibido_por} · {formatoHora(e.registrada_en, zona)}</div>
                    <div>{kg(Number(e.kg_recibidos))} recibidos{e.kg_despachados ? ` de ${kg(Number(e.kg_despachados))} despachados` : ''}</div>
                    {guia ? (
                      <button type="button" className="enlace-boton" onClick={() => abrir(guia.id)}>Ver guía firmada</button>
                    ) : e.sin_guia ? <div className="ayuda" style={{ margin: 0 }}>Entregado sin guía firmada.</div> : null}
                  </li>
                );
              })}
            </ul>
          )}
          {empaques.length > 0 && (
            <div className="seg-empaques">
              {empaques.map((h) => (
                <details key={h.asignacion_id}>
                  <summary>Lista de empaque · {h.placa ?? 'camión'}</summary>
                  <ListaEmpaque h={h} zona={zona} />
                </details>
              ))}
            </div>
          )}
          {coas.length > 0 && (
            <div className="seg-empaques">
              {coas.map((c) => (
                <details key={c.lote.id}>
                  <summary>Certificado de análisis · lote {c.lote.codigo}</summary>
                  <HojaCoa datos={c} />
                </details>
              ))}
            </div>
          )}
          {generales.length > 0 ? (
            <ul className="seg-docs">
              {generales.map((d) => (
                <li key={d.id}>
                  <span>{NOMBRE_DOC[d.clave] ?? d.nombre}</span>
                  <button type="button" className="boton secundario" onClick={() => abrir(d.id)} disabled={cargando}>Ver</button>
                </li>
              ))}
            </ul>
          ) : empaques.length + coas.length === 0 && <p className="ayuda">Todavía no hay documentos cargados para este envío.</p>}
          <p className="ayuda">Los documentos se muestran solo para consulta.</p>
        </>
      )}

      <dialog ref={dialogo} className="visor-cliente" onClose={() => setVisor(null)} aria-label={visor ? NOMBRE_DOC[visor.clave] ?? visor.nombre : 'Documento'}>
        {visor && (
          <>
            <div className="visor-barra">
              <strong>{NOMBRE_DOC[visor.clave] ?? visor.nombre}</strong>
              <button type="button" className="boton secundario" onClick={() => setVisor(null)} autoFocus>Cerrar</button>
            </div>
            <div className="visor-contenido" onContextMenu={(e) => e.preventDefault()}>
              {/* La hoja se desplaza por dentro; la marca de agua queda fija encima. */}
              <div className="visor-hoja">
                {esImagen(visor) ? (
                  // eslint-disable-next-line @next/next/no-img-element
                  <img src={visor.url!} alt={NOMBRE_DOC[visor.clave] ?? visor.nombre} draggable={false} />
                ) : (
                  <iframe src={`${visor.url}#toolbar=0&navpanes=0`} title={NOMBRE_DOC[visor.clave] ?? visor.nombre} />
                )}
              </div>
              <div className="marca-agua" aria-hidden="true">
                {Array.from({ length: 12 }, (_, i) => <span key={i}>Solo consulta{cliente ? ` · ${cliente}` : ''}</span>)}
              </div>
            </div>
          </>
        )}
      </dialog>
    </section>
  );
}
