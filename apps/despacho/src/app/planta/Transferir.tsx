'use client';
import Link from 'next/link';
import { useRouter } from 'next/navigation';
import { useState, useTransition } from 'react';
import { transferir } from './acciones';
import { encolar } from './cola';
import { esFaltaDeSenal } from '@/lib/colaPlanta';
import Teclado, { leerNumero, mostrarNumero, nuevoUid } from './Teclado';
import type { LoteTurno } from './Envasar';

export interface SiloDestino { id: string; codigo: string; nombre: string | null; subproducto_kg: number; otro_kg: number }
interface Opcion { id: string; nombre: string }

const n0 = (n: number) => Math.round(n).toLocaleString('es-BO');

/** Transferir subproducto de la línea de leche a un silo (diseño «Transferir subproducto - v1 tableta»). */
export default function Transferir({ turnoId, linea, subproductos, silos, lotes }: {
  turnoId: string; linea: string; subproductos: Opcion[]; silos: SiloDestino[]; lotes: LoteTurno[];
}) {
  const router = useRouter();
  const [uid, setUid] = useState(nuevoUid);
  const [guardado, setGuardado] = useState<string | null>(null);
  const [productoId, setProductoId] = useState('');
  const [siloId, setSiloId] = useState(silos.length === 1 ? silos[0]!.id : '');
  const [valor, setValor] = useState('');
  const [nota, setNota] = useState('');
  const [error, setError] = useState<string | null>(null);
  const [pendiente, iniciar] = useTransition();

  const n = leerNumero(valor);
  const producto = subproductos.find((x) => x.id === productoId);
  const silo = silos.find((x) => x.id === siloId);
  const lote = [...lotes].reverse().find((l) => l.clase === 'subproducto' && l.producto_id === productoId && l.silo_id === siloId);
  // Silos sin otro material primero: el subproducto no se mezcla con soya recibida.
  const orden = [...silos].sort((a, b) => Number(a.otro_kg > 0) - Number(b.otro_kg > 0) || a.codigo.localeCompare(b.codigo));

  const falta = !productoId ? 'Elija el subproducto.' : !siloId ? 'Elija el silo.' : !n || n <= 0 ? 'Escriba los kg.' : null;

  function registrar() {
    if (falta) return setError(falta);
    setGuardado(null);
    const datos = { uid, producto_id: productoId, silo_id: siloId, kg: n!, nota: nota.trim() || null };
    // C5 · Sin señal: queda en la cola de la tableta (mismo uid) y se envía solo al volver.
    const guardarSinSenal = () => {
      const titulo = `Transferencia · ${mostrarNumero(valor)} kg`;
      const detalle = [producto?.nombre, silo ? `al silo ${silo.codigo}` : ''].filter(Boolean).join(' · ');
      if (!encolar({ turnoId, evento: { ...datos, tipo: 'transferencia' }, creado: new Date().toISOString(), titulo, detalle })) {
        return setError('Sin señal y este equipo no pudo guardar el registro. Anótelo en papel y regístrelo cuando vuelva la señal.');
      }
      setGuardado(`Sin señal: «${titulo}» quedó guardado en este equipo y se enviará solo cuando vuelva la señal. Puede registrar otro aquí.`);
      setValor(''); setNota(''); setUid(nuevoUid());
    };
    if (typeof navigator !== 'undefined' && !navigator.onLine) return guardarSinSenal();
    iniciar(async () => {
      try {
        const r = await transferir(turnoId, datos);
        if (!r.ok) return setError(r.mensaje);
        router.push(`/planta/${turnoId}?ok=${encodeURIComponent(`${mostrarNumero(valor)} kg de ${producto?.nombre.toLowerCase() ?? 'subproducto'} al silo ${silo?.codigo ?? ''}`)}`);
      } catch (e) {
        if (esFaltaDeSenal(e, typeof navigator === 'undefined' || navigator.onLine)) return guardarSinSenal();
        setError('No se pudo registrar. Vuelva a intentar; no se duplica.');
      }
    });
  }

  return (
    <div className="pl-dos">
      <div className="pl-columna">
        <h2 className="pl-paso">1. ¿Qué subproducto sale de la línea?</h2>
        <div className="pl-silos">
          {subproductos.map((x) => (
            <button key={x.id} type="button" className={`pl-silo${productoId === x.id ? ' activo' : ''}`} aria-pressed={productoId === x.id}
              onClick={() => { setProductoId(x.id); setError(null); }}>
              <strong className="pl-silo-texto">{x.nombre.replace(/ de soya$/i, '')}</strong>
            </button>
          ))}
          {subproductos.length === 0 && <p className="ayuda">No hay subproductos activos. Créelos en Catálogos → Productos (tipo Subproducto).</p>}
        </div>

        <h2 className="pl-paso">2. ¿A qué silo va?</h2>
        <div className="pl-silos">
          {orden.map((s) => (
            <button key={s.id} type="button" className={`pl-silo${siloId === s.id ? ' activo' : ''}`} aria-pressed={siloId === s.id}
              onClick={() => { setSiloId(s.id); setError(null); }}>
              <strong>{s.codigo}</strong>
              <span>{Number(s.subproducto_kg) > 0 ? `Subproducto · hoy ${n0(Number(s.subproducto_kg))} kg` : 'Sin subproducto'}</span>
              {Number(s.otro_kg) > 0 && <small>Tiene {n0(Number(s.otro_kg))} kg de soya u otro material</small>}
            </button>
          ))}
          {silos.length === 0 && <p className="ayuda">No hay silos activos. Créelos en Catálogos → Planta → Silos.</p>}
        </div>

        {producto && silo && (
          <div className="pl-lote-turno">
            <span>
              <strong>{lote ? `Se suma al lote ${lote.codigo}` : 'Se crea un lote nuevo'} · {producto.nombre} · clase subproducto</strong>
              <small>Queda en el silo {silo.codigo} y aparece en «Consumo de soya» de la otra línea. Cada transferencia del turno al mismo silo y subproducto se suma a ese lote.</small>
            </span>
          </div>
        )}

        <details className="pl-nota-extra">
          <summary>Agregar una nota (opcional)</summary>
          <textarea value={nota} onChange={(e) => setNota(e.target.value)} rows={2} maxLength={500} />
        </details>

        {n != null && n > 0 && (
          <div className="pl-va-registrar">
            <small>Va a registrar</small>
            <strong>{mostrarNumero(valor)} kg</strong>
            <span>{producto ? `de ${producto.nombre.toLowerCase()}` : 'de subproducto'} de la línea {linea}{silo ? ` al silo ${silo.codigo}` : ''}</span>
          </div>
        )}
      </div>

      <aside className="pl-panel pl-teclado">
        <Teclado etiqueta="Kilos" sufijo="kg" valor={valor} decimales onCambio={(v) => { setError(null); setValor(v); }} />
        {error && <div role="alert" className="mensaje-error">{error}</div>}
        {guardado && <div role="status" className="mensaje-ok pl-guardado-tableta">{guardado}</div>}
        <button type="button" className="boton pl-boton-grande" onClick={registrar} disabled={pendiente}>
          {pendiente ? 'Registrando…' : `Registrar ${n ? `${mostrarNumero(valor)} kg` : ''}`}
        </button>
        <p className="ayuda">Kilos pesados en báscula. Un error se anula con motivo mientras nadie haya consumido ese lote.</p>
        <Link href={`/planta/${turnoId}`} className="enlace-cancelar">Cancelar</Link>
      </aside>
    </div>
  );
}
