# Signalsmith (vendorizado)

Copia mínima de cabeceras para la transposición nativa de iOS. No editar a mano.

- signalsmith-stretch: https://github.com/Signalsmith-Audio/signalsmith-stretch @ 88061fd4eda56a2353c5d65c74aa3f4ccf76f9da (MIT)
- signalsmith-linear 0.6.6: https://github.com/Signalsmith-Audio/linear @ 7bb1c8f36794d6980080ce817c91f8da8fe56a66 (MIT)

Archivos: signalsmith-stretch.h, signalsmith-linear/{stft.h, fft.h, platform/fft-accelerate.h}.
Se compila con SIGNALSMITH_USE_ACCELERATE (FFT de Accelerate) desde Native/PulsoStretch.cpp.
