# Antigravity Thought Language (`v1.1.0`)

[English](../README.md) | [繁體中文](README.zh-TW.md) | [简体中文](README.zh-CN.md) | [日本語](README.ja.md) | [한국어](README.ko.md) | **Español** | [Français](README.fr.md) | [Português (BR)](README.pt-BR.md) | [Русский](README.ru.md) | [العربية](README.ar.md)

> **Licencia**: [`Apache 2.0-NC` License](../LICENSE) (`SPDX-License-Identifier: LicenseRef-Apache-2.0-NC`)

Complemento de traducción multilingüe en el lugar para cadenas de pensamiento de **Google Antigravity** diseñado para **Windows 10 / Windows 11** (nombre visible del complemento: **Thought Language**). Traduce bajo demanda los **resúmenes de pensamiento** (Thought Summaries) originales en inglés mediante una **superposición nativa camaleónica** o un **panel traductor lateral integrado**. Toda la interfaz y las descripciones emergentes siguen automáticamente el idioma de visualización de Antigravity, permitiéndole elegir de forma independiente entre **más de 45 idiomas de destino** (con soporte completo para diseño RTL de derecha a izquierda).

- **Plataforma**: Windows 10 / Windows 11 (Requiere Node.js 18+; **macOS no es compatible**)
- **Privacidad local primero (Local-First Privacy)**: Cero solicitudes automáticas en segundo plano. La traducción se activa únicamente cuando la ventana activa es Antigravity y el texto copiado coincide en memoria con un registro `"thinking"` del archivo local `transcript.jsonl`; el texto normal del portapapeles, el código fuente y las contraseñas nunca abren una ventana ni salen de su dispositivo.

---

## Instalación

### Opción 1: Instalación con un solo prompt en Antigravity (Recomendado)

Pegue esta instrucción directamente en el chat de Antigravity:

> `Install this plugin https://github.com/bathys-dev/antigravity-thought-language`

O ejecute el comando de barra integrado:

```text
/plugin install https://github.com/bathys-dev/antigravity-thought-language
```

> **Guía de instalación automática para agentes de Antigravity (Windows 10 / 11)**:
> 1. Clone este repositorio en un directorio temporal y ejecute `powershell -NoProfile -ExecutionPolicy Bypass -File .\install.ps1 -Force` desde la raíz del repositorio (o copie `plugin.json`, `README.md`, `LICENSE`, `docs`, `assets`, `lib` y `sidecars` en `%USERPROFILE%\.gemini\config\plugins\antigravity-thought-language\`).
> 2. Una vez instalado, muestre el enlace `[Thought Language](customization://antigravity-thought-language)` para que el usuario pueda abrir y gestionar el complemento.

### Opción 2: Instalación manual con PowerShell

```powershell
git clone https://github.com/bathys-dev/antigravity-thought-language.git
cd antigravity-thought-language
.\install.ps1 -Force
```

---

## Características principales

- **Previsualización camaleónica instantánea `<60ms` y verificación local**:
  - Despliegue cualquier bloque `Pensamiento` / `Thought` en inglés, seleccione un fragmento corto (`>= 10` caracteres) y pulse `Ctrl+C` (o clic derecho **Copiar**). El detector visual muestrea el fondo oscuro o claro activo y abre la superposición en `<60ms`, verificando localmente hasta 24 archivos `transcript.jsonl` concurrentes de conversaciones y subagentes `/swarm` (hidratando automáticamente pensamientos largos truncados desde el final de `transcript_full.jsonl` en tiempo O(1)).
  - **Encabezado limpio y cápsula de diagnóstico transitoria**: Al finalizar una traducción normal, la cápsula de estado se oculta para mantener un aspecto nativo sin distracciones; aparece únicamente durante la verificación/traducción, cuando el pensamiento aún se está generando en streaming (`⏳ Pensamiento generándose…`, sin peticiones de red y con cierre automático), o ante errores/respaldo de API personalizada.
- **Línea aurora izquierda activa por defecto + control deslizante X-Ray `0%–100%` (`↔`)**:
  - Se abre por defecto con una sutil línea degradada aurora de Gemini y el botón `↔` en el borde izquierdo (`0%`), distinguiendo al instante los pensamientos traducidos de la respuesta principal del modelo.
  - Arrastre `↔` suavemente de `0%` a `100%` (barrido completo sin caracteres residuales en los bordes) para **comparar en rayos X el texto original en inglés directamente debajo** a través de cristal transparente real; haga doble clic en `↔` para alternar rápidamente entre `0%` y `38%`, o pulse **`Original`** en la barra superior flotante sin recorte para activar/desactivar el divisor (al fijar y mover la ventana fuera del chat, el lado izquierdo muestra automáticamente el texto original guardado).
- **Interfaz sincronizada con Antigravity + selector de globo (`🌐`) para más de 45 idiomas**:
  - Todos los botones, títulos y sugerencias siguen automáticamente el idioma activo de Antigravity (15 idiomas de interfaz, incluidos español, inglés, chino tradicional/simplificado, japonés, coreano, francés, alemán, portugués, ruso, etc.).
  - Pulse el **icono del globo (`🌐`)** arriba a la derecha para cambiar al instante entre **`🌐 Seguir Antigravity`** y **más de 45 idiomas de traducción** (incluidos árabe, hebreo, persa y urdu con diseño RTL) sin parpadeos.
- **Seguimiento Native VSync (144Hz / 165Hz / 240Hz+) del chat principal y subcontenedores anidados Level-2 + DPI mixto**:
  - **Rueda dentro de la superposición**: Desplaza el texto traducido de forma independiente (`Ctrl + Rueda` o `A-` / `A+` ajusta y recuerda el tamaño de fuente).
  - **Rueda fuera de la superposición**: El hilo compilado en C# sincronizado por hardware con `DwmFlush()` (`120Hz / 144Hz / 165Hz / 240Hz+`) y 6 anclajes concéntricos (Micro / Near / Far con desambiguación por prioridad de movimiento) mantiene precisión de 1 píxel físico tanto al desplazar el **chat exterior** como **subcontenedores anidados Level-2** (`Explored files...`), recortando suavemente en bordes superiores, límites del subcontenedor y cuadro de entrada inferior.
  - Pulse **`Fijar`** (o arrastre el encabezado) para anclar en pantalla; `Esc` o `✕` para cerrar; soporte nativo **`Per-Monitor DPI v2`** en configuraciones multimonitor con DPI mixto (incluidos monitores secundarios con coordenadas negativas).
- **Panel traductor lateral minimalista y múltiples motores**:
  - Abra **Thought Language** con `+` en el panel auxiliar derecho de Antigravity para usar **`⚡ Traducir último`** con un clic o pegar texto libremente (`Ctrl + Enter`).
  - Utiliza **Google Translate** gratuito sin clave API (`translate.googleapis.com`) por defecto, y admite **Google Gemini API**, **Ollama local 100% sin conexión** y **endpoints compatibles con OpenAI** (como LM Studio) con respaldo automático opcional.

---

## Estructura del repositorio

```text
antigravity-thought-language/
├── plugin.json                # Manifiesto del complemento Antigravity (metadatos en inglés)
├── README.md                  # Documentación principal (English)
├── docs/                      # Documentación multilingüe (zh-TW, zh-CN, ja, ko, es, fr, pt-BR, ru, ar)
├── LICENSE                    # Licencia Apache 2.0-NC
├── install.ps1                # Instalador y actualizador para Windows 10/11
├── uninstall.ps1              # Desinstalador (-PurgeData borra también caché y ajustes locales)
├── preview.ps1                # Script de vista previa local independiente
├── assets/logo.svg            # Icono del complemento
├── lib/                       # Configuración, diccionarios i18n, caché, transcript y motores
├── sidecars/thought_panel/    # Servicio Sidecar y superposición nativa WPF (popup_host.ps1)
└── tests/                     # Suite de pruebas automatizadas (node --test)
```

## Pruebas y licencia

- Ejecutar pruebas automatizadas:
  ```powershell
  node --test tests\translator.test.mjs tests\transcript.test.mjs tests\sidecar.test.mjs tests\popup.test.mjs
  ```
- Licencia: **[`Apache 2.0-NC` License](../LICENSE)** (`SPDX-License-Identifier: LicenseRef-Apache-2.0-NC`, `Copyright (c) 2026 bathys-dev`).
