'use client';
import { useState } from 'react';
import { useRouter } from 'next/navigation';
import { leerMonto, type Moneda } from '@/lib/tesoreria';
import { MEDIO_PAGO_CXP, type MedioPago } from '@/lib/cxp';
import { registrarFondo } from './acciones';

export interface OpcionTercero { id: string; nombre: string; atrasado: string | null }
export interface OpcionCentro { id: string; codigo: string; nombre: string }
export interface OpcionCuenta { id: string; nombre: string; moneda: Moneda; clase: 'banco' | 'caja' }
type Estado = { tipo: 'ok' | 'error'; texto: string } | null;

const masDias = (iso: string, d: number) => {
  const f = new Date(`${iso}T12:00:00`);
  f.setDate(f.getDate() + d);
  return f.toISOString().slice(0, 10);
};

/** E6b · Entregar un fondo por rendir (diseño «E6 fondos por rendir»): custodio, finalidad, plazo; lo aprueba otra persona. */
export default function EntregarFondo({ terceros, centros, cuentas, hoy }: {
  terceros: OpcionTercero[]; centros: OpcionCentro[]; cuentas: OpcionCuenta[]; hoy: string;
}) {
  const router = useRouter();
  const [tercero, setTercero] = useState('');
  const [finalidad, setFinalidad] = useState('');
  const [centro, setCentro] = useState('');
  const [cuenta, setCuenta] = useState('');
  const [medio, setMedio] = useState<MedioPago>('efectivo');
  const [fecha, setFecha] = useState(hoy);
  const [hasta, setHasta] = useState(masDias(hoy, 7));
  const [montoTxt, setMontoTxt] = useState('');
  const [referencia, setReferencia] = useState('');
  const [estado, setEstado] = useState<Estado>(null);
  const [ocupado, setOcupado] = useState(false);
  const cta = cuentas.find((c) => c.id === cuenta) ?? null;
  const ter = terceros.find((t) => t.id === tercero) ?? null;
  const valor = leerMonto(montoTxt);

  async function registrar() {
    setEstado(null);
    if (!ter) return setEstado({ tipo: 'error', texto: 'Elija a quién se entrega el fondo.' });
    if (ter.atrasado) return setEstado({ tipo: 'error', texto: `${ter.nombre} tiene el fondo ${ter.atrasado} atrasado: no se entrega otro hasta que lo rinda.` });
    if (finalidad.trim().length < 5) return setEstado({ tipo: 'error', texto: 'Escriba para qué es el fondo (al menos 5 letras).' });
    if (!cta) return setEstado({ tipo: 'error', texto: 'Elija de qué cuenta o caja sale.' });
    if (valor === null || valor <= 0) return setEstado({ tipo: 'error', texto: 'Escriba el monto del fondo.' });
    if (!hasta || hasta < fecha) return setEstado({ tipo: 'error', texto: 'El plazo para rendir no puede ser antes de la entrega.' });
    setOcupado(true);
    try {
      const r = await registrarFondo({
        tercero_id: ter.id, finalidad: finalidad.trim(), centro_id: centro || null, cuenta_id: cta.id, medio, fecha, rinde_hasta: hasta,
        monto: valor, referencia: referencia.trim() || null,
      });
      setEstado({ tipo: r.ok ? 'ok' : 'error', texto: r.mensaje ?? (r.ok ? 'Listo.' : 'No se pudo registrar.') });
      if (r.ok) { setTercero(''); setFinalidad(''); setMontoTxt(''); setReferencia(''); router.refresh(); }
    } finally {
      setOcupado(false);
    }
  }

  return (
    <section className="tarjeta teso-panel" aria-labelledby="titulo-nuevo-fondo">
      <h2 id="titulo-nuevo-fondo">Entregar fondo por rendir</h2>
      <p className="ayuda">Dinero que una persona lleva para gastos (viajes, repuestos, trámites) y luego rinde con comprobantes.</p>
      <div className="teso-form">
        <label>Custodio (quién lo recibe)
          <select value={tercero} onChange={(e) => setTercero(e.target.value)}>
            <option value="">Elija la persona…</option>
            {terceros.map((t) => <option key={t.id} value={t.id}>{t.nombre}{t.atrasado ? ` · atrasado ${t.atrasado}` : ''}</option>)}
          </select></label>
        {ter?.atrasado && <p className="mensaje-error">Tiene el fondo {ter.atrasado} atrasado: no se entrega otro hasta que lo rinda.</p>}
        <label>Para qué es<input value={finalidad} maxLength={300} onChange={(e) => setFinalidad(e.target.value)} placeholder="Ej.: Repuestos y combustible del viaje a Santa Cruz" /></label>
        <label>Centro de costo (opcional)
          <select value={centro} onChange={(e) => setCentro(e.target.value)}>
            <option value="">Sin centro</option>
            {centros.map((c) => <option key={c.id} value={c.id}>{c.codigo} · {c.nombre}</option>)}
          </select></label>
        <label>Sale de
          <select value={cuenta} onChange={(e) => { setCuenta(e.target.value); const c = cuentas.find((x) => x.id === e.target.value); if (c) setMedio(c.clase === 'caja' ? 'efectivo' : 'transferencia'); }}>
            <option value="">Elija la cuenta o caja…</option>
            {cuentas.map((c) => <option key={c.id} value={c.id}>{c.nombre}</option>)}
          </select></label>
        <label>Cómo
          <select value={medio} onChange={(e) => setMedio(e.target.value as MedioPago)}>
            {(Object.keys(MEDIO_PAGO_CXP) as MedioPago[]).map((m) => <option key={m} value={m}>{MEDIO_PAGO_CXP[m]}</option>)}
          </select></label>
        <label>Fecha de entrega<input type="date" value={fecha} onChange={(e) => setFecha(e.target.value)} /></label>
        <label>Rinde hasta<input type="date" value={hasta} min={fecha} onChange={(e) => setHasta(e.target.value)} /></label>
        <label>Monto{cta ? ` (${cta.moneda === 'USD' ? 'USD' : 'Bs'})` : ''}<input inputMode="decimal" value={montoTxt} onChange={(e) => setMontoTxt(e.target.value)} /></label>
        <label>Referencia (opcional)<input value={referencia} maxLength={120} onChange={(e) => setReferencia(e.target.value)} /></label>
      </div>
      <div className="anticipo-aviso">
        <strong>Lo aprueba otra persona</strong>
        <span>Administración o gerencia, no quien lo registra (dos personas desde el límite de doble aprobación). Recién aprobado sale el dinero y queda «Por revisar» en el libro. Si pasa el plazo sin rendir, no se le entrega otro fondo.</span>
      </div>
      {estado && <p className={estado.tipo === 'error' ? 'mensaje-error' : 'mensaje-ok'} role={estado.tipo === 'error' ? 'alert' : 'status'}>{estado.texto}</p>}
      <button type="button" className="boton" disabled={ocupado} onClick={registrar}>{ocupado ? 'Registrando…' : 'Registrar fondo'}</button>
    </section>
  );
}
