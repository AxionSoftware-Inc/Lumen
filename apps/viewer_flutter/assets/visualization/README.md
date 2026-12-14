# Bedroom visualization sample

`bedroom_interior.glb` is the Bedroom Interior model by Mint, released under
[CC0 1.0](https://creativecommons.org/publicdomain/zero/1.0/).
Source: https://mint.gg/free-3d-models/bedroom-interior

This is an AI-generated cutaway scene, supplied as a single mesh with embedded
textures. Its supplied dimensions are not a real-world room scale. On Android
the default preview loads this GLB directly with Filament gltfio, retaining its
embedded textures and PBR material. The separate BIM import path still reads
geometry only and does not preserve the original glTF textures.

## Apartment scenes

- `modern_apartment_interior.glb`: [Modern apartment interior by Katydid](https://sketchfab.com/3d-models/modern-apartment-interior-400c9069181a4342a7142433dfa3466e), [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/).
- `modern-apartment-4k.glb`: [Modern Apartment by Visthétique](https://sketchfab.com/3d-models/modern-apartment-1fbb649cd6624f2bb7b7d6e30c6533a5), [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). This 299 MB file is kept outside Git and placed in the Android app's external `files/models` directory for local testing.

The Android daylight environment is derived from [Cloud Layers by Poly Haven](https://polyhaven.com/a/cloud_layers), CC0. Filament cmgen 1.71.6 generated the prefiltered IBL and skybox KTX files from the 2K HDR source. The IBL source is partially desaturated to reduce outdoor color cast in indoor previews; the visible skybox retains the original colors.

## Lumen start screen

`lumen_pavilion.jpg` is an editorial cover generated with built-in ImageGen and encoded as JPEG for the app.

> Landscape 3:2 editorial architectural photograph for an architecture visualization software home screen, no text or logo. A striking contemporary one-story pavilion composed of ivory board-formed concrete rectangular volumes and a recessed warm illuminated glass living space, quiet reflecting basin in foreground, one mature olive tree on left and restrained landscaping, calm dusk muted slate blue sky, warm amber light reflected in water. Shot at eye level from outside, clean carefully framed lines, architecture fills center and right for a wide display crop. Photoreal natural materials, high-end architecture editorial photography, subtle contrast, no people or vehicles, no words, no watermark.
