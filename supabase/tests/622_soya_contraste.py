#!/usr/bin/env python3
"""Contraste independiente del reparto de soya por silo (PR del origen de la soya).

Inventa turnos al azar, calcula aparte lo que debe salir de cada lote con las reglas de Gerencia y lo compara con la base.
No reutiliza ninguna función del sistema para el resultado esperado. Datos inventados; todo se deshace al final.
Uso: PGHOST=… python3 supabase/tests/622_soya_contraste.py BASE [casos] [semilla]
"""
import json, os, random, subprocess, sys
base, n, semilla = sys.argv[1], int((sys.argv + ['', '120'])[2]) if len(sys.argv) > 2 else 120, int(sys.argv[3]) if len(sys.argv) > 3 else 25122026
rnd = random.Random(semilla)
aqui = os.path.dirname(os.path.abspath(__file__))
DUR = 720  # minutos del turno: de hace 12 horas a ahora
SILOS = ['Q-S1', 'Q-S2', 'Q-S3', 'Q-S4']  # Q-S2 guarda soya de leche

def resta(tramo, cortes):
    partes = [tramo]
    for a, b in cortes:
        nuevas = []
        for x, y in partes:
            if b <= x or a >= y: nuevas.append((x, y)); continue
            if a > x: nuevas.append((x, a))
            if b < y: nuevas.append((b, y))
        partes = nuevas
    return partes

def largo(partes, a=0, b=DUR): return sum(max(0, min(y, b) - max(x, a)) for x, y in partes)

def caso(i):
    ext = []
    for _ in 'AB':
        reloj = rnd.random() < .7
        a, b = (rnd.randrange(0, 200, 5), rnd.randrange(420, DUR + 1, 5)) if reloj else (0, DUR)
        ext.append(dict(reloj=reloj, a=a, b=b))
    paradas = []
    for _ in range(rnd.choice([0, 0, 1, 2])):
        p = rnd.randrange(60, 600, 5); paradas.append((rnd.choice([0, 1, None]), p, p + rnd.randrange(10, 100, 5)))
    for k, e in enumerate(ext):
        e['marcha'] = resta((e['a'], e['b']), [(p, q) for eq, p, q in paradas if eq in (None, k)])
        e['h'] = round(rnd.choice([1, 1, .9]) * largo(e['marcha']) / 60 - .005, 2)
        if rnd.random() < .06: e['h'] = 0
    cortes = sorted(rnd.sample(range(30, DUR - 30, 5), rnd.choice([0, 0, 1, 1, 2, 3])))
    ini = 0 if rnd.random() < .85 else rnd.randrange(5, 25)
    tramos, prev = [], None
    for x, y in zip([ini] + cortes, cortes + [DUR]):
        s = rnd.choice([z for z in SILOS if z != prev] if rnd.random() < .85 else ['Q-S2']) if prev != 'Q-S2' else rnd.choice(['Q-S1', 'Q-S3', 'Q-S4'])
        if s == prev: s = 'Q-S1' if prev != 'Q-S1' else 'Q-S4'
        tramos.append((s, x, y)); prev = s
    lotes = []
    for s in SILOS:
        for k in range(rnd.choice([0, 1, 2, 3, 4])):
            tarde = rnd.random()
            m = rnd.randrange(-20000, -DUR - 1) if tarde < .6 else rnd.randrange(-DUR + 3, 0) if tarde < .9 else rnd.randrange(5, 60)
            lotes.append(dict(c=f'C{i}-{s[-2:]}-{k}', s=s, min=m, kg=round(rnd.choice([rnd.uniform(.1, 900), rnd.uniform(500, 6000), 30000]), 1),
                              e=rnd.choice(['liberado'] * 8 + ['en_analisis', 'retenido'])))
    return dict(ext=ext, paradas=paradas, tramos=tramos, lotes=lotes, ingr=rnd.choice([0, 0, 850.5]))

def esperado(c, total):
    """Reglas: cada extrusora reparte sus kilos parejo en su marcha; cada silo entrega solo lo liberado y ya recibido, del más antiguo al más nuevo."""
    def peso(a, b): return sum(e['h'] * 1000 * largo(e['marcha'], a, b) / largo(e['marcha']) for e in c['ext'] if largo(e['marcha']))
    W = peso(0, DUR); queda = {l['c']: l['kg'] for l in c['lotes']}; sale = {}; falta = 0.0; sin = 0.0
    if not W: return sale, falta, total
    for s, a, b in c['tramos']:
        kg = pend = total * peso(a, b) / W
        if s != 'Q-S2':
            for l in sorted((l for l in c['lotes'] if l['s'] == s and l['e'] == 'liberado'), key=lambda l: l['min']):
                entro = l['min'] + DUR
                if entro >= b: continue
                if entro > a: pend = min(pend, total * peso(entro, b) / W)
                t = max(0, min(pend, queda[l['c']])); pend -= t; queda[l['c']] -= t; kg -= t
                if t: sale[l['c']] = sale.get(l['c'], 0) + t
        falta += kg
    if c['tramos'][0][1] > 0: sin = total * peso(0, c['tramos'][0][1]) / W
    return sale, falta, sin

casos = [caso(i) for i in range(n)]
q = [subprocess.run(['sed', '/^-- ═════ 1\\. /,$d', f'{aqui}/613_revision_turno_hise.sql'], capture_output=True, text=True, check=True).stdout, r"""
reset role;
insert into public.productos (nombre, tipo_material, prefijo_lote) values ('Soya leche 622', 'materia_prima', 'QL') returning id as leche \gset
insert into public.silos (codigo, tipo) select x, (select tipo from public.silos limit 1) from unnest(array['Q-S2','Q-S3','Q-S4']) x;
create function pg_temp.lote(c text, s text, m int, k numeric, e text, p uuid) returns void language sql security definer as $$
  insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen, clase, kg_producidos, silo_id, creado_en)
  select p, c, ((now() + make_interval(mins => m)) at time zone 'America/La_Paz')::date, 'granel', e, 'recepcion', 'materia_prima', k, (select id from public.silos where codigo = s), now() + make_interval(mins => m);
  insert into public.movimientos_lote (lote_id, tipo, kg) select id, 'recepcion', kg_producidos from public.lotes_producidos where codigo = c and saldo_kg = 0; $$;
create function pg_temp.lado(t uuid) returns jsonb language sql security definer as $$ select jsonb_build_object(
  'real', (select coalesce(jsonb_object_agg(codigo, kg), '{}') from (select l.codigo, -sum(m.kg) as kg from public.eventos_turno e join public.movimientos_lote m on m.evento_turno_id = e.id join public.lotes_producidos l on l.id = m.lote_id
             where e.turno_id = t and l.clase = 'materia_prima' group by 1 having sum(m.kg) <> 0) z),
  'negativos', (select count(*) from public.lotes_producidos where saldo_kg < 0),
  'incidencias', (select coalesce(sum(kg), 0) from public.soya_incidencias where turno_id = t and cerrada_en is null),
  'harina', (select coalesce(sum(kg), 0) from public.eventos_turno where turno_id = t and tipo = 'llenado' and anulado_en is null),
  'n', (select count(*) from public.eventos_turno where turno_id = t)) $$;
grant execute on all functions in schema pg_temp to authenticated;
set session_replication_role = replica;
update public.lotes_producidos set silo_id = null where codigo like 'QS-613%' or codigo like 'QP-613%';
update public.lineas_planta set his_ext_registro_desde = null, silos_materia_prima = (select array_agg(id) from public.silos where codigo in ('Q-S1', 'Q-S3', 'Q-S4')) where id = :'lin';
set session_replication_role = origin;
insert into public.linea_origen_soya (linea_id, desde, activo, silos, motivo, por) values (:'lin', now() - interval '3 days', true, (select silos_materia_prima from public.lineas_planta where id = :'lin'), 'Contraste', :'adm');
"""]
for i, c in enumerate(casos):
    f = lambda m: f"now() - interval '{DUR} minutes' + interval '{m} minutes'"
    q.append(f"savepoint c;\nselect pg_temp.turno(12, 'cerrado', :'lin', :'pl', :'jefe', :'tab', :'eqa', :'eqb') as x \\gset\nset session_replication_role = replica;\n")
    for k, e in enumerate(c['ext']):
        q.append(f"update public.horas_efectivas_turno set horas = {e['h']}, arranque = {f(e['a']) if e['reloj'] else 'null'}, parada = {f(e['b']) if e['reloj'] else 'null'} where turno_id = :'x' and equipo_id = :'eq{'ab'[k]}';\n")
    for eq, a, b in c['paradas']:
        q.append(f"insert into public.eventos_turno (turno_id, uid, tipo, parada_tipo, motivo_id, equipo_id, parada_inicio, parada_fin, minutos) values (:'x', gen_random_uuid(), 'parada', 'no_planificada', (select id from public.motivos_planta where tipo = 'parada' limit 1), {'null' if eq is None else ':' + chr(39) + 'eq' + 'ab'[eq] + chr(39)}, {f(a)}, {f(b)}, {b - a});\n")
    for j, (s, a, b) in enumerate(c['tramos']):
        fin = 'null' if j == len(c['tramos']) - 1 else f(b)
        q.append(f"insert into public.turno_silos_soya (turno_id, silo_id, desde, hasta, uid, motivo) select :'x', id, {f(a)}, {fin}, gen_random_uuid(), 'inicio' from public.silos where codigo = '{s}';\n")
    if c['ingr']: q.append(f"insert into public.eventos_turno (turno_id, uid, tipo, clase, silo_id, kg) values (:'x', gen_random_uuid(), 'consumo', 'aditivo', :'g1', {c['ingr']});\n")
    q.append("set session_replication_role = origin;\n")
    for l in c['lotes']: q.append(f"select pg_temp.lote('{l['c']}', '{l['s']}', {l['min']}, {l['kg']}, '{l['e']}', {':' + chr(39) + ('leche' if l['s'] == 'Q-S2' else 'soya') + chr(39)}) \\gset\n")
    q.append("select '@' || jsonb_build_object('e', public.calcular_estimado_turno(:'x'), 'r', public.soya_reparto_turno(:'x'))::text;\nselect pg_temp.asentar(:'x') \\gset z_\nselect '@' || pg_temp.lado(:'x')::text;\nselect pg_temp.asentar(:'x') \\gset z_\nselect '@' || pg_temp.lado(:'x')::text;\nrollback to savepoint c;\n")
q.append('rollback;\n')
r = subprocess.run(['psql', '-X', '-q', '-v', 'ON_ERROR_STOP=1', '-d', base], input=''.join(q), capture_output=True, text=True)
out = [json.loads(x.strip()[1:]) for x in r.stdout.splitlines() if x.strip().startswith('@')]
if r.returncode or len(out) != 3 * n: sys.exit(f'FALLÓ: la base respondió {len(out)} de {3 * n}\n{r.stderr[-1500:]}')
mal, cuenta = [], dict(cambios=0, incidencia=0, camion=0, leche=0)
for i, c in enumerate(casos):
    a, b1, b2 = out[3 * i:3 * i + 3]; e, d = a['e'], a['r']
    prod = sum(x['h'] for x in c['ext']) * 1000 * .85; total = max(0, (round(prod, 1) - c['ingr']) / .97)
    def exige(x, t):
        if not x: mal.append(f'caso {i}: {t}')
    exige(abs(float(e['total_kg']) - prod) < .06 and abs(float(d['total_kg']) - total) < .11, f"producción o fórmula: {e['total_kg']} / {d['total_kg']} contra {prod:.1f} / {total:.1f}")
    total = float(d['total_kg']); sale, falta, sin = esperado(c, total) if total else ({}, 0, 0)
    dado = {}
    for t in d['tramos']:
        for l in t['lotes']: dado[l['lote']] = dado.get(l['lote'], 0) + float(l['kg'])
    exige(all(abs(dado.get(k, 0) - sale.get(k, 0)) < .35 for k in set(dado) | set(sale)), f'lotes {dado} contra {sale}')
    exige(abs(float(d['falta_kg']) - falta) < .6 and abs(float(d['sin_silo_kg']) - sin) < .35, f"faltante {d['falta_kg']} / {d['sin_silo_kg']} contra {falta:.1f} / {sin:.1f}")
    exige(abs(sum(dado.values()) + float(d['falta_kg']) + float(d['sin_silo_kg']) - total) < .001, 'la masa no cierra')
    lot = {l['c']: l for l in c['lotes']}
    exige(all(lot[k]['e'] == 'liberado' and lot[k]['s'] != 'Q-S2' and lot[k]['min'] < 0 and dado[k] <= lot[k]['kg'] + 1e-6 and lot[k]['s'] in {t[0] for t in c['tramos']} for k in dado), 'usó un lote que no podía')
    if float(b1['harina']) > 0:
        exige({k: float(v) for k, v in b1['real'].items()} == {k: round(v, 1) for k, v in dado.items()}, 'lo descontado no es lo simulado')
        exige(abs(float(b1['incidencias']) - float(d['falta_kg'])) < .001, 'la incidencia no coincide con lo que faltó')
    exige(b1['negativos'] == 0 and b1 == b2, 'saldo negativo, o recalcular dos veces cambió algo')
    cuenta['cambios'] += len(c['tramos']) > 1; cuenta['incidencia'] += float(d['falta_kg']) > 0; cuenta['leche'] += any(t[0] == 'Q-S2' for t in c['tramos']); cuenta['camion'] += any(-DUR < lot[k]['min'] for k in dado)
if mal: sys.exit('FALLÓ:\n' + '\n'.join(mal[:12]) + f'\n{len(mal)} diferencias')
print(f"ok - {n} turnos inventados coinciden con el cálculo aparte: {cuenta['cambios']} con cambio de silo, {cuenta['incidencia']} con incidencia, {cuenta['camion']} con un camión llegado en el turno y {cuenta['leche']} que intentaron la soya de leche")
