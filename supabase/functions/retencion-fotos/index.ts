// Función de Supabase «retencion-fotos» (app de choferes A0: política de rastreo v2).
//
// Borra del almacenamiento las fotos de la entrega que cumplieron el plazo de
// conservación (12 meses por defecto, clave retencion_fotos_meses de configuracion)
// y deja la fila marcada con fotos_borradas_en. La llama el trabajo mensual de pg_cron
// (ver migración 20270104000100_politica_v2.sql).
//
// No recibe parámetros ni datos del llamador: solo borra lo que la base dice que venció.
// No exige sesión, pero desde la Fase 0.4 exige la cabecera x-clave-tarea con la clave
// que pg_cron lee de Vault (migración 20270115000100_tareas_con_clave.sql).
//
// Desde la entrega A2 también borra las fotos de los avisos de demora (mismo plazo):
// fotos_demora_vencidas y marcar_fotos_demora_borradas (migración 20270106000100). Si esa
// migración aún no está aplicada, se salta sin error.
//
// Salida (JSON): { pruebas, demoras, archivos, errores }
import { createClient } from 'npm:@supabase/supabase-js@2.49.4';
import { manejar } from './manejador.ts';

Deno.serve((req) => manejar(req, { env: (k) => Deno.env.get(k), crearCliente: createClient }));
