<p align="center">
  <img src="doc/logo.png" alt="VRlizate" width="420"/>
</p>

# vrlizate

![Arquitectura de vrlizate](doc/overview.png)

Motor core 3D/VR Open Source en **Flutter y Dart** para crear experiencias inmersivas desde un smartphone común (modo **1D** portátil, **2D** visor + mando o **3D** Estación Faro) — sin Unity, sin Unreal y sin dependencias propietarias.

> Versión actual: **1.13.0**. Consulta [CHANGELOG.md](CHANGELOG.md) para las notas de versión y [ARCHITECTURE.md](ARCHITECTURE.md) para la arquitectura interna detallada.

---

## ¿Qué resuelve y cuándo usarlo?

- **Motor 3D/VR completo y desacoplado:** grafo de escena (`VrlizateScene`), mallas PBR, luces, sombras, animación esquelética + cinemática inversa de 2 huesos (`TwoBoneIK`), cargador glTF/GLB y efectos visuales.
- **Gestión segura del ciclo de vida VR (`VrSessionHost`):** pausa, reanuda y cierra sesiones limpiamente al navegar entre rutas Flutter o enviar la app a segundo plano.
- **Entrada espacial unificada (`VrInputArbiter`):** fusiona giroscopio 3DoF, puntero por mirada (*gaze dwell*), mando remoto 3DoF, gamepad y gestos de mano bajo una prioridad determinista (`remotePhone/touch > periféricos > gaze`).
- **Base modular para GPU estéreo:** úsalo solo para render 3D ligero por `CustomPaint` o combínalo con [`vrlizate_scene`](../vrlizate_scene/README.md) (Flutter GPU / `flutter_scene`) y [`vrlizate_widgets`](../vrlizate_widgets/README.md).

---

## Instalación

```yaml
dependencies:
  vrlizate: ^1.13.0
  vector_math: ^2.1.4
```

---

## Ejemplos de implementación

Además de los fragmentos siguientes, el paquete incluye una **app interactiva completa con 6 demos** (`Home`, `Grid`, `Physics`, `Space`, `Cinema` y `Radar`) en [example/lib/main.dart](example/lib/main.dart) (`cd example && flutter run`).

### 1. Escena 3D estéreo con PBR, seguimiento de cabeza y mirada (*Gaze Dwell*)

```dart
import 'dart:ui';
import 'package:vector_math/vector_math.dart';
import 'package:vrlizate/vrlizate.dart';

final engine = VREngine(
  scene: VrlizateScene(
    quality: VrlizateSceneQuality.standard,
    rayTracingMode: VrlizateRayTracingMode.hybridObjectSpace,
  ),
);

void setupExperience() {
  engine.cameraRig.position = Vector3(0, 1.6, 3);
  engine.scene.add(
    LitMeshNode(
      name: 'welcome-cube',
      geometry: CubeGeometry(size: 1.0),
      material: PBRMaterial(color: const Color(0xFF2E90FA), metallic: 0.7),
    ),
  );
  engine.scene.add(Light.directional());
  engine.enableHeadTracking();
  engine.enableGazePointer(dwellDuration: 1.5);
  engine.start();
}
```

### 2. Arbitraje de entrada unificada (mando remoto vs. gamepad vs. mirada)

```dart
final arbiter = VrInputArbiter();
// Prioridad determinista: el teléfono remoto o toque suprime la mirada (dwell)
// para evitar clics involuntarios mientras el usuario apunta con un mando.
final activeSource = arbiter.activeSource;
```

### 3. Ciclo de vida seguro entre pantallas con `VrSessionHost`

```dart
final sessionAdapter = VrEngineSessionAdapter(engine: engine);
// VrSessionHost garantiza que al salir de la vista VR o minimizar la app
// los sensores, timers y render loops se pausan y liberan sin fugas.
```

---

## Estructura del paquete y API principal

| Directorio | Contenido y clases clave |
| --- | --- |
| `lib/core/` | `VREngine`, `CameraRig`, `VrInputArbiter`, `TwoBoneIK`, `KabschHorizonAligner`, `MultiviewDltTriangulator`, `VrThermalGovernor`, `VrRemoteControllerSession`. |
| `lib/session/` | `VrSessionHost`, `VrSessionController`, `VrEngineSessionAdapter`. |
| `lib/scene/` | `VrlizateScene`, `LitMeshNode`, `PBRMaterial`, `Light`, `HologramNode`, `VrAudioReactive360Engine`. |
| `lib/interaction/` | Raycast 3D, selección por mirada (*gaze*) y locomoción. |
| `lib/spatial_ui/` | Paneles, texto y botones espaciales del motor base. |
| `lib/animation/` | Clips, esqueletos, keyframes y *skinning* de personajes. |
| `lib/physics/` | Adaptadores entre el grafo de escena y `vrlizate_physics`. |
| `lib/effects/` & `lib/loaders/` | Distorsión de lente, niebla, bloom, viñeta y carga glTF/GLB. |

---

## Verificación

```bash
flutter pub get
flutter analyze
flutter test
cd example && flutter run
```

## Licencia

Apache License 2.0 — consulta [LICENSE](LICENSE) y [CONTRIBUTING.md](CONTRIBUTING.md).
