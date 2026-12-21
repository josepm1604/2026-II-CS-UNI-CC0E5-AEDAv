# Ideas y Arquitecturas de Expansión: TUI Avanzada, Navegador Multimedia, API + Frontend Web y Mini-Base de Datos

Este documento recopila y estructura las distintas rutas para **expandir el proyecto más allá de [`containers/visual/Tui.cpp`](../containers/visual/Tui.cpp)**, reutilizando las estructuras de datos C++23 en [`containers/`](../containers/aliases.h), los *concepts* de visualización en [`containers/visual/visualization.h`](../containers/visual/visualization.h) y la serialización en [`containers/core/container_stream.h`](../containers/core/container_stream.h).

---

## Índice

1. [Paso 0 (clave arquitectónica): Desacoplar el núcleo de la interfaz](#1-paso-0-clave-arquitectónica-desacoplar-el-núcleo-de-la-interfaz)
2. [Expansión por el lado TUI (terminal avanzada)](#2-expansión-por-el-lado-tui-terminal-avanzada)
3. [Navegador y cliente multimedia TUI (para web y videos)](#3-navegador-y-cliente-multimedia-tui-para-web-y-videos)
4. [API HTTP / WebSocket + Frontend Web Interactivo (y WebAssembly)](#4-api-http--websocket--frontend-web-interactivo-y-webassembly)
5. [Mini-Base de Datos / Motor de Índices (tipo Redis-lite)](#5-mini-base-de-datos--motor-de-índices-tipo-redis-lite)
6. [Otros proyectos derivados (RPC/MCP, Python Bindings, GIS/Ruteo)](#6-otros-proyectos-derivados-rpcmcp-python-bindings-gisruteo)
7. [Matriz comparativa y hoja de ruta recomendada](#7-matriz-comparativa-y-hoja-de-ruta-recomendada)

---

## 1. Paso 0 (clave arquitectónica): Desacoplar el núcleo de la interfaz

Hoy [`containers/visual/Tui.cpp`](../containers/visual/Tui.cpp) ya contiene el embrión de un motor genérico dentro de `ContainerTab` (`name()`, `summary()`, `actions()`, `run(key, input) -> Msg`), pero está acoplado directamente al pintado sobre `Screen`.

El primer paso que habilita **casi todas** las expansiones de este documento es separar el proyecto en tres capas limpias:

```mermaid
flowchart TD
    C["containers/<br/>(Vector, Lists, AVL, B/B+Tree, RTree, Graph, Merkle, HashTable, Sheet)"]
    S["core/Engine + Serializers<br/>(Sesiones, Comandos, Eventos, JSON / DOT / SVG / VTK / Stream)"]
    TUI["TUI Avanzada<br/>(./main tui)"]
    API["API REST + WebSocket<br/>(./main serve)"]
    WEB["Frontend Web / WASM<br/>(Canvas, SVG, Editor)"]
    DB["Mini-DB / Servidor de Índices<br/>(./main db --port 6379)"]
    RPC["JSON-RPC / MCP / Python<br/>(./main rpc · import aedav)"]

    C --> S
    S --> TUI
    S --> API
    API --> WEB
    C -. "Emscripten (.wasm)" .-> WEB
    S --> DB
    S --> RPC
```

### Qué gana este desacoplamiento
- **Serialización genérica por *concepts*:** con los *concepts* que ya existen en [`visualization.h`](../containers/visual/visualization.h) (`TreeView`, `BinaryTreeView`, `MultiwayTreeView`, `TableView`, `LinearView`, `LinkedView`), una sola función `to_json(const TreeView&)` o `to_dot(const TreeView&)` serializa automáticamente `BinaryTree`, `AVL`, `MinHeap`, `MaxHeap`, `BTree`, `BPlusTree`, `RTree`, `MerkleTree` y `ExprTree`.
- **Comandos uniformes:** en vez de letras sueltas (`'a'`, `'d'`, `'p'`), cada contenedor expone operaciones tipadas (`insert`, `remove`, `find`, `range`, `nearest`, `shortest_path`, `set_cell`) que retornan un resultado estructurado + el nuevo estado (o *diff*).
- **Observador de eventos (*Event Sink*):** un callback opcional en las operaciones permite grabar pasos intermedios (rotaciones AVL, splits de B+Tree, nodos expandidos por A*) y reproducirlos tanto en la terminal como en el navegador.

---

## 2. Expansión por el lado TUI (terminal avanzada)

Sin salir de la terminal, `Tui.cpp` puede evolucionar de una demo interactiva a un **framework TUI completo de alto rendimiento** en C++ puro.

### 2.1 Rendimiento y concurrencia (clave para animaciones y video)
- **Doble buffer + *diffing* de celdas:** mantener `Screen m_prev` y `Screen m_curr`. En `flush()`, mover el cursor (`\033[y;xH`) y emitir solo las celdas cuyo glifo o estilo cambió. Reduce drásticamente el tráfico a stdout y elimina parpadeo.
- **Loop de eventos no bloqueante (`poll` / `epoll`):** reemplazar el `read()` bloqueante actual por `poll()` sobre `STDIN_FILENO` + un *pipe*/`eventfd` de notificaciones. Así la TUI puede animar a 30–60 FPS, recibir eventos de red o actualizar tareas en segundo plano mientras el usuario escribe.
- **Soporte de Mouse (ANSI SGR `\033[?1000h\033[?1006h`):**
  - Hacer clic en pestañas, botones de acciones y celdas de `Spreadsheet`.
  - Arrastrar o hacer *scroll* sobre árboles grandes, seleccionar vértices en `Graph` o dibujar rectángulos de búsqueda en `RTree`.

### 2.2 Funcionalidades nuevas sobre los contenedores actuales
- **Modo *Time-Travel* (Undo / Redo + paso a paso):** guardar historial de comandos o *snapshots* para rebobinar rotaciones de AVL, divisiones de páginas de B/B+Tree o la propagación de hashes en `MerkleTree`.
- **Persistencia en vivo:** atajos `[s]` guardar y `[o]` cargar usando [`container_stream.h`](../containers/core/container_stream.h) o JSON.
- **Panel de Benchmark en vivo:** insertar $N$ elementos (ej. 10 000 aleatorios o secuenciales) y mostrar en tiempo real latencia (µs), altura del árbol, factor de carga o memoria estimada, con gráficas de barras o líneas en Braille (`0x2800`) como las de `GraphTab`.
- **Exportación directa desde la TUI:** tecla `[x]` para exportar la estructura visible a `.dot` (Graphviz), `.svg`, `.json` o `.vtk` (conectando directo con [`view_vtk.py`](../view_vtk.py)).

---

## 3. Navegador y cliente multimedia TUI (para web y videos)

Construir un navegador web completo desde cero (motor HTML5 + CSS + JavaScript V8 + TLS + DRM) equivale a reescribir Chromium. Sin embargo, construir un **navegador/cliente TUI práctico para navegar contenido y ver videos dentro de la terminal** es totalmente viable separando el **renderizado en terminal** del **motor web o decodificador**.

### 3.1 Cómo se muestran imágenes y video en una terminal

| Método | Resolución / Calidad | Compatibilidad | Cómo funciona |
| :--- | :--- | :--- | :--- |
| **ASCII / Braille (`0x2800`)** | Baja (2×4 subpíxeles monocromo por celda) | Universal | Igual que `GraphTab` en `Tui.cpp`, bueno para gráficos vectoriales y siluetas. |
| **Half-blocks (`▀`) + TrueColor 24-bit** | Media (*pixel-art*, 2 píxeles verticales por celda) | Muy alta (casi toda terminal moderna) | Usa `\033[38;2;R;G;Bm` (píxel superior) y `\033[48;2;R;G;Bm` (píxel inferior) en el carácter `▀`. Encaja directo en `Screen`. |
| **Sixel** | Alta (píxeles reales, 256 colores por frame) | Media-alta (`foot`, `WezTerm`, `Konsole`, `mlterm`, Windows Terminal) | Secuencias DCS que transmiten mapas de bits comprimidos en franjas de 6 píxeles. |
| **Kitty Graphics Protocol** | **Nativa / HD (RGB/RGBA/PNG real, 30–60 FPS)** | `Kitty`, `Ghostty`, `WezTerm` | Secuencias APC (`\033_G...`) que colocan imágenes/frames reales en una región de la pantalla de terminal. |

> **Audio:** la terminal nunca reproduce audio; el programa C++ (o la librería embebida como `libmpv` / `SDL2` / `PipeWire`) reproduce la pista de audio y sincroniza el reloj (*PTS*) contra el hilo que pinta los frames.

### 3.2 Enfoque A: Cliente / Navegador Multimedia TUI (ideal para videos)
En lugar de renderizar páginas HTML arbitrarias, se construye una aplicación TUI orientada a explorar y reproducir video (estilo YouTube/Twitch/medios locales en terminal):

```mermaid
flowchart LR
    UI["TUI C++<br/>(Buscador, Lista, Cola,<br/>Controles, Barra de progreso)"]
    SRC["Fuente de contenido<br/>(yt-dlp --dump-json /<br/>Invidious API / RSS / Local)"]
    DEC["Motor multimedia<br/>(libmpv o FFmpeg libav)"]
    AUD["Audio<br/>(PipeWire / PulseAudio / ALSA)"]
    VID["Renderer Terminal<br/>(Kitty / Sixel / Half-block ▀)"]

    UI <--> SRC
    UI --> DEC
    DEC --> AUD
    DEC --> VID
    VID --> UI
```

- **Qué ofrece:** búsqueda, miniaturas renderizadas en la terminal, lista de reproducción, historial, subtítulos, salto temporal (`←/→`), pausa (`Espacio`), velocidad y calidad seleccionable.
- **Dónde entran tus estructuras de datos:**
  - `DoubleLinkedList`: historial atrás/adelante y cola de reproducción.
  - `HashTable`: caché de metadatos y miniaturas decodificadas (base para una caché LRU).
  - `BPlusTree`: índice local de videos/favoritos ordenados por fecha, título o duración.
- **Complejidad:** **Media.** Con `libmpv` (API C) o `ffmpeg` + `yt-dlp`, un prototipo funcional toma unos pocos cientos de líneas de C++.

### 3.3 Enfoque B: Navegador Web Real en TUI (arquitectura estilo *Browsh*)
Si el objetivo es abrir *cualquier* sitio web real con JavaScript, formularios y video HTML5:

```mermaid
flowchart LR
    TUI["TUI C++<br/>(Pestañas, URL bar,<br/>Teclado + Mouse SGR)"]
    CDP["Chrome DevTools Protocol<br/>(WebSocket JSON)"]
    CHR["Chromium / Firefox<br/>(Headless)"]

    TUI -- "Input (teclas, clics, scroll, URL)" --> CDP
    CDP --> CHR
    CHR -- "Screencast frames + DOM/Links" --> CDP
    CDP -- "Render (Kitty / Sixel / Half-block)" --> TUI
```

- **Dos modos complementarios:**
  1. **Modo Lectura / DOM:** extrae encabezados, párrafos, formularios y enlaces numerados (`[1]`, `[2]`, ...) con texto nítido (estilo `w3m`/`lynx`).
  2. **Modo Visual / Video:** renderiza el *viewport* capturado desde Chromium usando Kitty/Sixel/Half-blocks.
- **Limitaciones reales a tener en cuenta:**
  - **DRM (Widevine):** plataformas como Netflix o Disney+ bloquean reproducción en navegadores headless o sin módulos DRM certificados. YouTube, Vimeo, Twitch y streams abiertos sí funcionan.
  - **Legibilidad:** en modo half-block el texto pequeño es difícil de leer; combinar modo texto + modo visual resuelve el problema.
  - **Complejidad:** **Alta** (sincronización de foco, latencia de frames, audio del proceso headless).

---

## 4. API HTTP / WebSocket + Frontend Web Interactivo (y WebAssembly)

Esta es la ruta más visual para convertir el repositorio en una **plataforma interactiva de algoritmos y estructuras de datos** (al estilo VisuAlgo, pero respaldada por tu propio código C++23 real).

### 4.1 Backend: API REST + WebSocket embebida (`./main serve`)
Puede implementarse con sockets POSIX puros (siguiendo el estilo cero dependencias de `Tui.cpp`) o usando una librería header-only como `cpp-httplib` / `uWebSockets`.

**Diseño sugerido de endpoints:**

| Método | Ruta | Descripción |
| :--- | :--- | :--- |
| `GET` | `/api/containers` | Lista de contenedores, grupos, resúmenes y esquema de acciones. |
| `POST` | `/api/sessions` | Crea una sesión aislada (por pestaña/usuario). |
| `GET` | `/api/sessions/{sid}/{container}/state` | Devuelve el estado completo serializado en JSON (`nodes`, `edges`, `rects`, `cells`, `stats`). |
| `POST` | `/api/sessions/{sid}/{container}/action` | Ejecuta una operación (`{"op":"insert","value":42}` o `{"op":"shortest_path","from":"A","to":"E"}`). |
| `GET` | `/api/sessions/{sid}/{container}/export?fmt=dot\|svg\|vtk` | Exporta la estructura en formato gráfico/científico. |
| `WS` | `/ws/sessions/{sid}` | Canal en vivo que envía *frames* de eventos paso a paso (rotaciones, splits, nodos visitados en BFS/DFS/A*). |

**Ejemplo de respuesta JSON genérica para cualquier `TreeView`:**
```json
{
  "container": "AVL",
  "summary": "7 nodos",
  "stats": { "size": 7, "height": 3 },
  "tree": {
    "id": "n0",
    "label": "(50, 1)",
    "children": [
      { "id": "n1", "label": "(30, 2)", "children": [] },
      { "id": "n2", "label": "(70, 3)", "children": [] }
    ]
  }
}
```

### 4.2 Frontend Web Interactivo (SPA)
El mismo binario `./main serve` puede servir una carpeta `web/` (HTML/CSS/JS o React/Vite/Svelte) con vistas ricas por tipo de estructura:

- **Árboles (`BST`, `AVL`, `Heap`, `BTree`, `BPlusTree`, `Merkle`):** renderizado SVG con transiciones animadas al rotar, dividir páginas o recalcular hashes.
- **`Graph`:** lienzo interactivo donde puedes **arrastrar vértices con el mouse**, añadir aristas dirigidas/ponderadas y ver A* / BFS / DFS animarse nodo por nodo.
- **`RTree`:** mapa 2D donde dibujas rectángulos y ventanas de búsqueda arrastrando el cursor, viendo cómo se actualizan los MBR y el vecino más cercano (`nearest`) en tiempo real, más la vista del árbol sincronizada al costado.
- **`Spreadsheet`:** grilla editable tipo Excel con resaltado de dependencias entre celdas y el árbol sintáctico (`ExprTree`) dibujado en SVG al hacer clic en cualquier fórmula.

### 4.3 Alternativa sin servidor: WebAssembly (Emscripten)
Como tus contenedores en [`containers/`](../containers/aliases.h) son C++23 estándar sin llamadas al sistema operativo:
- Puedes compilar el `Engine` + serializador JSON a `.wasm` usando **Emscripten (`embind`)**.
- El navegador ejecuta **tu código C++ nativamente en el cliente**, sin levantar servidor, listo para desplegarse gratis en GitHub Pages como demo de portafolio.

---

## 5. Mini-Base de Datos / Motor de Índices (tipo Redis-lite)

El repositorio ya tiene prácticamente todos los motores de índice fundamentales de una base de datos real (de hecho ya incluye experimentos SQL en [`indices/`](../indices/README.md)):

| Estructura del repo | Rol en la Mini-DB | Operaciones naturales |
| :--- | :--- | :--- |
| `HashTable` | Almacén Clave-Valor (KV) / diccionario | `SET`, `GET`, `DEL`, `EXISTS` |
| `BPlusTree` | Índice ordenado y consultas de rango | `ZADD`, `ZRANGE min max`, `ZDEL` |
| `RTree` | Índice geoespacial / 2D (estilo PostGIS / GiST) | `GEOADD id x1 y1 x2 y2`, `GEOSEARCH`, `GEOKNN x y` |
| `Graph` | Motor de grafos / ruteo (estilo Neo4j-lite) | `VADD`, `EADD`, `BFS`, `DFS`, `SHORTESTPATH` |
| `MerkleTree` | Registro auditable / verificación de integridad | `LOGAPPEND`, `ROOTHASH`, `VERIFY` |
| `Sheet` | Motor de vistas calculadas / fórmulas | `CALC`, dependencias reactivas |

### Componentes a agregar para convertirlo en un servidor real
1. **Capa de red TCP o HTTP (`./main db --port 6379`):**
   - Un protocolo de texto simple por línea (o **RESP**, compatible con `redis-cli`) para enviar comandos como:
     ```text
     KV SET usuario:1 100
     BPLUS INSERT precios 45
     BPLUS RANGE precios 20 80
     RTREE SEARCH mapa 0 0 10 10
     RTREE NEAREST mapa 5 5
     GRAPH PATH lima A E
     MERKLE ROOT auditoria
     ```
2. **Persistencia durable (WAL + Snapshots):**
   - **WAL (*Write-Ahead Log*):** cada comando mutador se escribe primero en un archivo append-only (`data.wal`). Si el proceso se cae, al reiniciar reproduce el WAL.
   - **Checkpoints / Snapshots:** periódicamente vuelca el estado completo usando [`container_stream.h`](../containers/core/container_stream.h) para compactar el WAL.
3. **Concurrencia:** varios de tus contenedores ya incorporan sincronización/mutexes; se puede exponer acceso concurrente multi-cliente (pool de hilos o `epoll`) con locks por colección/tabla.
4. **Mini-lenguaje de consulta o CLI cliente:** un cliente interactivo tipo `psql`/`redis-cli` (incluso reutilizando la TUI para inspeccionar en vivo los índices internos de la DB mientras recibe peticiones).

---

## 6. Otros proyectos derivados (RPC/MCP, Python Bindings, GIS/Ruteo)

### 6.1 Protocolo JSON-RPC por `stdin`/`stdout` y Servidor MCP (`./main rpc`)
- Lee una petición JSON por línea desde `stdin` y responde por `stdout` (cero sockets, cero dependencias).
- **Usos directos:**
  - **Servidor MCP (Model Context Protocol):** permite que un asistente/agente IA cree grafos, consulte rangos en tu `BPlusTree`, pruebe fórmulas en tu `Sheet` o verifique integridad en `MerkleTree` usando tus estructuras C++.
  - **Plugin para Neovim / VS Code:** el editor lanza `./main rpc` en segundo plano para inspeccionar estructuras o evaluar hojas de cálculo desde el editor.
  - **Testing diferencial y fuzzing:** scripts en Python lanzan miles de operaciones aleatorias contra `./main rpc` y comparan la salida contra `std::set` / `networkx` / `shapely`.

### 6.2 Bindings nativos para Python (`pybind11` o `nanobind`)
- Compilar los contenedores como extensión nativa `aedav.so` importable desde Python (`import aedav`).
- **Usos:**
  - Benchmarks reales en Jupyter Notebook comparando tus implementaciones C++ contra librerías estándar de Python.
  - Pipeline de visualización científica conectando directo con `matplotlib`, `plotly` o automatizando ParaView (expandiendo [`view_vtk.py`](../view_vtk.py)).

### 6.3 Aplicación integrada: Mini-GIS / Planificador de Rutas 2D
Combinar **tres estructuras del mismo repo** en una sola aplicación práctica (en TUI o Web):
- **`RTree`** indexa edificios, zonas o puntos de interés (POI) y resuelve "qué hay cerca de `(x, y)`" (`nearest` / `search`).
- **`Graph`** modela las calles y calcula la ruta óptima con **A\***.
- **`BPlusTree`** indexa etiquetas/horarios/precios para filtrar resultados por rango.

### 6.4 Motor de Hoja de Cálculo embebible (TUI + CSV + API)
Expandir `SpreadsheetTab` a una mini-alternativa en terminal tipo `sc-im` / `VisiData`:
- Importar/exportar `.csv`.
- Más funciones (`MIN`, `MAX`, `COUNT`, `IF`, referencias absolutas `$A$1`).
- Grafo de dependencias explícito (usando tu propio `Graph` para detección de ciclos y orden topológico de recálculo).

---

## 7. Matriz comparativa y hoja de ruta recomendada

| Proyecto | Complejidad | Dependencias externas | Aprovecha `Tui.cpp` | Aprovecha `containers/` | Valor de portafolio |
| :--- | :---: | :--- | :---: | :---: | :---: |
| **Desacoplar Engine + Exportador JSON/DOT/SVG** | Baja | Ninguna | Alto | Máximo | Alto (base de todo) |
| **TUI v2 (Mouse, Diffing, Undo, Benchmark)** | Media | Ninguna (POSIX) | Máximo | Alto | Muy alto |
| **API REST + Visor Web Interactivo** | Media | Ninguna o `cpp-httplib` | Alto | Máximo | Muy alto |
| **WASM (Emscripten) en navegador** | Media | Emscripten | Bajo | Máximo | Muy alto |
| **Mini-DB / Servidor de Índices + WAL** | Media-Alta | Ninguna (POSIX sockets) | Medio | Máximo | Sobresaliente |
| **JSON-RPC / Servidor MCP** | Baja-Media | Ninguna | Medio | Alto | Alto |
| **Python Bindings (`nanobind`)** | Baja-Media | `nanobind` + Python | Bajo | Máximo | Alto |
| **Cliente de Videos TUI (YouTube/Media)** | Media | `libmpv` o `ffmpeg` + `yt-dlp` | Máximo (motor `Screen`) | Medio | Muy alto / llamativo |
| **Navegador Web TUI (Chromium headless)** | Alta | Chromium + WebSocket | Máximo (motor `Screen`) | Bajo-Medio | Muy llamativo |

### Hoja de ruta sugerida (progresiva)
1. **Fase 1 (Base común):** Extraer `Engine` + serializador JSON/DOT genérico sobre los *concepts* de [`visualization.h`](../containers/visual/visualization.h), manteniendo `./main tui` funcionando igual.
2. **Fase 2 (Dos caminos rápidos según tu interés):**
   - *Si te atrae más Web / Sistemas / Backend:* añadir `./main serve` (API HTTP + pequeño `index.html` interactivo) y luego evolucionarlo a **Mini-DB con WAL** o **WASM**.
   - *Si te atrae más Terminal / Gráficos / Bajo nivel:* mejorar `Screen` con *double-buffer diffing*, `poll()`, mouse SGR y soporte **TrueColor half-blocks (`▀`) / Kitty Graphics**, y construir sobre eso el **cliente multimedia/video TUI** como proyecto hermano.
