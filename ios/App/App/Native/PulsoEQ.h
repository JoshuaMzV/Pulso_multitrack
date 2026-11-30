// Puente C del EQ paramétrico compartido con la web (dsp/parametric_eq.hpp) para el motor de iOS.
// Los ajustes se publican desde el hilo principal y el hilo de audio los aplica al inicio de un bloque.
#ifndef PULSO_EQ_H
#define PULSO_EQ_H

#ifdef __cplusplus
extern "C" {
#endif

typedef struct PulsoEQ PulsoEQ;

/// Crea un EQ (no llamar desde el hilo de audio: reserva memoria)
PulsoEQ *pulso_eq_create(double sampleRate);
void pulso_eq_destroy(PulsoEQ *eq);

/// Publica la configuración completa (hilo principal). `shape`: 0 = shelf graves, 1 = campana, 2 = shelf agudos.
void pulso_eq_set(PulsoEQ *eq, const double *frequency, const double *gainDb, const double *q,
                  const int *shape, int bandCount, double outputDb, int bypass);

/// Hilo de audio: aplica lo pendiente y devuelve 1 si este bloque necesita procesarse
/// (EQ activo o terminando su fundido de bypass); 0 = pasar la señal sin tocar.
int pulso_eq_begin(PulsoEQ *eq);

/// Hilo de audio: procesa en el sitio (planar; `right` puede ser NULL para mono). Sin reservas de memoria.
void pulso_eq_process(PulsoEQ *eq, float *left, float *right, int frames);

#ifdef __cplusplus
}
#endif

#endif
