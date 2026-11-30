// Implementación del puente C sobre Signalsmith Stretch (MIT), con la FFT de Accelerate.
#define SIGNALSMITH_USE_ACCELERATE 1
#include "../Vendor/signalsmith/signalsmith-stretch.h"
#include "PulsoStretch.h"

#include <atomic>

struct PulsoStretch {
    signalsmith::stretch::SignalsmithStretch<float> engine;
    int channels = 2;

    // Cambio de tono pedido desde el hilo principal; el hilo de audio lo aplica al inicio de cada bloque
    std::atomic<float> targetSemitones{0.0f};
    float appliedSemitones = 1e9f;

    void applyPendingSettings() {
        const float semitones = targetSemitones.load(std::memory_order_relaxed);
        if (semitones != appliedSemitones) {
            // Transposición pura, como en la web: sin límite de tonalidad (desplazaba los armónicos agudos
            // y desafinaba) y sin corrección de formantes (sobre una mezcla detecta una nota falsa y
            // re-ecualiza todo el espectro, sonido de "bocina")
            engine.setTransposeSemitones(semitones);
            appliedSemitones = semitones;
        }
    }
};

extern "C" {

PulsoStretch *pulso_stretch_create(double sampleRate, int channels) {
    auto *stretch = new PulsoStretch();
    stretch->channels = channels < 1 ? 1 : channels;
    // Mismo preset que la versión web ("cheaper", con cómputo repartido para evitar picos de CPU)
    stretch->engine.presetCheaper(stretch->channels, static_cast<float>(sampleRate));
    stretch->engine.setFormantFactor(1.0f, false);
    stretch->applyPendingSettings();
    stretch->engine.reset();
    return stretch;
}

void pulso_stretch_destroy(PulsoStretch *stretch) {
    delete stretch;
}

int pulso_stretch_channels(const PulsoStretch *stretch) {
    return stretch ? stretch->channels : 0;
}

int pulso_stretch_latency(const PulsoStretch *stretch) {
    if (!stretch) return 0;
    return stretch->engine.inputLatency() + stretch->engine.outputLatency();
}

void pulso_stretch_set_semitones(PulsoStretch *stretch, float semitones) {
    if (stretch) stretch->targetSemitones.store(semitones, std::memory_order_relaxed);
}

void pulso_stretch_output_seek(PulsoStretch *stretch, const float *const *inputs, int frames) {
    if (!stretch || !inputs || frames <= 0) return;
    stretch->applyPendingSettings();
    stretch->engine.outputSeek(inputs, frames);
}

void pulso_stretch_process(PulsoStretch *stretch, const float *const *inputs, float *const *outputs, int frames) {
    if (!stretch || !inputs || !outputs || frames <= 0) return;
    stretch->applyPendingSettings();
    stretch->engine.process(inputs, frames, outputs, frames);
}

} // extern "C"
