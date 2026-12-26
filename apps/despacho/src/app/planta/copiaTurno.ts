'use client';
import { useEffect } from 'react';
import { CLAVE_COPIA, armarCopia, conTurno, leerCopia, type CopiaTurno } from '@/lib/copiaTurno';
import { permisoRecuperacion } from './accionesOperacion';
import { cuentaDeLaPantalla, dispositivo } from './cola';

const almacen = () => { try { return typeof window === 'undefined' ? null : window.localStorage; } catch { return null; } };
export const copiaGuardada = () => leerCopia(almacen());
export function borrarCopia() { try { almacen()?.removeItem(CLAVE_COPIA); } catch { /* sin almacenamiento no hay copia */ } }
/** Al entrar otra cuenta en el mismo equipo, la copia de la anterior se borra. */
export function soloDeLaCuenta(id: string | null) { const c = copiaGuardada(); if (c && c.cuenta !== id) borrarCopia(); }
function guardar(cuenta: string, turnoId: string, copia: CopiaTurno | null) {
  try { almacen()?.setItem(CLAVE_COPIA, JSON.stringify(conTurno(copiaGuardada(), cuenta, turnoId, copia, Date.now()))); } catch { /* sin espacio: el turno sigue, pero no se podrá recuperar sin señal */ }
}

/** Con señal y el turno abierto, mantiene al día la copia que permite recuperarlo. Si la base no da permiso, la quita. */
export function useCopiaDelTurno(x: Omit<Parameters<typeof armarCopia>[0], 'vence' | 'ahora'>, activo: boolean) {
  useEffect(() => {
    let vigente = true;
    void (async () => {
      const id = dispositivo();
      // La cuenta la fija la barra de la tableta al montarse, un instante después.
      await new Promise((r) => { window.setTimeout(r, 0); });
      const cuenta = cuentaDeLaPantalla()?.id;
      if (!id || !cuenta || !vigente || !navigator.onLine) return;
      if (!activo) { if (copiaGuardada()?.turnos.some((t) => t.turno_id === x.turno.id)) guardar(cuenta, x.turno.id, null); return; }
      const p = await permisoRecuperacion(x.turno.id, id).catch(() => null);
      if (!p || !vigente) return;
      guardar(cuenta, x.turno.id, p.activo && p.vence ? armarCopia({ ...x, vence: p.vence, ahora: new Date().toISOString() }) : null);
    })();
    return () => { vigente = false; };
    // La copia se renueva cuando la base devuelve datos nuevos del turno.
  }, [x.d, activo]); // eslint-disable-line react-hooks/exhaustive-deps
}
