import { Req } from '@/componentes/Obligatorio';

/** Jefe de turno y su PIN: la firma de la apertura y del cierre. */
export default function CamposFirma({ jefes, jefe }: { jefes: { id: string; nombre: string }[]; jefe?: string }) {
  return (
    <div className="pl-firma">
      <label>Jefe de turno <Req />
        <select name="jefe_id" required defaultValue={jefe ?? (jefes.length === 1 ? jefes[0]!.id : '')}>
          <option value="" disabled>— Elija su nombre —</option>
          {jefes.map((j) => <option key={j.id} value={j.id}>{j.nombre}</option>)}
        </select>
      </label>
      <label>PIN <Req />
        <input name="pin" type="password" inputMode="numeric" pattern="[0-9]{4,6}" minLength={4} maxLength={6} required
          autoComplete="off" placeholder="••••" className="pl-pin" />
      </label>
    </div>
  );
}
