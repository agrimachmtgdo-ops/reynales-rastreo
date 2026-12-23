'use client';
import { useEffect, useMemo, useRef, useState } from 'react';
import Condicional from '../Condicional';
import { Segmentado } from '../Formulario';
import { bs, SIN_CREDITO, type CreditoCliente } from '@/lib/ventaLocal';
import IconoTrazo from '@/componentes/IconoTrazo';
import { ICONOS_VL } from './iconos';

export type ClienteVl = { id: string; nombre: string; documento: string | null; ciudad: string | null; telefono: string | null; roles: string[] };

const normal = (t: string) => t.normalize('NFD').replace(/[\u0300-\u036f]/g, '').toLowerCase();
const iniciales = (n: string) => n.split(/\s+/).filter((p) => /^[\p{L}\d]/u.test(p)).slice(0, 2).map((p) => p[0]!.toUpperCase()).join('') || '·';

/**
 * Cliente de la nota (diseño v2, 20-dic-2026): registrado (buscador + lista + ficha con su crédito) u ocasional
 * (nombre y NIT o CI). La lista sigue siendo un <select name="tercero"> para que el borrador la recupere tras un error;
 * el buscador solo filtra sus opciones.
 */
export function ClienteNota({ clientes, creditos }: { clientes: ClienteVl[]; /** Nulo: no se pudo leer el crédito. */ creditos: Record<string, CreditoCliente> | null }) {
  const ref = useRef<HTMLDivElement>(null);
  const [buscar, setBuscar] = useState('');
  const [elegido, setElegido] = useState('');

  useEffect(() => {
    const form = ref.current?.closest('form');
    if (!form) return;
    const leer = () => {
      const el = form.elements.namedItem('tercero');
      setElegido(el instanceof HTMLSelectElement ? el.value : '');
    };
    leer();
    form.addEventListener('change', leer);
    // El borrador recupera los campos después de montar: se vuelve a leer un momento después.
    const t = window.setTimeout(leer, 300);
    return () => { form.removeEventListener('change', leer); window.clearTimeout(t); };
  }, []);

  // Primero los que tienen el papel de cliente; luego el resto (igual que SelectTercero).
  const ordenados = useMemo(() => [
    ...clientes.filter((c) => c.roles.includes('cliente')), ...clientes.filter((c) => !c.roles.includes('cliente')),
  ], [clientes]);
  const q = normal(buscar.trim());
  const coincide = (c: ClienteVl) => !q || normal(c.nombre).includes(q) || (c.documento ?? '').replace(/\D/g, '').includes(q.replace(/\D/g, '') || '§');
  const visibles = ordenados.filter((c) => coincide(c) || c.id === elegido);
  const c = clientes.find((x) => x.id === elegido);
  const cr = c && creditos ? creditos[c.id] ?? SIN_CREDITO : null;

  return (
    <div ref={ref} className="vl-cliente">
      <div className="vl-cliente-fila">
        <Segmentado nombre="cliente_tipo" etiqueta="Tipo de cliente" opciones={[['registrado', 'Registrado'], ['ocasional', 'Ocasional']]} />
        <Condicional campo="cliente_tipo" valores={['registrado']}>
          <div className="vl-cliente-buscar">
            <label className="erp-campo vl-buscador">Cliente
              <IconoTrazo d={ICONOS_VL.buscar} tamano={16} />
              <input type="search" value={buscar} onChange={(e) => setBuscar(e.target.value)} placeholder="Buscar por nombre o NIT…"
                aria-label="Buscar cliente por nombre o NIT" className="vl-buscar" autoComplete="off" />
            </label>
            <select name="tercero" required defaultValue="" aria-label="Cliente" className="vl-cliente-lista">
              <option value="">{visibles.length ? `Elija… (${visibles.length})` : 'Sin resultados'}</option>
              {visibles.map((x) => (
                <option key={x.id} value={x.id}>{x.nombre}{x.documento ? ` · ${x.documento}` : ' (falta NIT o CI)'}</option>
              ))}
            </select>
          </div>
        </Condicional>
      </div>
      <Condicional campo="cliente_tipo" valores={['registrado']}>
        {c ? (
          <div className="vl-ficha-cliente">
            <span className="vl-avatar" aria-hidden="true">{iniciales(c.nombre)}</span>
            <div className="vl-ficha-texto">
              <strong>{c.nombre}</strong>
              <small>{[c.documento ? `NIT/CI ${c.documento}` : 'Falta NIT o CI', c.ciudad, c.telefono].filter(Boolean).join(' · ')}</small>
            </div>
            {cr ? (
              <dl className="vl-credito" aria-label="Crédito del cliente">
                <div><dt>Límite de crédito</dt><dd>{cr.limite === null ? 'Sin fijar' : bs(cr.limite)}</dd></div>
                <div><dt>Deuda vigente</dt><dd>{bs(cr.deuda)}</dd></div>
                <div className={cr.vencido > 0 || cr.vencido_usd > 0 ? 'vl-falta' : undefined}><dt>Deuda vencida</dt><dd>{bs(cr.vencido)}{cr.vencido_usd > 0 ? ` y USD ${cr.vencido_usd.toLocaleString('es-BO', { minimumFractionDigits: 2 })}` : ''}</dd></div>
                <div><dt>Crédito disponible</dt><dd>{cr.libre === null ? 'Lo autoriza gerencia' : bs(Math.max(cr.libre, 0))}</dd></div>
                {cr.en_espera > 0 ? <div><dt>Esperando autorización</dt><dd>{bs(cr.en_espera)}</dd></div> : null}
              </dl>
            ) : <span className="vl-etiqueta espera">No se pudo leer su crédito: se revisa al guardar</span>}
          </div>
        ) : <p className="ayuda vl-sin-cliente">Busque y elija el cliente. ¿No está en la lista? Regístrelo en Terceros o véndale como cliente ocasional.</p>}
      </Condicional>
      <Condicional campo="cliente_tipo" valores={['ocasional']}>
        <div className="erp-rejilla">
          <label className="erp-campo doble">Nombre o razón social<input name="oc_nombre" required maxLength={120} placeholder="Juan Pérez Rojas" /></label>
          <label className="erp-campo">Documento
            <select name="oc_tipo_documento"><option value="ci">CI</option><option value="nit">NIT</option></select>
          </label>
          <label className="erp-campo">N° de NIT o CI<input name="oc_documento" required maxLength={20} inputMode="numeric" /></label>
          <label className="erp-campo">Teléfono <span className="erp-obligatorio">opcional</span><input name="oc_telefono" maxLength={20} inputMode="tel" /></label>
        </div>
        <p className="ayuda">Queda registrado como cliente. Si ya existe alguien con ese NIT o CI, la nota se le asigna. El cliente ocasional paga al contado.</p>
      </Condicional>
    </div>
  );
}

/** Opciones en tarjetas (radios): título y una línea que explica qué pasa. Sirve en servidor y cliente. */
export function Tarjetas({ nombre, etiqueta, opciones }: {
  nombre: string; etiqueta: string; opciones: readonly { valor: string; titulo: string; texto: string; /** Trazo SVG 24×24 (ver ICONOS_VL). */ icono: string }[];
}) {
  return (
    <div className="vl-tarjetas" role="radiogroup" aria-label={etiqueta}>
      {opciones.map((o, i) => (
        <label key={o.valor} className="vl-tarjeta">
          <input type="radio" name={nombre} value={o.valor} defaultChecked={i === 0} />
          <span className="vl-tarjeta-cuerpo">
            <span className="vl-tarjeta-icono"><IconoTrazo d={o.icono} tamano={20} /></span>
            <span className="vl-tarjeta-texto"><strong>{o.titulo}</strong><small>{o.texto}</small></span>
          </span>
        </label>
      ))}
    </div>
  );
}
