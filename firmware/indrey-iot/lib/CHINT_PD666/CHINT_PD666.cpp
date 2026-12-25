#ifdef ARDUINO
#include "CHINT_PD666.h"

using namespace pd666;

namespace {
constexpr size_t MAX_RESP = largoRespuesta(BLOQUE_ELECTRICO_REGS);  // 93 bytes
}

bool ChintPD666::iniciar(BaseType_t nucleo, UBaseType_t prioridad, uint32_t pila) {
  if (tarea_) return true;
  mutex_ = xSemaphoreCreateMutex();
  if (!mutex_) return false;
  if (cfg_.de_re >= 0) {
    pinMode(cfg_.de_re, OUTPUT);
    digitalWrite(cfg_.de_re, LOW);  // recepción por defecto
  }
  abrirPuerto();
  return xTaskCreatePinnedToCore(tareaEntrada, "pd666", pila, this, prioridad, &tarea_, nucleo) == pdPASS;
}

void ChintPD666::abrirPuerto() {
  cfg_.puerto->end();
  cfg_.puerto->begin(cfg_.baudios, cfg_.formato, cfg_.rx, cfg_.tx);
  cfg_.puerto->setTimeout(cfg_.plazo_ms);
}

void ChintPD666::tareaEntrada(void *yo) { static_cast<ChintPD666 *>(yo)->tarea(); }

Pd666Estado ChintPD666::instantanea() {
  Pd666Estado copia;
  if (mutex_ && xSemaphoreTake(mutex_, pdMS_TO_TICKS(50)) == pdTRUE) {
    copia = est_;
    xSemaphoreGive(mutex_);
  }
  return copia;
}

bool ChintPD666::fresco(const Pd666Estado &e) const {
  return e.conectado && e.leido_ms != 0 && (millis() - e.leido_ms) < cfg_.fresco_ms;
}

void ChintPD666::anotar(Resultado r, uint8_t exc) {
  est_.ultimo = r;
  if (r == Resultado::Ok) return;
  est_.lecturas_mal++;
  if (r == Resultado::CrcMalo) est_.crc_malos++;
  if (r == Resultado::SinRespuesta) est_.sin_respuesta++;
  if (r == Resultado::Excepcion) {
    est_.excepciones++;
    est_.excepcion = exc;
  }
}

Resultado ChintPD666::transaccion(uint16_t registro, uint16_t cantidad, uint8_t *resp, const uint8_t **datos,
                                  uint8_t *exc) {
  HardwareSerial &p = *cfg_.puerto;
  uint8_t trama[8];
  armarLectura(cfg_.esclavo, registro, cantidad, trama);
  while (p.available()) p.read();  // descarta restos de una respuesta anterior
  if (cfg_.de_re >= 0) digitalWrite(cfg_.de_re, HIGH);
  p.write(trama, sizeof trama);
  p.flush();  // espera a que salga el último bit antes de soltar el bus
  if (cfg_.de_re >= 0) digitalWrite(cfg_.de_re, LOW);

  const size_t esperado = largoRespuesta(cantidad);
  size_t n = 0;
  uint32_t inicio = millis(), ultimo_byte = 0;
  // Silencio entre caracteres para cortar la trama: 3,5 caracteres a 9600 8N2 ≈ 4 ms; se usa 5 ms.
  const uint32_t silencio_ms = 5;
  while (millis() - inicio < cfg_.plazo_ms) {
    while (p.available() && n < MAX_RESP) {
      resp[n++] = uint8_t(p.read());
      ultimo_byte = millis();
    }
    if (n >= esperado) break;
    if (n >= 5 && (resp[1] & 0x80)) break;  // excepción: 5 bytes
    if (n > 0 && millis() - ultimo_byte > silencio_ms) break;
    vTaskDelay(1);
  }
  return revisarRespuesta(resp, n, cfg_.esclavo, cantidad, datos, exc);
}

Resultado ChintPD666::leer(uint16_t registro, uint16_t cantidad, uint8_t *resp, const uint8_t **datos, uint8_t *exc) {
  Resultado r = Resultado::SinRespuesta;
  for (uint8_t i = 0; i <= cfg_.reintentos; i++) {
    r = transaccion(registro, cantidad, resp, datos, exc);
    if (r == Resultado::Ok || r == Resultado::Excepcion) return r;  // una excepción no mejora reintentando
    vTaskDelay(pdMS_TO_TICKS(20));
  }
  return r;
}

void ChintPD666::tarea() {
  uint8_t resp[MAX_RESP];
  const uint8_t *datos = nullptr;
  uint8_t exc = 0;
  Relaciones rel;
  uint32_t rel_ms = 0, energia_ms = 0, sin_com_desde = 0;
  uint8_t fallas = 0;
  Valor energia;

  for (;;) {
    uint32_t t0 = millis();

    // 1. Relaciones TC/TP: al inicio, cada minuto y siempre que no haya unas válidas.
    if (!rel.valida || t0 - rel_ms >= cfg_.relaciones_ms) {
      Resultado r = leer(REG_IRAT, 2, resp, &datos, &exc);
      if (r == Resultado::Ok) {
        rel = validarRelaciones(entero16(datos), entero16(datos + 2));
        rel_ms = t0;
      }
      xSemaphoreTake(mutex_, portMAX_DELAY);
      anotar(r, exc);
      est_.rel = rel;
      xSemaphoreGive(mutex_);
    }

    // 2. Bloque eléctrico + frecuencia (+ energía cada energia_ms).
    Mediciones med;
    Resultado r = rel.valida ? leer(REG_UAB, BLOQUE_ELECTRICO_REGS, resp, &datos, &exc) : est_.ultimo;
    bool ok = rel.valida && r == Resultado::Ok;
    if (ok) {
      Crudos c;
      leerBloqueElectrico(datos, &c);
      convertir(c, rel, &med);
      Resultado rf = leer(REG_FREQ, 2, resp, &datos, &exc);
      if (rf == Resultado::Ok) convertirFrecuencia(flotanteABCD(datos), &med);
      if (energia_ms == 0 || t0 - energia_ms >= cfg_.energia_ms) {
        Resultado re = leer(REG_IMPEP, 2, resp, &datos, &exc);
        Mediciones tmp;
        if (re == Resultado::Ok) {
          convertirEnergia(flotanteABCD(datos), rel, &tmp);
          energia = tmp.energia_kwh;
          energia_ms = t0;
        } else {
          energia = Valor();  // sin lectura nueva: no se repite la anterior como si fuera actual
        }
      }
      med.energia_kwh = energia;
    }

    xSemaphoreTake(mutex_, portMAX_DELAY);
    if (rel.valida) anotar(r, exc);
    if (ok) {
      est_.med = med;
      est_.conectado = true;
      est_.leido_ms = millis();
      est_.lecturas_ok++;
      fallas = 0;
      sin_com_desde = 0;
    } else if (++fallas >= cfg_.fallas_desconectado) {
      est_.conectado = false;
      est_.med = Mediciones();  // sin datos: nada viejo queda publicable
      if (!sin_com_desde) sin_com_desde = t0;
    }
    xSemaphoreGive(mutex_);

    // 3. Reconexión: sin comunicación por mucho tiempo, se reabre el puerto y se vuelven a leer las relaciones.
    if (sin_com_desde && t0 - sin_com_desde >= cfg_.reinicio_puerto_ms) {
      abrirPuerto();
      rel = Relaciones();
      sin_com_desde = t0;
      xSemaphoreTake(mutex_, portMAX_DELAY);
      est_.reaperturas++;
      xSemaphoreGive(mutex_);
    }

    uint32_t periodo = est_.conectado ? cfg_.ciclo_ms : cfg_.espera_desconectado_ms;
    uint32_t usado = millis() - t0;
    vTaskDelay(pdMS_TO_TICKS(usado < periodo ? periodo - usado : 10));
  }
}

size_t ChintPD666::fragmentoTelemetria(char *buf, size_t n) {
  Pd666Estado e = instantanea();
  return pd666::fragmentoTelemetria(e.med, fresco(e), textoResultado(e.ultimo), buf, n);
}

void ChintPD666::imprimir(Print &s) {
  Pd666Estado e = instantanea();
  auto v = [&s](const char *nombre, const Valor &x, const char *unidad, int dec) {
    s.print(nombre);
    s.print('=');
    if (x.ok) s.print(x.v, dec); else s.print("—");
    s.print(unidad);
    s.print("  ");
  };
  s.printf("[PD666] %s  IrAt=%d UrAt=%d (TC=%.0f TP=%.1f%s)  ok=%lu mal=%lu crc=%lu sinresp=%lu exc=%lu reab=%lu\n",
           fresco(e) ? "EN LINEA" : "SIN COMUNICACION", e.rel.irat, e.rel.urat, e.rel.ct, e.rel.vt,
           e.rel.valida ? "" : " NO VALIDAS", (unsigned long)e.lecturas_ok, (unsigned long)e.lecturas_mal,
           (unsigned long)e.crc_malos, (unsigned long)e.sin_respuesta, (unsigned long)e.excepciones,
           (unsigned long)e.reaperturas);
  if (!fresco(e)) {
    s.printf("        ultimo error: %s", textoResultado(e.ultimo));
    if (e.ultimo == Resultado::Excepcion) s.printf(" (codigo %u)", e.excepcion);
    s.println();
    return;
  }
  s.print("        ");
  v("Uab", e.med.uab, " V", 1); v("Ubc", e.med.ubc, " V", 1); v("Uca", e.med.uca, " V", 1);
  v("Uprom", e.med.u_prom, " V", 1);
  s.print("\n        ");
  v("Ia", e.med.ia, " A", 1); v("Ib", e.med.ib, " A", 1); v("Ic", e.med.ic, " A", 1);
  v("Iprom", e.med.i_prom, " A", 1);
  s.print("\n        ");
  v("P", e.med.p_kw, " kW", 2); v("Q", e.med.q_kvar, " kvar", 2); v("S", e.med.s_kva, " kVA", 2);
  v("FP", e.med.pf, "", 3); v("f", e.med.freq_hz, " Hz", 2); v("Ep", e.med.energia_kwh, " kWh", 2);
  if (e.med.p_negativa) s.print(" AVISO: potencia negativa, revisar sentido de los TC");
  s.println();
}
#endif
