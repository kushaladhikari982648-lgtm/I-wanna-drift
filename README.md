<p align="center">
  <img src="assets/logo.png" alt="I Wanna Drift Logo" width="220" />
</p>

<h1 align="center">I Wanna Drift</h1>
<p align="center">
  <strong>Ultra-Lightweight Low-Poly Mobile Drift Game Built in Zig</strong><br/>
  FR-Legends-inspired cel-shaded low-poly style · Realistic 240 Hz Pacejka drift physics · Native Android OpenGL ES 2.0 APK + WebGL Preview
</p>

<p align="center">
  <a href="https://github.com/kushaladhikari982648-lgtm/I-wanna-drift/releases/latest">
    <strong>Download Signed Android APK (GitHub Releases)</strong>
  </a>
</p>

---

## Why Zig for Low-End Mobiles?

**Zig** is one of the most effective, optimized, and underrated systems programming languages for mobile game engines:
- **Zero garbage collector & zero runtime heap allocations** inside the entire game/physics/render loop — eliminates GC stutter on budget 1–2 GB RAM Android phones.
- **Direct native ARM machine code** compiled for both 64-bit (`arm64-v8a`) and 32-bit budget devices (`armeabi-v7a` Cortex-A7/NEON), plus `x86_64` and WebAssembly (`wasm32-freestanding`) from the exact same core codebase.
- **Tiny footprint**: Pure native Android `NativeActivity` + OpenGL ES 2.0 + OpenSL ES procedural engine/tire synth — **under 1 MB APK** with zero Java/WebView/Unity runtime bloat and instant cold startup.

---

## Cars (2 Original-Named JDM Drift Icons)

Strictly two cars, renamed cleanly to avoid any copyright issues, each with bespoke low-poly 3D geometry and distinct physics tuning:

| Car | Chassis Style | Engine | Gearbox | Power | Weight | Max Lock |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| **Kuroda S15 Vipera** | Sleek widebody late-90s coupe, cyan/crimson livery, tall GT wing | `KR20-DET 2.0T` | **6-Speed** Close-Ratio | 420 HP | 1230 kg | 62° |
| **Kuroda S13 Kaze** | Classic boxy 90s notchback, two-tone jade/gunmetal livery, ducktail lip | `KR18-DET 1.9T` | **5-Speed** Street/Drift | 375 HP | 1115 kg | 64° |

---

## Realistic Drifting Physics (`src/core/physics.zig`)

Running at a deterministic **240 Hz fixed substep** (4 substeps per 60 FPS frame):
- **4-Wheel Vertical Weight Transfer**: Real longitudinal load shift under braking/throttle (enabling authentic trail-braking entries) and lateral roll transfer driving live 3D suspension pitch & body roll.
- **Pacejka Magic Formula Tires + Combined-Slip Friction Ellipse**: Distinct grippy front semi-slick vs. progressive rear drift compound — heavy throttle wheelspin or hydraulic handbrake lock smoothly reduces available rear lateral grip so you balance 25°–60° slides naturally with throttle modulation.
- **60°–62° Drift Knuckle & Caster Self-Aligning Torque**: Slip-aware turn-in angle prevents terminal front understeer, while realistic pneumatic-trail self-steer naturally counter-steers toward the velocity vector during slides.
- **Turbo Spool, 2-Way Drift LSD & Rev-Limiter**: Real gear ratios, final drive, turbo boost build, clutch-kick wheelspin, rev-limiter fuel-cut bounce, and exhaust backfire pops on downshifts and high-boost liftoff.
- **Live Automatic ↔ Manual Transmission Switching**:
  - **AUTO**: Drift-aware automatic gearbox that holds your gear during active slides (`> 14°`) instead of prematurely upshifting mid-corner.
  - **MANUAL**: Dedicated `+` (Upshift) and `-` (Downshift) paddles (`R / N / 1–6`) with heel-toe rev-matching blips.

---

## Controls

### Mobile Touch Controls (Multi-Touch Native Android & Mobile Web)
- **Steering (Bottom-Left)**: Switch live between **Interactive Virtual Steering Wheel** (with rotating red alignment marker) and **Left / Right (`<` / `>`) Touch Buttons** via `STR:WHEEL / STR:BTNS`.
- **Pedals (Bottom-Right)**: **GAS** pedal, **BRK** (Brake / Reverse) pedal, and crimson **E-BRK** (Hydraulic Handbrake) lever.
- **Gearbox**: Tap **`GEAR:AUTO / GEAR:MANUAL`** anytime in Garage or while driving. In `MANUAL` mode, **`+ UP`** and **`- DN`** shift paddles appear right above the pedals.
- **Settings (`SETTINGS` in Garage / `SET` in HUD)**: Interactive sliders for **Steering Sensitivity (`0.40x`–`2.00x`)** and **Camera FOV (`45°`–`85°` with live 3D preview)**, **`EDIT CONTROLS LAYOUT`** (freely drag & resize every steering control, pedal, handbrake, and shift paddle anywhere on screen), plus quick `GEAR` / `STEER` toggles and `RESET`.
- **Quick HUD**: `CAM` (Drift Follow / Tight Chase / Hood Cam), `RESET`, `SET`, and `GARAGE`.

### Desktop Keyboard Controls (WebGL Preview)
- `W` / `Up`: Gas pedal · `S` / `Down`: Brake / Reverse
- `A` / `D` or `Left` / `Right`: Steer
- `Space`: Handbrake (`E-BRK`)
- `E` / `Shift`: Upshift (`+`) · `Q` / `Ctrl`: Downshift (`-`)
- `M`: Toggle `AUTO` / `MANUAL` · `V`: Toggle `WHEEL` / `BTNS` · `C`: Cycle Camera · `R`: Reset · `Esc`: Garage

---

## Project Structure

```text
├── assets/logo.png                 # Custom "I Wanna Drift" mock logo
├── src/
│   ├── core/
│   │   ├── math.zig                # Zero-alloc Vec2/Vec3/Mat4 math
│   │   ├── cars.zig                # Kuroda S15 Vipera & Kuroda S13 Kaze specs
│   │   ├── physics.zig             # 240 Hz Pacejka drift physics, touge gravity, gutter grip & Auto/Manual gearbox
│   │   ├── track.zig               # Mount Haruna Touge (4 sections, 3 checkpoints, 5 consecutive hairpins, Downhill/Uphill)
│   │   ├── mesh.zig                # Procedural FR-Legends low-poly 3D mesh generator (zero-overlap anti-flicker road strips)
│   │   ├── font.zig                # Embedded 5x7 pixel font
│   │   ├── input.zig               # Multi-touch HUD layout & input router
│   │   └── game.zig                # Garage, touge run timer, sector splits, drift combo scoring, smoke & skids
│   ├── render/
│   │   ├── gl_api.zig              # Unified OpenGL ES 2.0 (Android) / WebGL 1.0 (WASM) bindings
│   │   └── renderer.zig            # Cel-shaded low-poly 3D + live Haruna mini-map + batched 2D HUD renderer
│   ├── android_entry.zig           # Native Android C-ABI entry exports
│   └── wasm_entry.zig              # WebAssembly entry exports
├── android/
│   ├── AndroidManifest.xml         # NativeActivity (landscape, minSdk 21, targetSdk 34)
│   ├── jni/android_glue.c          # EGL/GLES2 + Multi-Touch + OpenSL ES procedural audio
│   ├── res/                        # Generated mipmap launcher icons + strings.xml
│   └── build_apk.sh                # Reproducible multi-ABI APK build + zipalign + apksigner
├── web/                            # Live WebGL + Web Audio preview host
└── .github/workflows/build-apk.yml # Automated CI build, test, signing & GitHub Release publish
```

---

## Building Locally

### Run Unit Tests & WebGL Build
```bash
zig test src/core/physics.zig
zig test src/core/mesh.zig
bash scripts/build_wasm.sh
node web/server.mjs
```

### Build Signed Android APK
Requires Zig `0.17.1` and Android SDK/NDK (`ANDROID_HOME`, `ANDROID_NDK_ROOT`):
```bash
bash android/build_apk.sh
# Outputs: dist/I-Wanna-Drift-v1.0.0.apk
```
